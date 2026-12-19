import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../contracts/campus_card_gateway.dart';
import '../contracts/campus_exception.dart';
import '../contracts/host_ports.dart';
import '../crypto/dkyw_crypto.dart';
import '../models/campus_card_models.dart';
import '../parsers/campus_card_parser.dart';
import '_single_flight.dart';

/// Pure-Dart implementation of [CampusCardGateway] and [ElectricitySessionDelegate].
class CampusCardGatewayImpl
    implements CampusCardGateway, ElectricitySessionDelegate {
  CampusCardGatewayImpl({
    required Dio dio,
    required KeyValueStore keyValueStore,
    CampusLogger? logger,
    Future<void> Function()? clearDomainCookies,
    String authEntryUrl = defaultAuthEntryUrl,
    String baseUrl = defaultBaseUrl,
    String userAgent = defaultUserAgent,
  })  : _dio = dio,
        _store = keyValueStore,
        _logger = logger,
        _clearDomainCookies = clearDomainCookies,
        _authEntryUrl = authEntryUrl,
        _baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _userAgent = userAgent;

  static const String cardInfoStorageKey = 'cached_campus_card_info';
  static const String defaultBaseUrl = 'https://fin-serv.hunau.edu.cn';

  /// ⚠️ 本地补丁（相对 `nongda` 上游）：`redirect_uri` 仍是 http，
  /// 但 [authenticate] 在跟随 302 时会把 fin-serv 的 http 升级为 https。
  /// 上游依赖 WebView 自动升级，纯 Dart 环境不会，详见 [_upgradeToHttps]。
  static const String defaultAuthEntryUrl =
      'https://auth.chaoxing.com/connect/oauth2/authorize?appid=5f1cdbd2506748a8a1d7cbe737e40d32&redirect_uri=http%3A%2F%2Ffin-serv.hunau.edu.cn%2Fhomecx%2FopenCXOAuthPage%3Furltype%3D1%26appId%3D5f1cdbd2506748a8a1d7cbe737e40d32%26appKey%3D8VT2Ov83Vv12M8ZC%26uid%3D22073114%26fidEnc%3Da915b52ee0aa18ad%26mappId%3D4556968%26formid%3Dnull&response_type=code&scope=snsapi_base&state=128516';
  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 16; MEIZU 20 Build/BQ2A.251110.001-BP2A.250605.031.A3; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/147.0.7727.55 Mobile Safari/537.36 (device:MEIZU 20) Language/zh_CN com.chaoxing.mobile.hunannongyedaxue/ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)';

  static const _paymentCodeTtl = Duration(seconds: 55);
  static const _sessionExpiredMarkers = [
    'openid无效',
    '页面丢失',
    '未登录',
    '会话过期',
    '资源受限',
  ];

  final Dio _dio;
  final KeyValueStore _store;
  final CampusLogger? _logger;
  final Future<void> Function()? _clearDomainCookies;
  final String _authEntryUrl;
  final String _baseUrl;
  final String _userAgent;

  String? _openid;
  CampusCardInfo? _cachedInfo;
  CampusCardPaymentCode? _cachedPaymentCode;
  DateTime? _paymentCodeFetchedAt;
  Future<CampusCardInfo>? _pendingRechargeInfoFuture;
  Future<CampusCardPaymentCode>? _pendingPaymentCodeFuture;

  late final SingleFlightCoordinator _sessionCoordinator =
      SingleFlightCoordinator(
    establishSession: ({required bool force}) async {
      if (force) {
        _openid = null;
        await _clearCookiesSafe();
      }
      if (_openid == null) {
        final authResult = await authenticate();
        if (authResult == null) {
          throw const AuthorizationException('授权失败');
        }
      }
    },
    onInvalidate: () {
      _openid = null;
    },
  );

  @override
  String? get openid => _openid;

  @override
  String? get idserial => _cachedInfo?.idserial;

  @override
  CampusCardInfo? get cachedInfo => _cachedInfo;

  void _log(CampusLogLevel level, String message) {
    _logger?.call(level, message);
  }

  Future<void> _clearCookiesSafe() async {
    try {
      await _clearDomainCookies?.call();
    } catch (e) {
      _log(CampusLogLevel.warning, 'Failed to clear fin-serv cookies: $e');
    }
  }

  Future<void> _persistCardInfo(CampusCardInfo info) async {
    try {
      await _store.setString(cardInfoStorageKey, jsonEncode(info.toJson()));
    } catch (e) {
      _log(CampusLogLevel.warning, 'Failed to persist campus card info: $e');
    }
  }

  @override
  Future<CampusCardInfo?> getStoredCardInfo() async {
    if (_cachedInfo != null) {
      if (_openid == null &&
          _cachedInfo?.openid != null &&
          _cachedInfo!.openid!.isNotEmpty) {
        _openid = _cachedInfo!.openid;
      }
      return _cachedInfo;
    }
    try {
      final str = await _store.getString(cardInfoStorageKey);
      if (str != null && str.isNotEmpty) {
        final data = jsonDecode(str);
        if (data is Map) {
          _cachedInfo =
              CampusCardInfo.fromJson(Map<String, dynamic>.from(data));
          if (_openid == null &&
              _cachedInfo?.openid != null &&
              _cachedInfo!.openid!.isNotEmpty) {
            _openid = _cachedInfo!.openid;
          }
          return _cachedInfo;
        }
      }
    } catch (e) {
      _log(CampusLogLevel.warning, 'Failed to load stored card info: $e');
    }
    return null;
  }

  @override
  Future<void> clearSession() async {
    _sessionCoordinator.reset();
    _cachedInfo = null;
    _openid = null;
    _cachedPaymentCode = null;
    _paymentCodeFetchedAt = null;
    _pendingRechargeInfoFuture = null;
    _pendingPaymentCodeFuture = null;
    try {
      await _store.remove(cardInfoStorageKey);
    } catch (e) {
      _log(CampusLogLevel.warning, 'Failed to clear campus card storage: $e');
    }
  }

  /// Returns cached payment code if still within 55s TTL for current openid.
  @override
  CampusCardPaymentCode? getCachedPaymentCode() {
    final cache = _cachedPaymentCode;
    final at = _paymentCodeFetchedAt;
    if (cache == null || at == null) return null;
    if (DateTime.now().difference(at) > _paymentCodeTtl) return null;
    if (cache.openid != _openid) return null;
    return cache;
  }

  /// Remaining seconds before the cached payment code expires.
  int paymentCodeRemainingSeconds() {
    final at = _paymentCodeFetchedAt;
    if (_cachedPaymentCode == null || at == null) return 0;
    return (60 - DateTime.now().difference(at).inSeconds).clamp(0, 60);
  }

  /// 把一卡通域名的 `http://` 跳转目标升级为 `https://`。
  ///
  /// 为什么必须有这一步：`defaultAuthEntryUrl` 的 `redirect_uri` 是
  /// `http://fin-serv.hunau.edu.cn/homecx/openCXOAuthPage?...`，实测抓包
  /// （`nongda/debug/付款码/finserv授权.har`）显示：
  ///
  /// - `http://fin-serv.../openCXOAuthPage?code=xxx` → 302，
  ///   `Location` 与该请求 URL **完全相同**，是自环，永远拿不到 openid；
  /// - `https://fin-serv.../openCXOAuthPage?code=xxx` → 302，
  ///   `Location` 变为 `https://.../openHomePage?openid=...`，链路才走得通。
  ///
  /// 原 Flutter App 之所以没这段代码也能跑通，是因为 WebView / 平台 HTTP
  /// 栈会自动把 http 升级为 https（HSTS 或平台策略）。纯 Dart 的 Dio 直接
  /// 用 `Uri.resolve` 不会升级，于是会卡在 http 自环里转满 10 步后返回
  /// `null`，上层表现为 `forbidden / 授权失败`。剥离到纯 Dart 后必须显式补上。
  static Uri _upgradeToHttps(Uri uri) {
    if (uri.scheme != 'http') return uri;
    if (!uri.host.endsWith('fin-serv.hunau.edu.cn')) return uri;
    return uri.replace(scheme: 'https');
  }

  /// 把响应体压成一行，供日志定位用。
  ///
  /// 一卡通授权失败时服务端常返回极短的提示（实测 13 字节），
  /// 不打出来就只能瞎猜。压缩空白并截断，避免日志被大段 HTML 淹没。
  static String _bodyHeadForLog(String body, {int maxLength = 200}) {
    if (body.isEmpty) return '<empty>';
    final compact = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= maxLength) return compact;
    return '${compact.substring(0, maxLength)}…';
  }

  /// Authenticates via Chaoxing OAuth 302 redirect chain and extracts OpenID.
  Future<String?> authenticate() async {
    _log(CampusLogLevel.info, 'Starting HTTP authentication for Campus Card');
    try {
      String? url = _authEntryUrl;
      String? referer;
      Response<dynamic>? lastResponse;
      for (var step = 0; step < 10 && url != null; step++) {
        final response = await _dio.get<dynamic>(
          url,
          options: Options(
            headers: {
              'User-Agent': _userAgent,
              'Accept':
                  'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7',
              'Accept-Language': 'zh-CN,zh;q=0.9',
              'Upgrade-Insecure-Requests': '1',
              if (referer != null) 'Referer': referer,
            },
            followRedirects: false,
            maxRedirects: 0,
            responseType: ResponseType.plain,
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        final status = response.statusCode ?? 0;
        final location = response.headers.value('location') ?? '';
        lastResponse = response;
        if (status >= 300 && status < 400 && location.isNotEmpty) {
          referer = url;
          final next = Uri.parse(url).resolve(location);
          final nextUrl = next.toString();
          // 自环 + 目标是 fin-serv 的 http → 复刻浏览器的行为：
          // 先按服务端给的 http 地址如实发一次（抓包里这一步是必要的，
          // 服务端会据此把 code 与 http 回调绑定），下一轮拿到同样的
          // Location 时再升级为 https 重发。
          if (nextUrl == url && next.scheme == 'http') {
            final upgraded = _upgradeToHttps(next);
            if (upgraded != next) {
              _log(
                CampusLogLevel.info,
                'HTTP auth self-redirect over http at step $step, '
                'retrying over https: $upgraded',
              );
              url = upgraded.toString();
              continue;
            }
          }
          // 仍然自环且无法升级 → 握手协议没被接受，止损。
          if (nextUrl == url) {
            _log(
              CampusLogLevel.warning,
              'HTTP auth self-redirect at step $step: $nextUrl '
              '(status=$status) — handshake not accepted',
            );
            return null;
          }
          url = nextUrl;
          if (url.contains('errorPage')) {
            _log(CampusLogLevel.warning,
                'HTTP auth hit errorPage at step $step: $url');
            return null;
          }
          continue;
        }
        url = null;
      }

      final finalUri = lastResponse?.realUri ?? Uri();
      final body = lastResponse?.data?.toString() ?? '';
      final finalStatus = lastResponse?.statusCode ?? 0;
      _log(
        CampusLogLevel.info,
        'HTTP auth finished: status=$finalStatus realUri=$finalUri '
        'bodyLength=${body.length} bodyHead=${_bodyHeadForLog(body, maxLength: 120)}',
      );

      if (CampusCardParser.isErrorOrExpiredHtml(body, realUri: finalUri)) {
        _log(CampusLogLevel.warning,
            'HTTP auth landed on errorPage: status=$finalStatus '
            'realUri=$finalUri');
        return null;
      }

      final openid = CampusCardParser.extractOpenId(body, finalUri);
      if (openid != null && openid.isNotEmpty) {
        _openid = openid;
        return openid;
      }
      _log(
        CampusLogLevel.warning,
        'HTTP auth finished but no openid found: status=$finalStatus '
        'realUri=$finalUri bodyLength=${body.length} '
        'bodyHead=${_bodyHeadForLog(body)}',
      );
      return null;
    } catch (e) {
      _log(CampusLogLevel.warning, 'HTTP auth error: $e');
      return null;
    }
  }

  @override
  Future<CampusCardPaymentCode> fetchPaymentCode({
    bool forceRefresh = false,
  }) =>
      _sharedPaymentCode(forceRefresh: forceRefresh);

  /// Coalesces concurrent payment-code fetches into one upstream call.
  /// A forced refresh never joins an older non-forced request.
  Future<CampusCardPaymentCode> _sharedPaymentCode({
    bool forceRefresh = false,
  }) {
    final pending = _pendingPaymentCodeFuture;
    if (!forceRefresh && pending != null) return pending;
    late final Future<CampusCardPaymentCode> future;
    future = _fetchPaymentCodeInternal(
      isRetry: false,
      forceRefresh: forceRefresh,
    ).whenComplete(() {
      if (identical(_pendingPaymentCodeFuture, future)) {
        _pendingPaymentCodeFuture = null;
      }
    });
    _pendingPaymentCodeFuture = future;
    return future;
  }

  Future<CampusCardPaymentCode> _fetchPaymentCodeInternal({
    bool isRetry = false,
    bool forceRefresh = false,
  }) async {
    if (isRetry) {
      _openid = null;
    }
    // The OAuth chain already lands on openHomePage, so no extra warmup here:
    // the old post-auth openHomePage call cost ~0.4s for nothing.
    if (_openid == null) {
      await _sessionCoordinator.ensureSession(force: isRetry);
    }

    if (!isRetry && !forceRefresh) {
      final cached = getCachedPaymentCode();
      if (cached != null) return cached;
    }

    final url =
        '$_baseUrl/virtualcard/openVirtualcard?openid=$_openid&displayflag=1&id=27';

    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {
            'User-Agent': _userAgent,
            'Referer':
                '$_baseUrl/homeCX/openHomePage?openid=$_openid&usertype=2',
          },
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (response.statusCode == 200 && response.data != null) {
        final html = response.data.toString();
        final landedOnErrorPage = response.realUri.path.contains('errorPage');
        final isResourceLimited =
            html.contains('资源受限') || html.contains('页面丢失');

        if (CampusCardParser.isErrorOrExpiredHtml(
          html,
          realUri: response.realUri,
          requiredMarker: 'id="qrcode"',
        )) {
          if (!isRetry) {
            _openid = null;
            _cachedPaymentCode = null;
            _paymentCodeFetchedAt = null;
            await _clearCookiesSafe();
            return await _fetchPaymentCodeInternal(
                isRetry: true, forceRefresh: forceRefresh);
          }
          if (isResourceLimited || landedOnErrorPage) {
            throw const SessionExpiredException('资源受限，页面丢失，请稍后重试');
          }
        }

        final parsed = CampusCardParser.parsePaymentCodeHtml(html);
        if (parsed.infoText != null) {
          _parseAndCacheInfo(parsed.infoText!);
        } else {
          _deepScanInfo(html);
        }

        if (parsed.qrBase64 == null || parsed.paycode == null) {
          if (!isRetry) {
            _openid = null;
            _cachedPaymentCode = null;
            _paymentCodeFetchedAt = null;
            return await _fetchPaymentCodeInternal(
                isRetry: true, forceRefresh: forceRefresh);
          }
          throw const UpstreamChangedException('解析付款码页面失败');
        }

        final result = CampusCardPaymentCode(
          qrBase64: parsed.qrBase64!,
          paycode: parsed.paycode!,
          info: parsed.infoText ?? _cachedInfo?.toString(),
          openid: _openid,
        );
        _cachedPaymentCode = result;
        _paymentCodeFetchedAt = DateTime.now();
        return result;
      }

      throw NetworkFailureException('网络请求失败: ${response.statusCode}');
    } on DioException catch (e, st) {
      if (!isRetry) {
        _openid = null;
        return _fetchPaymentCodeInternal(
            isRetry: true, forceRefresh: forceRefresh);
      }
      throw NetworkFailureException(
        '网络请求失败: ${e.message}',
        null,
        e,
        st,
      );
    } catch (e) {
      if (e is CampusException) rethrow;
      if (!isRetry) {
        _openid = null;
        return _fetchPaymentCodeInternal(
            isRetry: true, forceRefresh: forceRefresh);
      }
      rethrow;
    }
  }

  void _parseAndCacheInfo(String infoText) {
    final parsed = CampusCardParser.parseInfoText(infoText, openid: _openid);
    if (parsed != null) {
      _cachedInfo = parsed;
      _persistCardInfo(parsed);
    }
  }

  void _deepScanInfo(String html) {
    final scanned = CampusCardParser.deepScanInfo(
      html,
      openid: _openid,
      fallbackBalance: _cachedInfo?.balance,
    );
    if (scanned != null) {
      _cachedInfo = scanned;
      _persistCardInfo(scanned);
    }
  }

  @override
  Future<CampusCardInfo> fetchRechargeInfo({bool forceRefresh = false}) {
    if (_pendingRechargeInfoFuture != null && !forceRefresh) {
      return _pendingRechargeInfoFuture!;
    }
    final future = _fetchRechargeInfoInternal(
        isRetry: false, forceRefresh: forceRefresh);
    _pendingRechargeInfoFuture = future;
    return future.whenComplete(() => _pendingRechargeInfoFuture = null);
  }

  Future<CampusCardInfo> _fetchRechargeInfoInternal({
    bool isRetry = false,
    bool forceRefresh = false,
  }) async {
    try {
      await _sharedPaymentCode(forceRefresh: forceRefresh);
      if (_cachedInfo != null) {
        return _cachedInfo!;
      }
    } catch (e) {
      _log(CampusLogLevel.warning,
          'fetchPaymentCode in fetchRechargeInfo failed, fallback to openCardPay: $e');
    }

    if (_openid == null) {
      await _sessionCoordinator.ensureSession(force: isRetry);
    }

    final url =
        '$_baseUrl/cardpay/openCardPay?openid=$_openid&displayflag=1&id=28';

    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {
            'User-Agent': _userAgent,
            'Referer':
                '$_baseUrl/homeCX/openHomePage?openid=$_openid&usertype=2',
          },
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (response.statusCode == 200 && response.data != null) {
        final html = response.data.toString();

        if (CampusCardParser.isErrorOrExpiredHtml(
          html,
          requiredMarker: 'idserial',
        )) {
          if (!isRetry) {
            _openid = null;
            await _clearCookiesSafe();
            return await _fetchRechargeInfoInternal(
                isRetry: true, forceRefresh: forceRefresh);
          }
          throw const SessionExpiredException('校园卡会话已过期');
        }

        final parsed = CampusCardParser.parsePaymentCodeHtml(html);
        if (parsed.infoText != null) {
          _parseAndCacheInfo(parsed.infoText!);
        }

        if (_cachedInfo == null ||
            _cachedInfo!.balance == '0.00' ||
            _cachedInfo!.balance.isEmpty) {
          _deepScanInfo(html);
        }

        if (_cachedInfo == null ||
            _cachedInfo!.balance == '0.00' ||
            _cachedInfo!.balance.isEmpty) {
          final homeResponse = await _dio.get<dynamic>(
            '$_baseUrl/homeCX/openHomePage?openid=$_openid&usertype=2',
            options: Options(
              headers: {'User-Agent': _userAgent},
              responseType: ResponseType.plain,
              validateStatus: (status) => status != null && status < 500,
            ),
          );
          if (homeResponse.data != null) {
            _deepScanInfo(homeResponse.data.toString());
          }
        }

        if (_cachedInfo == null ||
            _cachedInfo!.balance == '0.00' ||
            _cachedInfo!.balance.isEmpty) {
          await _sharedPaymentCode();
        }

        if (_cachedInfo == null) {
          if (!isRetry) {
            _openid = null;
            return await _fetchRechargeInfoInternal(
                isRetry: true, forceRefresh: forceRefresh);
          }
          throw const UpstreamChangedException('无法获取卡片信息');
        }

        return _cachedInfo!;
      }
      throw NetworkFailureException('网络请求失败: ${response.statusCode}');
    } on DioException catch (e, st) {
      if (!isRetry) {
        _openid = null;
        return _fetchRechargeInfoInternal(
            isRetry: true, forceRefresh: forceRefresh);
      }
      throw NetworkFailureException('网络请求失败: ${e.message}', null, e, st);
    } catch (e) {
      if (e is CampusException) rethrow;
      if (!isRetry) {
        _openid = null;
        return _fetchRechargeInfoInternal(
            isRetry: true, forceRefresh: forceRefresh);
      }
      rethrow;
    }
  }

  /// Implements [ElectricitySessionDelegate.ensureAuthenticated] and ensures
  /// `openCardPay` session is primed.
  @override
  Future<String?> ensureAuthenticated({bool force = false}) =>
      ensureCardPayAuthenticated(force: force);

  Future<String?> ensureCardPayAuthenticated({bool force = false}) async {
    if (force) {
      _openid = null;
    }
    if (force || _openid == null || _cachedInfo == null) {
      await _fetchRechargeInfoInternal(isRetry: force, forceRefresh: force);
    }

    final currentOpenid = _openid;
    if (currentOpenid == null) return null;

    try {
      final response = await _dio.get<dynamic>(
        '$_baseUrl/cardpay/openCardPay',
        queryParameters: {
          'openid': currentOpenid,
          'displayflag': '1',
          'id': '28',
        },
        options: Options(
          headers: {
            'User-Agent': _userAgent,
            'Referer':
                '$_baseUrl/homeCX/openHomePage?openid=$currentOpenid&usertype=2',
          },
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (response.statusCode == 200 && response.data != null) {
        final html = response.data.toString();
        if (_cachedInfo == null ||
            _cachedInfo!.balance.isEmpty ||
            _cachedInfo!.balance == '0.00') {
          _deepScanInfo(html);
        }
      }
    } catch (e) {
      _log(CampusLogLevel.warning, 'openCardPay initial call failed: $e');
    }

    return currentOpenid;
  }

  Future<dynamic> postCardPay(
    String url,
    Map<String, dynamic> payload, {
    bool isRetry = false,
  }) =>
      _postCardPay(url, payload, isRetry: isRetry);

  Future<dynamic> _postCardPay(
    String url,
    Map<String, dynamic> payload, {
    bool isRetry = false,
  }) async {
    if (_openid == null || _cachedInfo == null) {
      await ensureCardPayAuthenticated(force: isRetry);
    }
    final currentOpenid = _openid;
    if (currentOpenid == null) {
      throw const AuthorizationException('未授权 (OpenID 为空)');
    }

    final encryptedDatajson = DkywCrypto.encryptPayload(payload);

    final response = await _dio.post<dynamic>(
      url,
      queryParameters: {
        'openid': currentOpenid,
        'connect_redirect': '1',
      },
      data: {'datajson': encryptedDatajson},
      options: Options(
        headers: {
          'User-Agent': _userAgent,
          'Referer':
              '$_baseUrl/cardpay/openCardPay?openid=$currentOpenid&displayflag=1&id=28',
          'X-Requested-With': 'XMLHttpRequest',
          'Content-Type': 'application/json',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
        },
      ),
    );

    final resData = DkywCrypto.decryptServerResponse(response.data);
    if (resData is Map) {
      final msg = (resData['message'] ?? resData['msg'] ?? '').toString();
      if (!isRetry && _sessionExpiredMarkers.any(msg.contains)) {
        _openid = null;
        await _clearCookiesSafe();
        await ensureCardPayAuthenticated(force: true);
        return _postCardPay(url, payload, isRetry: true);
      }
    }
    return resData;
  }

  @override
  Future<String> getAlipayForm(double amount) async {
    await ensureCardPayAuthenticated();
    final info = _cachedInfo;
    if (info == null) {
      throw const AuthorizationException('未获取到校园卡信息');
    }

    final amountStr = CampusCardParser.formatAmount(amount);

    try {
      await _postCardPay(
        '$_baseUrl/myaccount/userlastbind',
        {
          'payinfo': {'cardpayWay': '4'},
          'idserial': info.idserial,
        },
      );
    } catch (e) {
      _log(CampusLogLevel.warning, 'userlastbind failed (non-fatal): $e');
    }

    final data = await _postCardPay(
      '$_baseUrl/alipay/transferFromAlipay2Card',
      {
        'txamt': amountStr,
        'payWay': '4',
        'openid': _openid,
        'idserial': info.idserial,
      },
    );

    return CampusCardParser.parseAlipayFormResponse(data);
  }

  @override
  Future<WeChatRechargeOrder> createWeChatOrder(double amount) async {
    await ensureCardPayAuthenticated();
    final info = _cachedInfo;
    if (info == null) {
      throw const AuthorizationException('未获取到校园卡信息');
    }

    final amountStr = CampusCardParser.formatAmount(amount);

    try {
      await _postCardPay(
        '$_baseUrl/myaccount/userlastbind',
        {
          'payinfo': {'cardpayWay': '1'},
          'idserial': info.idserial,
        },
      );
    } catch (e) {
      _log(CampusLogLevel.warning, 'userlastbind failed (non-fatal): $e');
    }

    final data = await _postCardPay(
      '$_baseUrl/wxpay/transferFromWx2Card',
      {
        'txamt': amountStr,
        'payWay': '1',
        'openid': _openid,
        'idserial': info.idserial,
        'tradetype': 'WAP',
      },
    );

    return CampusCardParser.parseWeChatOrderResponse(data);
  }

  @override
  Future<String?> getWeChatDeepLink(String mwebUrl) async {
    try {
      final response = await _dio.get<dynamic>(
        mwebUrl,
        options: Options(
          headers: {
            'Referer': '$_baseUrl/',
            'User-Agent': _userAgent,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
          responseType: ResponseType.plain,
        ),
      );
      if (response.statusCode == 200 && response.data != null) {
        return CampusCardParser.extractWeChatDeepLink(response.data.toString());
      }
    } catch (e) {
      _log(CampusLogLevel.warning, 'getWeChatDeepLink error: $e');
    }
    return null;
  }

  @override
  Future<WeChatPayStatusResult> queryWeChatPayStatus({
    required String partnerjourno,
    required String returnurl,
  }) async {
    final currentOpenid = _openid;
    if (currentOpenid == null) {
      throw const AuthorizationException('未授权 (OpenID 为空)');
    }

    try {
      final response = await _dio.get<dynamic>(
        '$_baseUrl/wxpay/queryWxWapPayStatus',
        queryParameters: {
          'partnerjourno': partnerjourno,
          'openid': currentOpenid,
          'returnurl': returnurl,
        },
        options: Options(
          headers: {
            'User-Agent': _userAgent,
            'Referer':
                '$_baseUrl/cardpay/openCardPay?openid=$currentOpenid',
          },
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 400,
        ),
      );

      final location = response.headers.value('location') ?? '';
      final realPath = response.realUri.path;
      final body = response.data.toString();

      return CampusCardParser.parseWeChatPayStatus(
        location: location,
        realPath: realPath,
        body: body,
      );
    } catch (e) {
      return WeChatPayStatusResult(
        isSuccess: false,
        isPending: true,
        message: e.toString(),
      );
    }
  }

  @override
  Future<Map<String, dynamic>> queryOrderStatus(String paycode) async {
    final currentOpenid = _openid;
    if (currentOpenid == null) {
      throw const AuthorizationException('未授权 (OpenID 为空)');
    }

    final payload = {'paycode': paycode, 'openid': currentOpenid};
    final response = await _dio.get<dynamic>(
      '$_baseUrl/virtualcard/queryOrderStatus',
      queryParameters: {
        'openid': currentOpenid,
        'connect_redirect': '1',
        'datajson': DkywCrypto.encryptPayload(payload),
      },
      options: Options(
        headers: {
          'User-Agent': _userAgent,
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
          'Referer':
              '$_baseUrl/virtualcard/openVirtualcard?openid=$currentOpenid&displayflag=1&id=27',
        },
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode == 200 && response.data != null) {
      final decrypted =
          DkywCrypto.decryptServerResponse(response.data.toString());
      if (decrypted is Map<String, dynamic>) return decrypted;
      if (decrypted is Map) return Map<String, dynamic>.from(decrypted);
      if (response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
      throw const UpstreamChangedException('查询状态失败：响应格式异常');
    }

    throw NetworkFailureException('查询状态失败: ${response.statusCode}');
  }

  @override
  String getCampusCardHomeUrl() {
    if (_openid == null) return _authEntryUrl;
    return '$_baseUrl/homeCX/openHomePage?openid=$_openid&usertype=2';
  }
}
