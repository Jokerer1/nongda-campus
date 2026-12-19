import 'dart:async';

import '../auth/auth_gateway.dart';
import '../auth/campus_cookie_jar.dart';
import '../auth/campus_http_client.dart';
import '../auth/campus_session_manager.dart';
import '../auth/portal_identity.dart';
import '../contracts/academic_gateways.dart';
import '../contracts/campus_card_gateway.dart';
import '../contracts/campus_exception.dart';
import '../contracts/cloudisk_backup_gateway.dart';
import '../contracts/cloudisk_gateway.dart';
import '../contracts/dormitory_gateway.dart';
import '../contracts/electricity_gateway.dart';
import '../contracts/host_ports.dart';
import '../contracts/leave_gateway.dart';
import '../contracts/questionnaire_gateway.dart';
import '../contracts/repair_gateway.dart';
import '../contracts/sunshine_gateway.dart';
import '../contracts/timetable_rules_gateway.dart';
import '../contracts/transaction_gateway.dart';
import '../services/campus_card_gateway_impl.dart';
import '../services/classroom_gateway_impl.dart';
import '../services/cloudisk_backup_gateway_impl.dart';
import '../services/cloudisk_gateway_impl.dart';
import '../services/dormitory_gateway_impl.dart';
import '../services/electricity_gateway_impl.dart';
import '../services/exam_gateway_impl.dart';
import '../services/homework_gateway_impl.dart';
import '../services/leave_gateway_impl.dart';
import '../services/library_book_gateway_impl.dart';
import '../services/library_gateway_impl.dart';
import '../services/notice_gateway_impl.dart';
import '../services/questionnaire_gateway_impl.dart';
import '../services/repair_gateway_impl.dart';
import '../services/score_gateway_impl.dart';
import '../services/sunshine_gateway_impl.dart';
import '../services/timetable_gateway_impl.dart';
import '../services/timetable_rules_gateway_impl.dart';
import '../services/transaction_gateway_impl.dart';
import 'session_dio.dart';

/// 组合根：[CampusSessionManager] + 共享会话的 Dio + 19 个业务网关。
///
/// 设计取舍：
/// - **网关全部懒加载**：`late final` + getter，构造 `CampusApi` 不触发任何
///   网络请求；只有真正调用某个能力时才装配对应网关。这正是替换 App 内
///   23 处手写 `GatewayImpl(...)` 所需的行为（Riverpod provider 也是懒的）。
/// - **宿主端口全部可注入**：`keyValueStore` / `credentialStore` / `logger`
///   可外部传入，与 Flutter 侧的 `KeyValueStoreAdapter`、
///   `SecureStorageCredentialStore`、`appCampusLogger` 完全兼容。
/// - **会话唯一**：所有网关共享 [SessionDio] 的同一个 [CampusCookieJar]，
///   不允许再出现第二套 Cookie 体系。
class CampusApi {
  CampusApi({
    required this.keyValueStore,
    required AuthGateway authGateway,
    CredentialStore? credentialStore,
    CampusLogger? logger,
    SessionDioOptions dioOptions = const SessionDioOptions(),
    CampusCookieJar? cookieJar,
    CampusHttpClient? httpClient,
    Duration? sessionTtl,
    this.onSessionRenewed,
    bool detectSessionExpiry = true,
  })  : _logger = logger,
        _dioOptions = dioOptions {
    final jar = cookieJar ?? CampusCookieJar();
    // 先建 SessionDio 的占位（renewer 稍后绑定），避免构造环。
    _sessionDio = _SessionDioHolder(
      cookieJar: jar,
      options: dioOptions,
      logger: logger,
      detectSessionExpiry: detectSessionExpiry,
    );
    sessionManager = CampusSessionManager(
      authGateway: authGateway,
      credentialStore: credentialStore,
      httpClient: httpClient,
      cookieJar: jar,
      keyValueStore: keyValueStore,
      logger: logger,
      sessionTtl: sessionTtl,
    );
    _sessionDio.bind(
      renewer: CampusSessionRenewer(sessionManager, logger: logger),
      onPersist: sessionManager.persistCookies,
    );
  }

  final KeyValueStore keyValueStore;
  final CampusLogger? _logger;
  final SessionDioOptions _dioOptions;

