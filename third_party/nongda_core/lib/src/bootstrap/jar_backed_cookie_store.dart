import 'package:cookie_jar/cookie_jar.dart';

import '../auth/campus_cookie_jar.dart';

/// 用 [CampusCookieJar] 承载 `dio_cookie_manager` 的存储。
///
/// 为什么需要这层：`dio_cookie_manager` 只认 `package:cookie_jar` 的
/// [CookieJar] 接口，而全仓库所有会话逻辑都围绕 [CampusCookieJar]
/// （Rust 风格 host-only / 域匹配 / `Set-Cookie` 折叠切分）。
/// 直接把 `dio_cookie_manager` 自带 jar 塞进 Dio 会造成**两套 Cookie 体系**
/// ——这正是当前 App 里会话不同步的根因，必须避免在新装配层重演。
///
/// 映射是等价的：
/// - `loadForRequest` → [CampusCookieJar.cookieHeaderFor]，但走 `cookiesFor`
///   以便保留 `Secure` / `HttpOnly` 属性到 [Cookie] 对象；
/// - `saveFromResponse` → [CampusCookieJar.absorbFromResponse]；
/// - `deleteAll` / `delete` → 清空或按 host 删除。
class JarBackedCookieStore implements CookieJar {
  JarBackedCookieStore(this._jar);

  final CampusCookieJar _jar;

  /// 过期判定由 [CampusCookieJar] 内部负责，这里恒为 `false`。
  @override
  bool get ignoreExpires => false;

  @override
  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    if (cookies.isEmpty) return;
    // 统一走 absorbFromResponse：它会重新解析 domain / path / 过期规则，
    // 与直连请求（CampusHttpClient）保持同一套判定。
    _jar.absorbFromResponse(uri, cookies.map(_toSetCookieHeader).toList());
  }

  @override
  Future<List<Cookie>> loadForRequest(Uri uri) async {
    final matched = _jar.cookiesFor(uri);
    if (matched.isEmpty) return <Cookie>[];
    return matched.map(_toIoCookie).toList();
  }

  @override
  Future<void> deleteAll() async {
    _jar.clear();
  }

  @override
  Future<void> delete(Uri uri, [bool withDomainSharedCookie = false]) async {
    _jar.deleteHost(uri.host, includeSubdomains: withDomainSharedCookie);
  }

  static Cookie _toIoCookie(CampusCookie cookie) {
    final io = Cookie(cookie.name, cookie.value)
      ..path = cookie.path
      ..secure = cookie.secure
      ..httpOnly = cookie.httpOnly;
    // hostOnly 的 Domain 必须留空，否则 dart:io 会按域共享发送。
    if (!cookie.hostOnly) {
      io.domain = cookie.domain;
    }
    final expires = cookie.expires;
    if (expires != null) {
      io.expires = expires;
    }
    return io;
  }

  static String _toSetCookieHeader(Cookie cookie) {
    final buffer = StringBuffer('${cookie.name}=${cookie.value}');
    final path = cookie.path;
    if (path != null && path.isNotEmpty) buffer.write('; Path=$path');
    final domain = cookie.domain;
    if (domain != null && domain.isNotEmpty) buffer.write('; Domain=$domain');
    final expires = cookie.expires;
    if (expires != null) {
      buffer.write('; Expires=${_httpDate(expires.toUtc())}');
    }
    final maxAge = cookie.maxAge;
    if (maxAge != null) buffer.write('; Max-Age=$maxAge');
    if (cookie.secure) buffer.write('; Secure');
    if (cookie.httpOnly) buffer.write('; HttpOnly');
    return buffer.toString();
  }

  static const List<String> _weekdays = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun',
  ];
  static const List<String> _months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// RFC 7231 IMF-fixdate，固定英文缩写，避免依赖 `dart:io` 的 `HttpDate`
  /// 在非英文 locale 下的输出差异。
  static String _httpDate(DateTime utc) {
    final weekday = _weekdays[utc.weekday - 1];
    final month = _months[utc.month - 1];
    final day = utc.day.toString().padLeft(2, '0');
    final hour = utc.hour.toString().padLeft(2, '0');
    final minute = utc.minute.toString().padLeft(2, '0');
    final second = utc.second.toString().padLeft(2, '0');
    return '$weekday, $day $month ${utc.year} '
        '$hour:$minute:$second GMT';
  }
}
