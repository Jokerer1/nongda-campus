import 'dart:convert';

import 'package:dio/dio.dart';

import '../auth/campus_cookie_jar.dart';
import '../auth/campus_endpoints.dart';
import '../auth/campus_http_client.dart';
import '../auth/campus_session_manager.dart';
import '../contracts/campus_exception.dart';
import '../contracts/host_ports.dart';
import 'cookie_interceptor_io.dart'
    if (dart.library.js_interop) 'cookie_interceptor_stub.dart';

/// 会话 Dio 与 [CampusSessionManager] 的联动契约。
///
/// 引入本接口而不是直接依赖 [CampusSessionManager]，是为了让 `bootstrap`
/// 层只依赖“能强制重登”这一最小能力，同时避免 DI 环：
/// `SessionDio` 需要会话管理器来续期，而会话管理器需要 `SessionDio` 来装配。
abstract class SessionRenewer {
  /// 强制走一次 singleflight 重新登录。
  ///
  /// 实现方必须保证并发调用合并为一次登录请求（钉钉/统一认证有频控）。
  Future<void> renewSession();
}

/// 把 [CampusSessionManager] 适配为 [SessionRenewer]。
class CampusSessionRenewer implements SessionRenewer {
  CampusSessionRenewer(this._session, {this.logger});

  final CampusSessionManager _session;
  final CampusLogger? logger;

  @override
  Future<void> renewSession() async {
    logger?.call(CampusLogLevel.info, 'SessionDio: forcing singleflight re-login');
    await _session.ensureAuthenticated(force: true);
  }
}

/// 与 `nongda` App 侧 `DioClient` 显式对齐的装配语义。
///
/// 这些值不是"随便挑的默认值"：17 个网关的实现分支直接依赖它们，
/// 改动任意一项都会让会话过期判断、CAS 跳转、响应解析静默走错分支。
class SessionDioOptions {
  const SessionDioOptions({
    this.userAgent = CampusEndpoints.defaultMobileUserAgent,
    this.connectTimeout = const Duration(seconds: 15),
    this.sendTimeout = const Duration(seconds: 30),
    this.receiveTimeout = const Duration(seconds: 30),
  });

  final String userAgent;
  final Duration connectTimeout;
  final Duration sendTimeout;
  final Duration receiveTimeout;
}

/// 绑定 [CampusCookieJar] 的 Dio 工厂，供全部业务网关共享同一会话。
///
/// 职责有四件，缺一件就会出现"能发请求但必然掉登录"的问题：
///
/// 1. **双向 Cookie 同步**：请求前写 `Cookie` 头，响应后吸收 `Set-Cookie`；
/// 2. **语义对齐**：[SessionDioOptions] 复刻 App `DioClient` 的跳转与状态码策略，
///    注意 `validateStatus` 恒为 `true`，让网关自己读 401/302 判断会话状态；
/// 3. **过期自动重登**：响应命中 CAS 登录特征时，协同 [SessionRenewer]
///    强制重登并重放一次原请求（singleflight，网关侧无感）；
/// 4. **持久化回写**：重置重登后把新 Cookie 落盘，长驻服务重启不丢会话。
///
/// 注意 [CampusHttpClient.dio] 是**裸 Dio**（无 Cookie 拦截器，Cookie 在
/// `request()` 里手工拼），不能直接交给网关使用；要共享会话请用本类。
class SessionDio {
  SessionDio({
    required this.cookieJar,
    this.options = const SessionDioOptions(),
    SessionRenewer? renewer,
    Future<void> Function()? onPersist,
    this.logger,
    this.detectSessionExpiry = true,
  })  : _renewer = renewer,
        _onPersist = onPersist;

  final CampusCookieJar cookieJar;
  final SessionDioOptions options;
  final CampusLogger? logger;

  /// 是否启用"命中登录页特征即自动重登"。关闭后请求原样返回，
  /// 由网关自己抛 [SessionExpiredException]（便于测试与排查）。
  final bool detectSessionExpiry;

  SessionRenewer? _renewer;

  /// 重登成功后的持久化钩子（通常是 `session.persistCookies`）。
  Future<void> Function()? _onPersist;

  /// 延迟注入续期能力。
  ///
  /// 存在构造环：`SessionDio` 需要会话管理器来重登，会话管理器需要
  /// 同一个 `CampusCookieJar`。组合根先建 jar，再建本对象，最后回填。
  void attach({
    required SessionRenewer renewer,
    required Future<void> Function() onPersist,
  }) {
    _renewer = renewer;
    _onPersist = onPersist;
  }