  /// 构造时使用的 Dio 装配选项（超时、UA 等）。
  ///
  /// 注意这里的 `userAgent` **只作用于 [SessionDio] 的默认请求头**，
  /// 不会覆盖各业务网关的专属 UA：一卡通 / 电费 / 充值 / 宿舍 / 成绩 /
  /// 课表这些服务都依赖超星学习通 UA
  /// （`ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)`），
  /// 各网关在构造时用自己 `defaultUserAgent` 的静态常量赋给 `_userAgent`，
  /// 并在每次请求的 `Options.headers['User-Agent']` 里显式带上。
  SessionDioOptions get dioOptions => _dioOptions;

  late final CampusSessionManager sessionManager;
  late final _SessionDioHolder _sessionDio;

  /// 会话成功续期后的外部回调（例如刷新本地 UI 状态）。
  final void Function()? onSessionRenewed;

  CampusCookieJar get cookieJar => sessionManager.cookieJar;

  /// 供需要直接发请求的调用方复用同一会话。
  SessionDio get sessionDio => _sessionDio.instance;

  /// 确保已登录（首次调用会触发一次 SSO）。
  Future<void> ensureAuthenticated({bool force = false}) =>
      sessionManager.ensureAuthenticated(force: force).then((_) {
        onSessionRenewed?.call();
      });

  /// 显式登出并清理持久化会话（凭据由 [CredentialStore] 自行决定是否清除）。
  Future<void> logout({bool clearCredentials = false}) async {
    await sessionManager.clearSession(clearCredentials: clearCredentials);
  }

  // ---------------------------------------------------------------------------
  // 业务网关（懒加载）
  // ---------------------------------------------------------------------------

  late final TimetableGateway timetable = TimetableGatewayImpl(
    dio: sessionDio.dio,
    tokenDelegate: ydjwxtTokenDelegate,
    logger: _logger,
  );

  late final ScoreGateway scores = ScoreGatewayImpl(
    dio: sessionDio.dio,
    tokenDelegate: ydjwxtTokenDelegate,
    logger: _logger,
  );

  late final ExamGateway exams = ExamGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  late final ClassroomGateway classrooms = ClassroomGatewayImpl(
    dio: sessionDio.dio,
    tokenDelegate: ydjwxtTokenDelegate,
    logger: _logger,
  );

  late final HomeworkGateway homework = HomeworkGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  late final NoticeGateway notices = NoticeGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  late final LibraryGateway library = LibraryGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  late final LibraryBookGateway libraryBooks = LibraryBookGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  late final CloudiskGateway cloudisk = CloudiskGatewayImpl(
    dio: sessionDio.dio,
    logger: _logger,
  );

  /// 云盘备份：双轨命名 + SYNC-ALIGN 4.2 三分支仲裁。
  ///
  /// 与 [cloudisk] 共享同一个 Dio 会话，自己不发 HTTP —— 它只是把
  /// `listRes` / `uploadJson` / `downloadBytes` / `deleteRes` 编排成备份语义。
  late final CloudiskBackupGateway cloudiskBackup = CloudiskBackupGatewayImpl(
    cloudisk: cloudisk,
    logger: _logger,
  );

  /// 课表调整规则：**完全组合 [cloudiskBackup]**，不持有任何本地存储。
  ///
  /// 规则落在云端备份文档的 `localData.timetableRules`，与手机 App 及
  /// `nongda-browser` 共用同一份数据。
  late final TimetableRulesGateway timetableRules = TimetableRulesGatewayImpl(
    backup: cloudiskBackup,
    cloudisk: cloudisk,
    logger: _logger,
  );

  late final CampusCardGateway campusCard = CampusCardGatewayImpl(
    dio: sessionDio.dio,
    keyValueStore: keyValueStore,
    logger: _logger,
    clearDomainCookies: _clearCampusCardCookies,
  );

  late final TransactionGateway transactions = TransactionGatewayImpl(
    dio: sessionDio.dio,
    sessionDelegate: electricitySessionDelegate,
    logger: _logger,
  );

  late final DormitoryGateway dormitory = DormitoryGatewayImpl(
    dio: sessionDio.dio,
    keyValueStore: keyValueStore,
    logger: _logger,
  );

  late final SunshineGateway sunshine = SunshineGatewayImpl(
    dio: sessionDio.dio,
    reauthenticate: _reauthenticateVoid,
  );

  late final RepairGateway repair = RepairGatewayImpl(
    dio: sessionDio.dio,
    getUid: _getUid,
    getRealName: _getRealName,
    getUsername: _getUsername,
    reauthenticate: _reauthenticateVoid,
    clearDomainCookies: _clearCampusCardCookies,
  );

