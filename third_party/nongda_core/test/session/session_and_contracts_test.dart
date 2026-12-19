import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda_core/nongda_core.dart';

class _FakeAuthGateway implements AuthGateway {
  int loginCalls = 0;
  int exchangeCalls = 0;
  int tokenCalls = 0;
  bool failExchangeOnce = false;
  Completer<void>? loginGate;
  Completer<void>? tokenGate;
  String? lastUsername;
  String? lastPassword;
  String token = '';

  @override
  Future<AuthLoginResult> login(
    String username,
    String password, {
    CampusCookieJar? targetJar,
    void Function(String message)? onProgress,
  }) async {
    loginCalls++;
    lastUsername = username;
    lastPassword = password;
    if (loginGate != null) await loginGate!.future;
    final jar = targetJar ?? CampusCookieJar();
    jar.setCookies([
      CampusCookie(
        name: 'sid',
        value: 'v$loginCalls',
        domain: 'example.invalid',
        path: '/',
        hostOnly: true,
      ),
    ]);
    return AuthLoginResult(
      cookieJar: jar,
      identity: PortalIdentity(username: username, realName: '测试用户'),
    );
  }

  @override
  Future<bool> verifySsoSession(CampusHttpClient client) async => true;

  @override
  Future<void> exchangeCasTicket(
    CampusHttpClient client, {
    required Uri serviceUri,
    required String expectedHost,
    String? sessionCookieName,
    List<String> upgradeInsecureHosts = const [],
    Uri? referer,
    int maxHops = 10,
  }) async {
    exchangeCalls++;
    if (failExchangeOnce && exchangeCalls == 1) {
      throw const SessionExpiredException('ticket expired');
    }
    if (sessionCookieName != null) {
      client.cookieJar.setCookies([
        CampusCookie(
          name: sessionCookieName,
          value: 'session-$exchangeCalls',
          domain: expectedHost,
          path: '/',
          hostOnly: true,
        ),
      ]);
    }
  }

  @override
  Future<String> fetchYdjwxtToken(
    CampusHttpClient client, {
    Uri? oauthUri,
  }) async {
    tokenCalls++;
    if (tokenGate != null) await tokenGate!.future;
    return token;
  }
}