  /// 当前 in-flight Dio，首次访问时创建。
  Dio get dio {
    final existing = _dio;
    if (existing != null) return existing;
    final created = create();
    _dio = created;
    return created;
  }

  Dio? _dio;

  /// 构建一个新的 Dio（不缓存），供需要独立实例的场景使用。
  Dio create() {
    final dioInstance = Dio(
      BaseOptions(
        connectTimeout: options.connectTimeout,
        sendTimeout: options.sendTimeout,
        receiveTimeout: options.receiveTimeout,
        headers: <String, dynamic>{'User-Agent': options.userAgent},
        // 恒为 true：网关通过读取 statusCode 自行判断 401/302，
        // 若在此抛错则 19 处会话判断分支全部失效。
        validateStatus: (_) => true,
      ),
    );

    // Cookie 双向同步（仅 IO 端；Web 由浏览器或服务端会话头承载）。
    final cookieInterceptor = createCookieInterceptor(cookieJar);
    if (cookieInterceptor != null) {
      dioInstance.interceptors.add(cookieInterceptor);
    }

    // 过期重登：放在 Cookie 拦截器之后，保证重放时已带上新 Cookie。
    if (detectSessionExpiry) {
      dioInstance.interceptors.add(
        InterceptorsWrapper(onResponse: _renewOnExpiryResponse),
      );
    }

    return dioInstance;
  }