  late final LeaveGateway leave = LeaveGatewayImpl(
    dio: sessionDio.dio,
    reauthenticate: _reauthenticateVoid,
    xgxtRelogin: _xgxtRelogin,
  );

  late final QuestionnaireGateway questionnaire = QuestionnaireGatewayImpl(
    dio: sessionDio.dio,
    reauthenticate: _reauthenticateVoid,
    xgxtRelogin: _xgxtRelogin,
  );

  late final ElectricityGateway electricity = ElectricityGatewayImpl(
    dio: sessionDio.dio,
    sessionDelegate: electricitySessionDelegate,
    keyValueStore: keyValueStore,
    logger: _logger,
  );

  late final YdjwxtTokenDelegate ydjwxtTokenDelegate =
      _SessionYdjwxtTokenDelegate(sessionManager);

  /// 校园卡会话委托，电费与充值都基于它。
  ElectricitySessionDelegate get electricitySessionDelegate =>
      _campusCardSessionDelegate;

  late final _CampusCardSessionDelegate _campusCardSessionDelegate =
      _CampusCardSessionDelegate(this);

  // ---------------------------------------------------------------------------
  // 内部回调
  // ---------------------------------------------------------------------------

  /// 子系统掉线时的统一重登入口（singleflight 由会话管理器保证）。
  Future<void> _reauthenticateVoid() async {
    await sessionManager.ensureAuthenticated(force: true);
    onSessionRenewed?.call();
  }

  /// 学工系统（XGXT）独立会话重新拉起：统一认证通过后重新走 CAS 换票。
  Future<void> _xgxtRelogin() async {
    await sessionManager.ensureSubsystemSession(
      serviceUri: Uri.parse('https://xgxt.hunau.edu.cn/'),
      expectedHost: 'xgxt.hunau.edu.cn',
      force: true,
    );
  }

  Future<void> _clearCampusCardCookies() async {
    cookieJar.deleteHost('fin-serv.hunau.edu.cn', includeSubdomains: true);
    await sessionManager.persistCookies();
  }

  PortalIdentity? get _portal => sessionManager.identity;

  String? _getUid() => _portal?.userId;
  String? _getRealName() => _portal?.realName;
  String? _getUsername() => _portal?.username;
}

/// 包装 [SessionDio] 的延迟绑定，解决 `SessionDio 需要会话管理器、
/// 会话管理器需要同一 jar` 的构造顺序问题。
class _SessionDioHolder {
  _SessionDioHolder({
    required CampusCookieJar cookieJar,
    required SessionDioOptions options,
    required CampusLogger? logger,
    required bool detectSessionExpiry,
  }) : instance = SessionDio(
          cookieJar: cookieJar,
          options: options,
          logger: logger,
          detectSessionExpiry: detectSessionExpiry,
        );

  final SessionDio instance;

  void bind({
    required SessionRenewer renewer,
    required Future<void> Function() onPersist,
  }) {
    instance.attach(renewer: renewer, onPersist: onPersist);
  }
}

/// [YdjwxtTokenDelegate] 的会话实现：令牌获取与 CAS 换票统一走会话管理器，
/// 保证 Singleflight 与重登行为一致。
class _SessionYdjwxtTokenDelegate implements YdjwxtTokenDelegate {
  _SessionYdjwxtTokenDelegate(this._session);

  final CampusSessionManager _session;

  @override
  Future<String> getToken({bool forceRefresh = false}) {
    return _session.getYdjwxtToken(forceRefresh: forceRefresh);
  }
}

/// 电费 / 充值所需的校园卡会话委托。
class _CampusCardSessionDelegate implements ElectricitySessionDelegate {
  _CampusCardSessionDelegate(this._api);

  final CampusApi _api;

  /// 直接复用校园卡网关自身维护的 openid，避免在这里再存一份导致漂移。
  @override
  String? get openid => _api.campusCard.openid;

  @override
  Future<String?> ensureAuthenticated({bool force = false}) async {
    if (!force && _api.campusCard.openid != null) {
      return _api.campusCard.openid;
    }
    try {
      final info = await _api.campusCard.fetchRechargeInfo(
        forceRefresh: force,
      );
      return info.openid ?? _api.campusCard.openid;
    } on CampusException catch (error) {
      _api._logger?.call(
        CampusLogLevel.warning,
        'CampusCard session bootstrap failed: ${error.message}',
      );
      return null;
    }
  }

  @override
  String? get idserial => _api.campusCard.cachedInfo?.idserial;
}