String _jwt(Map<String, dynamic> payload) {
  final header = base64Url.encode(utf8.encode('{"alg":"none"}')).replaceAll('=', '');
  final body = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
  return '$header.$body.sig';
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CampusCookie / CampusCookieJar', () {
    test('pathMatches 与默认 path 规则', () {
      expect(CampusCookie.pathMatches('/app', '/app'), isTrue);
      expect(CampusCookie.pathMatches('/app', '/app/page'), isTrue);
      expect(CampusCookie.pathMatches('/app', '/application'), isFalse);
      expect(CampusCookie.pathMatches('/app/', '/app/page'), isTrue);
      expect(CampusCookie.pathMatches('/', '/anything'), isTrue);
      expect(CampusCookie.pathMatches('/app', '/'), isFalse);

      final cookie = CampusCookie.parseSetCookie(
        'sid=abc',
        Uri.parse('https://example.invalid/a/b/c'),
      )!;
      expect(cookie.path, '/a/b');
      expect(cookie.domain, 'example.invalid');
      expect(cookie.hostOnly, isTrue);
      expect(cookie.secure, isFalse);

      final rootCookie = CampusCookie.parseSetCookie(
        'sid=abc',
        Uri.parse('https://example.invalid/x'),
      )!;
      expect(rootCookie.path, '/');
    });

    test('parseSetCookie 解析 Domain/Path/Secure/HttpOnly/SameSite 并小写域', () {
      final cookie = CampusCookie.parseSetCookie(
        'sid=abc; Path=/app; Domain=.Example.COM; HttpOnly; Secure; SameSite=Lax',
        Uri.parse('https://sub.example.com/app/page'),
      )!;
      expect(cookie.name, 'sid');
      expect(cookie.value, 'abc');
      expect(cookie.domain, 'example.com');
      expect(cookie.hostOnly, isFalse);
      expect(cookie.path, '/app');
      expect(cookie.secure, isTrue);
      expect(cookie.httpOnly, isTrue);
      expect(cookie.sameSite, 'lax');
      expect(cookie.matches(Uri.parse('https://sub.example.com/app/x')), isTrue);
      expect(cookie.matches(Uri.parse('https://example.com/app/x')), isTrue);
      expect(cookie.matches(Uri.parse('https://other.com/app/x')), isFalse);
      expect(cookie.matches(Uri.parse('http://sub.example.com/app/x')), isFalse);
      expect(cookie.matches(Uri.parse('https://sub.example.com/other')), isFalse);
    });

    test('parseSetCookie 拒绝畸形头并把跨域 Domain 钉到请求 host', () {
      final uri = Uri.parse('https://webvpn.hunau.edu.cn/https/abc/app');
      expect(CampusCookie.parseSetCookie('novalue', uri), isNull);
      expect(CampusCookie.parseSetCookie('=value', uri), isNull);
      expect(CampusCookie.parseSetCookie('  =x; Path=/', uri), isNull);

      final pinned = CampusCookie.parseSetCookie(
        'JSESSIONID=xyz; Domain=sam.hunau.edu.cn; Path=/selfservice',
        uri,
      )!;
      expect(pinned.domain, 'webvpn.hunau.edu.cn');
      expect(pinned.hostOnly, isTrue);
      expect(pinned.path, '/selfservice');
      expect(pinned.storageKey, 'host:webvpn.hunau.edu.cn|/selfservice|JSESSIONID');
      expect(
        pinned.matches(Uri.parse('https://webvpn.hunau.edu.cn/selfservice/a')),
        isTrue,
      );
      expect(pinned.matches(Uri.parse('https://sam.hunau.edu.cn/selfservice/a')), isFalse);

      final subDomain = CampusCookie.parseSetCookie(
        'a=1; Domain=example.com',
        Uri.parse('https://api.example.com/'),
      )!;
      expect(subDomain.hostOnly, isFalse);
      expect(subDomain.domain, 'example.com');
    });

    test('Max-Age 优先于 Expires，秒数/0 与过期判定', () {
      final now = DateTime.utc(2026, 12, 18, 12);
      final maxAge = CampusCookie.parseSetCookie(
        'a=1; Max-Age=3600; Expires=Wed, 21 Oct 2015 07:28:00 GMT',
        Uri.parse('https://example.invalid/'),
        now: now,
      )!;
      expect(maxAge.expires, now.add(const Duration(hours: 1)));
      expect(maxAge.isExpiredAt(now), isFalse);
      expect(maxAge.isExpiredAt(now.add(const Duration(hours: 1))), isTrue);

      final zero = CampusCookie.parseSetCookie(
        'a=1; Max-Age=0',
        Uri.parse('https://example.invalid/'),
        now: now,
      )!;
      expect(zero.isExpiredAt(now), isTrue);
      expect(zero.toJson()['expiresMs'], 0);

      final expiresOnly = CampusCookie.parseSetCookie(
        'a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT',
        Uri.parse('https://example.invalid/'),
        now: now,
      )!;
      expect(expiresOnly.expires, DateTime.utc(2015, 10, 21, 7, 28));
      expect(expiresOnly.isExpiredAt(now), isTrue);

      final future = CampusCookie.parseSetCookie(
        'a=1; Expires=Wed, 21 Oct 2037 07:28:00 GMT',
        Uri.parse('https://example.invalid/'),
        now: now,
      )!;
      expect(future.isExpiredAt(now), isFalse);
    });

    test('splitSetCookieHeaders 保留 Expires 中的逗号并拆开折叠头', () {
      final parts = CampusCookie.splitSetCookieHeaders([
        'a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT, b=2; Path=/',
        '   ',
        'c=3; Path=/app',
      ]);
      expect(parts, [
        'a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT',
        'b=2; Path=/',
        'c=3; Path=/app',
      ]);
      expect(CampusCookie.splitSetCookieHeaders([]), isEmpty);
    });

    test('CampusCookie JSON 往返保留字段并兼容缺省值', () {
      final cookie = CampusCookie.parseSetCookie(
        'sid=v; Domain=example.com; Path=/app; Max-Age=3600; Secure; HttpOnly; SameSite=Strict',
        Uri.parse('https://sub.example.com/app/'),
        now: DateTime.utc(2026),
      )!;
      final roundTrip = CampusCookie.fromJson(cookie.toJson());
      expect(roundTrip.name, 'sid');
      expect(roundTrip.value, 'v');
      expect(roundTrip.domain, 'example.com');
      expect(roundTrip.path, '/app');
      expect(roundTrip.hostOnly, isFalse);
      expect(roundTrip.expires, cookie.expires);
      expect(roundTrip.secure, isTrue);
      expect(roundTrip.httpOnly, isTrue);
      expect(roundTrip.sameSite, 'strict');

      final minimal = CampusCookie.fromJson({
        'name': 'n',
        'value': 'v',
        'domain': 'EXAMPLE.COM',
      });
      expect(minimal.domain, 'example.com');
      expect(minimal.path, '/');
      expect(minimal.hostOnly, isTrue);
      expect(minimal.expires, isNull);
      expect(minimal.toJson(), {
        'name': 'n',
        'value': 'v',
        'domain': 'example.com',
        'path': '/',
        'hostOnly': true,
      });
    });

    test('CookieJar 吸收/排序/请求头/删除/克隆/序列化', () {
      final now = DateTime.utc(2026, 12, 18);
      final jar = CampusCookieJar();
      jar.absorbFromResponse(
        Uri.parse('https://example.com/'),
        ['a=1; Path=/'],
        now: now,
      );
      jar.absorbFromResponse(
        Uri.parse('https://example.com/app/x'),
        ['b=2; Path=/app'],
        now: now,
      );
      jar.absorbFromResponse(
        Uri.parse('https://example.com/app/x'),
        ['expired=3; Max-Age=0'],
        now: now,
      );
      expect(jar.length, 2);
      expect(jar.cookieHeaderFor(Uri.parse('https://example.com/app/page'), now: now), 'b=2; a=1');
      expect(jar.cookieHeaderFor(Uri.parse('https://example.com/other'), now: now), 'a=1');
      expect(jar.cookieHeaderFor(Uri.parse('https://other.com/app/page'), now: now), isNull);
      expect(jar.hasCookie('example.com', 'a', now: now), isTrue);
      expect(jar.getCookie('EXAMPLE.COM', 'b', now: now)!.path, '/app');

      final jsonString = jar.toJsonString();
      final restored = CampusCookieJar.fromJsonString(jsonString);
      expect(restored.length, 2);
      expect(restored.cookieHeaderFor(Uri.parse('https://example.com/app/page'), now: now), 'b=2; a=1');
      expect(
        () => CampusCookieJar.fromJsonString('{"not":"list"}'),
        throwsA(isA<FormatException>()),
      );

      final clone = jar.clone();
      expect(clone.cookieHeaderFor(Uri.parse('https://example.com/app/page'), now: now), 'b=2; a=1');
      clone.clear();
      expect(clone.isEmpty, isTrue);
      expect(jar.isNotEmpty, isTrue);

      jar.setCookies([
        CampusCookie(
          name: 'sub',
          value: '4',
          domain: 'example.com',
          path: '/',
          hostOnly: false,
        ),
      ], now: now);
      expect(
        jar.cookiesFor(Uri.parse('https://api.example.com/'), now: now).map((c) => c.name),
        ['sub'],
      );
      expect(
        jar.cookiesFor(Uri.parse('https://example.com/'), now: now).map((c) => c.name),
        containsAll(['a', 'sub']),
      );
      jar.deleteHost('example.com');
      expect(jar.length, 0);
    });
  });

  group('CampusSessionManager', () {
    test('缺少凭据抛 AuthorizationException(missing_credentials)', () async {
      final gateway = _FakeAuthGateway();
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(),
      );
      await expectLater(
        manager.ensureAuthenticated(),
        throwsA(
          isA<AuthorizationException>()
              .having((e) => e.code, 'code', 'missing_credentials')
              .having((e) => e.message, 'message', '缺少登录凭据，请先登录'),
        ),
      );
      expect(gateway.loginCalls, 0);
      expect(manager.hasActiveCookies, isFalse);
    });

    test('登录后复用内存会话，不重复调用 gateway', () async {
      final gateway = _FakeAuthGateway();
      final credStore = InMemoryCredentialStore(
        const CampusCredentials(username: 'user', password: 'pw'),
      );
      final kv = InMemoryKeyValueStore();
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: credStore,
        keyValueStore: kv,
      );

      final first = await manager.ensureAuthenticated();
      expect(first.identity!.username, 'user');
      expect(first.identity!.realName, '测试用户');
      expect(manager.identity, first.identity);
      expect(manager.hasActiveCookies, isTrue);
      expect(gateway.loginCalls, 1);
      expect(gateway.lastPassword, 'pw');
      expect(await kv.getString(CampusSessionManager.defaultCookieStorageKey), isNotNull);

      final second = await manager.ensureAuthenticated();
      expect(second.cookieJar, same(manager.cookieJar));
      expect(gateway.loginCalls, 1);
    });

    test('loginWithCredentials 保存去空格用户名并持久化', () async {
      final gateway = _FakeAuthGateway();
      final credStore = InMemoryCredentialStore();
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: credStore,
      );
      await manager.loginWithCredentials('  user  ', ' pw ', saveCredentials: true);
      expect(gateway.loginCalls, 1);
      expect(gateway.lastUsername, '  user  ');
      final saved = await credStore.readCredentials();
      expect(saved!.username, 'user');
      expect(saved.password, ' pw ');
    });

    test('从 KeyValueStore 恢复 cookie 且不触发登录', () async {
      final kv = InMemoryKeyValueStore();
      final gateway = _FakeAuthGateway();
      final first = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(
          const CampusCredentials(username: 'user', password: 'pw'),
        ),
        keyValueStore: kv,
      );
      await first.ensureAuthenticated();
      expect(gateway.loginCalls, 1);

      final secondGateway = _FakeAuthGateway();
      final second = CampusSessionManager(
        authGateway: secondGateway,
        credentialStore: InMemoryCredentialStore(),
        keyValueStore: kv,
      );
      expect(second.hasActiveCookies, isFalse);
      final restored = await second.ensureAuthenticated();
      expect(secondGateway.loginCalls, 0);
      expect(second.hasActiveCookies, isTrue);
      expect(restored.cookieJar.cookieHeaderFor(Uri.parse('https://example.invalid/')), 'sid=v1');
    });

    test('并发 ensureAuthenticated 共享同一次登录（singleflight）', () async {
      final gateway = _FakeAuthGateway()..loginGate = Completer<void>();
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(
          const CampusCredentials(username: 'user', password: 'pw'),
        ),
      );
      final f1 = manager.ensureAuthenticated();
      final f2 = manager.ensureAuthenticated();
      gateway.loginGate!.complete();
      final results = await Future.wait([f1, f2]);
      expect(results, hasLength(2));
      expect(gateway.loginCalls, 1);
      expect(results[0].identity, results[1].identity);
    });

    test('clearSession 清空 cookie/identity/token/持久化与凭据', () async {
      final gateway = _FakeAuthGateway();
      final kv = InMemoryKeyValueStore();
      final credStore = InMemoryCredentialStore(
        const CampusCredentials(username: 'user', password: 'pw'),
      );
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: credStore,
        keyValueStore: kv,
      );
      await manager.ensureAuthenticated();
      expect(await kv.getString(CampusSessionManager.defaultCookieStorageKey), isNotNull);

      await manager.clearSession();
      expect(manager.hasActiveCookies, isFalse);
      expect(manager.identity, isNull);
      expect(manager.cachedYdjwxtToken, isNull);
      expect(await kv.getString(CampusSessionManager.defaultCookieStorageKey), isNull);
      // 默认不清凭据。
      expect(await credStore.readCredentials(), isNotNull);

      await manager.clearSession(clearCredentials: true);
      expect(await credStore.readCredentials(), isNull);
    });

    test('extractJwtExpiry 支持秒/毫秒 exp 并拒绝非 JWT', () {
      final seconds = CampusSessionManager.extractJwtExpiry(_jwt({'exp': 1700000000}));
      expect(seconds, DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000));

      final millis = CampusSessionManager.extractJwtExpiry(
        _jwt({'exp': 1700000000000}),
      );
      expect(millis, DateTime.fromMillisecondsSinceEpoch(1700000000000));

      expect(CampusSessionManager.extractJwtExpiry('not-a-jwt'), isNull);
      expect(CampusSessionManager.extractJwtExpiry('a.b'), isNull);
      expect(CampusSessionManager.extractJwtExpiry(_jwt({'exp': '1700000000'})), isNull);
      expect(CampusSessionManager.extractJwtExpiry(_jwt({'sub': 'x'})), isNull);
      expect(CampusSessionManager.extractJwtExpiry('a.@@@.c'), isNull);
    });

    test('getYdjwxtToken 缓存 token、forceRefresh 重新获取', () async {
      final gateway = _FakeAuthGateway()
        ..token = _jwt({
          'exp': DateTime.now()
              .add(const Duration(hours: 2))
              .millisecondsSinceEpoch,
        });
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(
          const CampusCredentials(username: 'user', password: 'pw'),
        ),
      );
      final t1 = await manager.getYdjwxtToken();
      final t2 = await manager.getYdjwxtToken();
      expect(t1, gateway.token);
      expect(t2, t1);
      expect(gateway.tokenCalls, 1);
      expect(manager.cachedYdjwxtToken, t1);

      final t3 = await manager.getYdjwxtToken(forceRefresh: true);
      expect(t3, gateway.token);
      expect(gateway.tokenCalls, 2);
    });

    test('ensureSubsystemSession 遇到 SessionExpiredException 重登并重试，cookie 命中时跳过', () async {
      final gateway = _FakeAuthGateway()..failExchangeOnce = true;
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(
          const CampusCredentials(username: 'user', password: 'pw'),
        ),
      );
      await manager.ensureAuthenticated();
      expect(gateway.loginCalls, 1);

      await manager.ensureSubsystemSession(
        serviceUri: Uri.parse('https://sub.example.invalid/cas'),
        expectedHost: 'sub.example.invalid',
        sessionCookieName: 'JSESSIONID',
      );
      expect(gateway.exchangeCalls, 2);
      expect(gateway.loginCalls, 2);
      expect(manager.cookieJar.hasCookie('sub.example.invalid', 'JSESSIONID'), isTrue);

      await manager.ensureSubsystemSession(
        serviceUri: Uri.parse('https://sub.example.invalid/cas'),
        expectedHost: 'sub.example.invalid',
        sessionCookieName: 'JSESSIONID',
      );
      expect(gateway.exchangeCalls, 2);
    });

    test('runWithSession 会话过期重试一次，关闭重试时直接抛出', () async {
      final gateway = _FakeAuthGateway();
      final manager = CampusSessionManager(
        authGateway: gateway,
        credentialStore: InMemoryCredentialStore(
          const CampusCredentials(username: 'user', password: 'pw'),
        ),
      );
      var attempts = 0;
      final result = await manager.runWithSession((client) async {
        attempts++;
        if (attempts == 1) throw const SessionExpiredException();
        return 'ok';
      });
      expect(result, 'ok');
      expect(attempts, 2);
      expect(gateway.loginCalls, 2);

      var noRetryAttempts = 0;
      await expectLater(
        manager.runWithSession(
          (client) async {
            noRetryAttempts++;
            throw const SessionExpiredException();
          },
          retryOnSessionExpired: false,
        ),
        throwsA(isA<SessionExpiredException>()),
      );
      expect(noRetryAttempts, 1);
    });
  });

  group('HunauAuthGateway exchangeCasTicket 契约', () {
    test('CAS 返回 200 必须抛统一认证已过期', () async {
      final adapter = _FakeAdapter(
        (_) => ResponseBody.fromString(
          '<html>登录页</html>',
          200,
          headers: {
            'content-type': ['text/html; charset=utf-8'],
          },
        ),
      );
      final dio = Dio(BaseOptions(validateStatus: (_) => true))
        ..httpClientAdapter = adapter;
      final client = CampusHttpClient(dio: dio);
      final gateway = HunauAuthGateway();
      await expectLater(
        gateway.exchangeCasTicket(
          client,
          serviceUri: Uri.parse('https://sub.example.invalid/cas'),
          expectedHost: 'sub.example.invalid',
        ),
        throwsA(
          isA<SessionExpiredException>().having(
            (e) => e.message,
            'message',
            '统一认证已过期，请重新登录',
          ),
        ),
      );
    });

    test('CAS 302 带 ticket 后跟随到目标域并吸收 JSESSIONID', () async {
      const ticketLocation =
          'https://sso.hunau.edu.cn/cas/login?service=https%3A%2F%2Fsub.example.invalid%2Fcas&ticket=ST-1-test';
      final adapter = _FakeAdapter((options) {
        if (options.uri.host == 'sso.hunau.edu.cn') {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [ticketLocation],
            },
          );
        }
        return ResponseBody.fromString(
          '<html>子系统首页</html>',
          200,
          headers: {
            'content-type': ['text/html; charset=utf-8'],
            'set-cookie': ['JSESSIONID=abc123; Path=/'],
          },
        );
      });
      final dio = Dio(BaseOptions(validateStatus: (_) => true))
        ..httpClientAdapter = adapter;
      final client = CampusHttpClient(dio: dio);
      final gateway = HunauAuthGateway();
      await gateway.exchangeCasTicket(
        client,
        serviceUri: Uri.parse('https://sub.example.invalid/cas'),
        expectedHost: 'sub.example.invalid',
        sessionCookieName: 'JSESSIONID',
      );

      expect(adapter.requests, hasLength(2));
      expect(adapter.requests[0].uri.host, 'sso.hunau.edu.cn');
      expect(adapter.requests[1].uri.host, 'sub.example.invalid');
      expect(adapter.requests[1].uri.queryParameters['ticket'], 'ST-1-test');
      expect(client.cookieJar.hasCookie('sub.example.invalid', 'JSESSIONID'), isTrue);
      expect(client.cookieJar.cookiesFor(Uri.parse('https://sub.example.invalid/')).single.value, 'abc123');
    });
  });

  group('CampusHttpClient / CampusHttpResponse 静态逻辑', () {
    test('isRedirectStatus / encodeForm / decodeBody 字符集处理', () {
      expect(CampusHttpClient.isRedirectStatus(301), isTrue);
      expect(CampusHttpClient.isRedirectStatus(302), isTrue);
      expect(CampusHttpClient.isRedirectStatus(303), isTrue);
      expect(CampusHttpClient.isRedirectStatus(307), isTrue);
      expect(CampusHttpClient.isRedirectStatus(308), isTrue);
      expect(CampusHttpClient.isRedirectStatus(200), isFalse);
      expect(CampusHttpClient.isRedirectStatus(404), isFalse);

      expect(
        CampusHttpClient.encodeForm([
          const MapEntry('a b', 'c&d'),
          const MapEntry('x', '中'),
        ]),
        'a+b=c%26d&x=%E4%B8%AD',
      );

      expect(
        CampusHttpClient.decodeBody(
          Uint8List.fromList(utf8.encode('中文内容')),
          'text/html; charset=utf-8',
        ),
        '中文内容',
      );
      expect(
        CampusHttpClient.decodeBody(
          Uint8List.fromList([0xE9]),
          'text/html; charset=iso-8859-1',
        ),
        'é',
      );
      expect(
        CampusHttpClient.decodeBody(
          Uint8List.fromList(utf8.encode('<meta charset="iso-8859-1">')),
          null,
        ),
        '<meta charset="iso-8859-1">',
      );
      expect(CampusHttpClient.decodeBody(Uint8List(0), null), '');
    });

    test('CampusHttpResponse 头查询大小写不敏感', () {
      final response = CampusHttpResponse(
        statusCode: 302,
        finalUri: Uri.parse('https://example.invalid/'),
        headers: const {
          'Set-Cookie': ['a=1', 'b=2'],
          'Location': ['/next'],
        },
        body: '',
        rawBytes: Uint8List(0),
        hops: const [],
      );
      expect(response.headerValue('location'), '/next');
      expect(response.headerValue('SET-COOKIE'), 'a=1');
      expect(response.headerValues('set-cookie'), ['a=1', 'b=2']);
      expect(response.headerValue('missing'), isNull);
      expect(response.headerValues('missing'), isEmpty);
    });

    test('CampusEndpoints 常量与异常 toString/默认值', () {
      expect(CampusEndpoints.ssoLoginUrl, 'https://sso.hunau.edu.cn/cas/login');
      expect(CampusEndpoints.repairsCasUrl, 'https://bxpt.hunau.edu.cn/relax/sso/cas/login');
      expect(CampusEndpoints.xgxtCasUrl, 'https://xgxt.hunau.edu.cn/cas');
      expect(CampusEndpoints.finServBaseUrl, 'https://fin-serv.hunau.edu.cn');
      expect(CampusEndpoints.defaultUpgradeInsecureHosts, contains('bxpt.hunau.edu.cn'));

      expect(const CampusException('boom').toString(), 'CampusException: boom');
      expect(
        const NetworkFailureException('net down', 'network_x').toString(),
        'NetworkFailureException(network_x): net down',
      );
      expect(const SessionExpiredException().message, 'Session expired');
      expect(const AuthorizationException().message, 'Unauthorized');
      expect(const AuthException().message, 'Authentication failed');
      expect(const UpstreamChangedException().message, 'Upstream response format changed');
      expect(const NetworkFailureException().message, 'Network request failed');
    });
  });

  group('PortalIdentity / SemesterUtils', () {
    test('PortalIdentity.parse 解析已登录门户，拒绝登录页/多块/缺字段', () {
      const valid = '''
<div class="infoTxt"><em>张三</em><span>学号：20240001</span></div>
''';
      final identity = PortalIdentity.parse(valid)!;
      expect(identity.username, '20240001');
      expect(identity.realName, '张三');
      expect(identity.copyWith(realName: '李四').realName, '李四');
      expect(identity.copyWith(realName: '李四').username, '20240001');
      expect(
        identity,
        const PortalIdentity(username: '20240001', realName: '张三'),
      );

      expect(
        PortalIdentity.parse(
          '<input type="password" /><div class="infoTxt"><em>张三</em>学号：20240001</div>',
        ),
        isNull,
      );
      expect(
        PortalIdentity.parse(
          '<div class="infoTxt"><em>张三</em>学号：1</div>'
          '<div class="infoTxt"><em>李四</em>学号：2</div>',
        ),
        isNull,
      );
      expect(
        PortalIdentity.parse('<div class="infoTxt"><em>张三</em></div>'),
        isNull,
      );
      expect(PortalIdentity.parse('<div>登录</div>'), isNull);
    });

    test('SemesterUtils.isCurrentSemester 以 firstWeekMonday 窗口优先', () {
      final monday = DateTime(2026, 9, 7);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 8, 24), firstWeekMonday: monday), isTrue);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 8, 23), firstWeekMonday: monday), isFalse);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 9, 7), firstWeekMonday: monday), isTrue);
      // firstWeekMonday + 26*7 天仍在窗口内，再多一天出窗口。
      expect(
        SemesterUtils.isCurrentSemester(
          DateTime(2027, 3, 8).add(const Duration(days: 26 * 7)),
          firstWeekMonday: DateTime(2027, 3, 8),
        ),
        isTrue,
      );
      expect(
        SemesterUtils.isCurrentSemester(
          DateTime(2027, 3, 8).add(const Duration(days: 26 * 7 + 1)),
          firstWeekMonday: DateTime(2027, 3, 8),
        ),
        isFalse,
      );
    });

    test('SemesterUtils.isCurrentSemester 无 firstWeekMonday 按参考时间分秋季/春季', () {
      final autumnRef = DateTime(2026, 12, 18);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 8, 1), referenceTime: autumnRef), isTrue);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 7, 31, 23, 59), referenceTime: autumnRef), isFalse);
      expect(
        SemesterUtils.isCurrentSemester(DateTime(2027, 2, 15, 23, 59, 59), referenceTime: autumnRef),
        isTrue,
      );
      expect(SemesterUtils.isCurrentSemester(DateTime(2027, 2, 16), referenceTime: autumnRef), isFalse);

      final springRef = DateTime(2026, 3, 1);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 2, 16), referenceTime: springRef), isTrue);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 2, 15), referenceTime: springRef), isFalse);
      expect(
        SemesterUtils.isCurrentSemester(DateTime(2026, 7, 31, 23, 59, 59), referenceTime: springRef),
        isTrue,
      );
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 8, 1), referenceTime: springRef), isFalse);

      // 1 月/2 月上旬参考时间属于上一年 8 月开始的秋季学期。
      final janRef = DateTime(2027, 1, 10);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 9, 1), referenceTime: janRef), isTrue);
      expect(SemesterUtils.isCurrentSemester(DateTime(2026, 7, 1), referenceTime: janRef), isFalse);
    });
  });

  group('DkywCrypto', () {
    test('handleKey 加密/解密为互逆置换', () {
      expect(DkywCrypto.handleKey('0123456789abcdef', true), '9876543210fedcba');
      expect(
        DkywCrypto.handleKey(DkywCrypto.handleKey('0123456789abcdef', true), false),
        '0123456789abcdef',
      );
      final randomKey = DkywCrypto.genKey();
      expect(randomKey, hasLength(16));
      expect(RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(randomKey), isTrue);
    });

    test('encryptPayload/decryptPayload 往返 Map 与字符串', () {
      final encrypted = DkywCrypto.encryptPayload({'a': 1, 'b': '中文', 'c': [1, 2]});
      expect(encrypted.length, greaterThan(16));
      expect(DkywCrypto.decryptPayload(encrypted), {
        'a': 1,
        'b': '中文',
        'c': [1, 2],
      });
      expect(DkywCrypto.decryptPayload('short'), 'short');
      expect(DkywCrypto.decryptPayload('1234567890123456'), '1234567890123456');
    });

    test('decryptServerResponse 兼容 Map/JSON 字符串/HTML 转义/裸响应', () {
      final encrypted = DkywCrypto.encryptPayload({'success': true, 'n': 7});
      final decryptedMap = DkywCrypto.decryptServerResponse({'datajson': encrypted});
      expect(decryptedMap, {'success': true, 'n': 7});

      final decryptedJson = DkywCrypto.decryptServerResponse(
        jsonEncode({'datajson': encrypted}),
      );
      expect(decryptedJson, {'success': true, 'n': 7});

      final decryptedHtml = DkywCrypto.decryptServerResponse(
        '"{&quot;datajson&quot;:&quot;$encrypted&quot;}"',
      );
      expect(decryptedHtml, {'success': true, 'n': 7});

      final plainMap = {'ok': 1};
      expect(DkywCrypto.decryptServerResponse(plainMap), same(plainMap));
      expect(DkywCrypto.decryptServerResponse(null), isNull);
      expect(DkywCrypto.decryptServerResponse('plain'), 'plain');
    });
  });
}