  Future<Response<dynamic>> _renewOnExpiryResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) async {
    if (!_shouldGuard(response)) {
      handler.next(response);
      return response;
    }

    if (!looksLikeLoginPage(response)) {
      handler.next(response);
      return response;
    }

    // 重放请求本身也在本拦截器链上。若它**仍然**命中登录页特征，说明重登
    // 并没有恢复会话（通常是凭据无效或频控），此时不能再触发一轮重登，
    // 否则会 renew -> replay -> renew -> ... 无限递归（实测 30s 内可跑
    // 1700+ 次重登直到超时）。把登录页原样交给网关，由上层抛
    // SessionExpiredException。
    if (response.requestOptions.extra[_replayedFlag] == true) {
      logger?.call(
        CampusLogLevel.warning,
        'SessionDio: still on login page after renewal '
        '(${response.requestOptions.uri}), giving up to avoid replay loop',
      );
      handler.next(response);
      return response;
    }

    final renewer = _renewer;
    if (renewer == null) {
      logger?.call(
        CampusLogLevel.warning,
        'SessionDio: session looks expired but no renewer is configured',
      );
      handler.next(response);
      return response;
    }

    // 记录用于网络层重放的完整配置。
    final requestOptions = response.requestOptions;
    logger?.call(
      CampusLogLevel.info,
      'SessionDio: session expired at ${requestOptions.uri}, renewing',
    );

    try {
      await renewer.renewSession();
    } on CampusException catch (error) {
      logger?.call(
        CampusLogLevel.warning,
        'SessionDio: renew failed (${error.code ?? "unknown"}), '
        'returning original response to ${requestOptions.uri}',
      );
      handler.reject(
        DioException(
          requestOptions: requestOptions,
          error: error,
          type: DioExceptionType.badResponse,
          response: response,
        ),
        true,
      );
      return response;
    }

    final replay = await _replay(requestOptions, response, handler);
    if (replay == null) return response;
    await _onPersist?.call();
    handler.resolve(replay);
    return replay;
  }

  /// 重放原请求；不可重放时返回 `null` 表示"沿用原响应"。
  ///
  /// 请求体若是只能消费一次的 Stream，重放会得到空 body，宁可让调用方
  /// 收到原始的登录页响应，也不要发出一个语义被破坏的请求。
  Future<Response<dynamic>?> _replay(
    RequestOptions requestOptions,
    Response<dynamic> original,
    ResponseInterceptorHandler handler,
  ) async {
    if (requestOptions.data is Stream) {
      logger?.call(
        CampusLogLevel.warning,
        'SessionDio: cannot replay stream request ${requestOptions.uri}',
      );
      return null;
    }
    try {
      // 复用同一个 RequestOptions 实例：它带着完整的 method/query/headers/
      // body 与 responseType，重放语义才能与首跳保持一致。`extra` 里打标记
      // 是为了让本拦截器识别"这一跳是重放"，避免 renew/replay 递归。
      return await dio.fetch<dynamic>(
        requestOptions..extra[_replayedFlag] = true,
      );
    } on DioException catch (error) {
      logger?.call(
        CampusLogLevel.warning,
        'SessionDio: replay failed for ${requestOptions.uri}: ${error.message}',
      );
      return null;
    }
  }

  /// 只有统一身份认证（CAS）的登录页才算"全局会话过期"。
  ///
  /// 判定刻意收窄到**已知认证主机**，不要用"路径含 login"这类宽松匹配：
  /// 一卡通 `CampusCardGatewayImpl.authenticate()` 会以
  /// `followRedirects: false` 手动走 `auth.chaoxing.com` 的 OAuth 302 链，
  /// 其 `Location` 里同样带 `login`，宽松匹配会误判成 CAS 掉线并强行重登，
  /// 在 `--offline` 无凭据时直接抛 `missing_credentials` 打断握手。
  ///
  /// 另一个约束：**不能只看 URI**。统一认证域名下也有正常返回 JSON 的接口，
  /// 只看 URI 会把它们的成功响应判成登录页（实测会导致重登后再次"掉线"）。
  /// 因此 URI 命中登录入口时，还要求响应确实是登录表单或 3xx 跳登录入口。
  static bool looksLikeLoginPage(Response<dynamic> response) {
    final uri = response.realUri;
    final status = response.statusCode ?? 0;

    // 1) 未跟随的 3xx：Location 必须指向统一认证登录入口，才算掉线。
    if (status >= 300 && status < 400) {
      final location = response.headers.value('location');
      if (location == null || location.isEmpty) return false;
      return isUnifiedLoginTarget(uri.resolve(location));
    }

    // 2) 非 2xx（401/403 等）：由网关自行处理，这里不重登。
    if (status < 200 || status >= 300) return false;

    // 3) 2xx 响应体是 CAS 登录表单，且主机属于认证域。
    return _hasCasLoginForm(uri, response.data);
  }

  /// 响应体是否 CAS 登录表单；同时要求主机在认证域白名单内。
  static bool _hasCasLoginForm(Uri uri, Object? data) {
    if (!isUnifiedAuthHost(uri)) return false;
    if (data is! String || data.isEmpty) return false;
    final head = data.length > 2048 ? data.substring(0, 2048) : data;
    final lowered = head.toLowerCase();
    return _casFormMarkers.any(lowered.contains);
  }

  /// 标记「这条请求已由重登逻辑重放过」，用于阻断响应拦截器递归。
  static const String _replayedFlag = 'nongda.session_dio.replayed';

  /// 统一认证域上的登录入口白名单。
  static const Set<String> _unifiedAuthHosts = <String>{
    'cas.hunau.edu.cn',
    'sso.hunau.edu.cn',
    'portal.hunau.edu.cn',
  };

  /// CAS 登录页的正文特征（仅精确到表单标识，不用"统一身份认证"这类
  /// 可能出现在任意说明文本里的泛词）。
  static const List<String> _casFormMarkers = <String>[
    'id="casloginform"',
    'name="execution"',
    'id="fm1"',
  ];

  /// 判断 [uri] 是否指向统一认证的**登录页**（而非任意含 login 的地址）。
  ///
  /// 需同时满足：主机在白名单内，且路径是登录路径。
  static bool isUnifiedLoginTarget(Uri uri) {
    if (!isUnifiedAuthHost(uri)) return false;
    final path = uri.path.toLowerCase();
    return path.contains('/cas/login') ||
        path.endsWith('/login');
  }

  /// 主机是否属于统一认证域（不看路径）。
  static bool isUnifiedAuthHost(Uri uri) {
    return _unifiedAuthHosts.contains(uri.host.toLowerCase());
  }

  /// 该请求是否属于"由网关自己手动跟随 302 的握手请求"。
  ///
  /// 一卡通 OAuth、子系统 CAS 换票都靠 `followRedirects: false` 拿到裸 302
  /// 再自行决定下一步。这类请求的 3xx 是**协议的一部分**，不是会话失信号，
  /// 必须整体跳过自动重登拦截，否则会把正常握手打断。
  static bool isManualRedirectRequest(RequestOptions options) {
    // 网关显式传 followRedirects: false（通常配 maxRedirects: 0）即为手动跟随。
    return !options.followRedirects;
  }

  /// 综合判断是否启用自动重登保护。
  bool _shouldGuard(Response<dynamic> response) {
    final options = response.requestOptions;
    if (isManualRedirectRequest(options)) {
      logger?.call(
        CampusLogLevel.debug,
        'SessionDio: skip renewal guard for manual-redirect handshake '
        '(${options.method} ${options.uri})',
      );
      return false;
    }
    return true;
  }

  /// 以 Cookie Jar 当前状态生成 `Cookie` 头（用于非 Dio 场景的排错）。
  String? cookieHeaderFor(Uri uri) => cookieJar.cookieHeaderFor(uri);

  /// 当前会话的 Cookie 快照（JSON），便于日志脱敏前检查。
  String exportCookies() => jsonEncode(cookieJar.toJson());
}
