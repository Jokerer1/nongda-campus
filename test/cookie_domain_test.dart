import 'package:nongda_core/nongda_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CampusCookie.parseSetCookie 的 Domain 归属', () {
    test('同一个域的 Cookie 保留原样', () {
      final cookie = CampusCookie.parseSetCookie(
        'JSESSIONID=abc123; Path=/; Domain=webvpn.hunau.edu.cn; HttpOnly',
        Uri.parse('https://webvpn.hunau.edu.cn/https/abc/cas/login'),
      );
      expect(cookie, isNotNull);
      expect(cookie!.domain, 'webvpn.hunau.edu.cn');
      expect(cookie.hostOnly, isFalse);
      expect(cookie.name, 'JSESSIONID');
    });

    test('父域 Cookie（.hunau.edu.cn）挂父域，不算跨域', () {
      final cookie = CampusCookie.parseSetCookie(
        'CAS_TICKET=t1; Domain=.hunau.edu.cn; Path=/',
        Uri.parse('https://portal.hunau.edu.cn/fusion/cas/login'),
      );
      expect(cookie, isNotNull);
      expect(cookie!.domain, 'hunau.edu.cn');
      expect(cookie.hostOnly, isFalse);
    });

    test('WebVPN 代理带回被代理站点的域：改挂到请求域名，不抛异常', () {
      // webvpn 的响应里带着 Domain=sam.hunau.edu.cn，
      // 以前这里会抛 AuthException，导致 WebVPN 永远停在 CAS 登录页。
      final cookie = CampusCookie.parseSetCookie(
        'route=deadbeef; Path=/; Domain=sam.hunau.edu.cn; Secure',
        Uri.parse('https://webvpn.hunau.edu.cn/https/7777/sam/selfservice/'),
      );
      expect(cookie, isNotNull);
      expect(cookie!.domain, 'webvpn.hunau.edu.cn');
      expect(cookie.hostOnly, isTrue, reason: '改挂后必须是 host-only，不能再撒给子域');
      expect(cookie.value, 'deadbeef');
      expect(cookie.secure, isTrue);
    });

    test('没有 Domain 属性的 Cookie 默认 host-only', () {
      final cookie = CampusCookie.parseSetCookie(
        'sid=xyz; Path=/selfservice',
        Uri.parse('https://sam.hunau.edu.cn/selfservice/index.jsf'),
      );
      expect(cookie, isNotNull);
      expect(cookie!.domain, 'sam.hunau.edu.cn');
      expect(cookie.hostOnly, isTrue);
      expect(cookie.path, '/selfservice');
    });

    test('挂错域的 Cookie 只落到请求域名上，不会污染别的域', () {
      final jar = CampusCookieJar();
      jar.absorbFromResponse(
        Uri.parse('https://webvpn.hunau.edu.cn/https/7777/portal/'),
        ['token=t9; Domain=portal.hunau.edu.cn; Path=/'],
      );
      expect(jar.isEmpty, isFalse);
      final stored = jar.allCookies.single;
      expect(stored.domain, 'webvpn.hunau.edu.cn');
      // 去 portal.hunau.edu.cn 时不应带上它
      final forPortal = jar.cookiesFor(Uri.parse('https://portal.hunau.edu.cn/fusion/app/list'));
      expect(forPortal, isEmpty);
      // 回 webvpn 时才带
      final forVpn = jar.cookiesFor(
        Uri.parse('https://webvpn.hunau.edu.cn/https/7777/portal/'),
      );
      expect(forVpn.map((c) => c.name), contains('token'));
    });
  });
}
