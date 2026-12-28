import 'dart:io';

import 'package:nongda_core/nongda_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:path_provider/path_provider.dart';

import '../../core/log_redactor.dart';
import '../../core/webvpn_hex.dart';

/// 缴费平台（ehall）探针。
///
/// 和自检页里那堆逻辑分开放，避免再往已经改烂的文件里塞东西。
/// 目标很简单：拿 App 手里的 TGC 去换 ehall 的票，然后看它首页长什么样、
/// 有没有能直接调的数据接口。
/// WebVPN 探测：深信服 Sangfor，登录走同一套芯盾 CIMS。
/// App 手里已有 CAS 的 TGC（sessionDio 的 cookie jar），直接敲 webvpn 的
/// cas 入口，看 CAS 认不认这个 service——认则 302 带 ticket 落到 VPN 首页，
/// 不认就停在登录页。
Future<List<(String, String)>> probeWebvpn(CampusApi api) async {
  final out = <(String, String)>[];
  const loginUrl = 'https://webvpn.hunau.edu.cn/login?cas_login=true';
  const svc = 'https://webvpn.hunau.edu.cn/login?cas_login=true';
  final dio = api.sessionDio.dio;

  // 第一步：跟一次，拿到 VPN 改写后的 CAS 路径（/https/<hex>/cas/login）。
  String hexPath = '';
  try {
    final r = await dio.get<dynamic>(
      loginUrl,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        followRedirects: false,
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    final loc = r.headers.value('location') ?? '';
    final m = RegExp(r'/https/([0-9a-fA-F]+)/').firstMatch(loc);
    if (m != null) hexPath = m.group(0)!;
    out.add((
      'WebVPN 首跳（${r.statusCode}）',
      [
        if (loc.isNotEmpty) '→ $loc' else '（无 location）',
        hexPath.isEmpty ? '⚠ 没解析出 /https/<hex>/' : '✅ 解析到 $hexPath',
      ].join('\n'),
    ));
  } on DioException catch (e) {
    out.add(('WebVPN 首跳异常', '${e.type} ${e.message ?? ''}'.trim()));
  }

  if (hexPath.isEmpty) return out;

  // 第二步：走标准 CAS 入口。webvpn 的 cas_login=true 本来就会把浏览器送到
  // sso.hunau.edu.cn/cas/login?service=webvpn/login?cas_login=true；
  // 首跳返回的 /https/<hex>/cas/login 是 webvpn 改写过的版本，走它等于让
  // CAS 从 VPN 网关那一侧看来源，而且 TGC 存在 sso 域下、按域过滤不会跟着
  // 发到 webvpn 域，CAS 永远认不出人。
  final standard =
      'https://sso.hunau.edu.cn/cas/login?service=${Uri.encodeComponent(svc)}';
  try {
    final r2 = await dio.get<dynamic>(
      standard,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        followRedirects: true,
        receiveTimeout: const Duration(seconds: 25),
      ),
    );
    // dio 重定向到相对 location 时 realUri 可能是相对路径，补上 host 再说。
    final rawUrl = r2.realUri.toString();
    final finalUrl = rawUrl.startsWith('/')
        ? 'https://webvpn.hunau.edu.cn$rawUrl'
        : rawUrl;
    final names = (r2.headers['set-cookie'] ?? const <String>[])
        .map((c) => c.split('=').first.trim())
        .where((n) => n.isNotEmpty)
        .toList();
    // 深信服在 CAS 回调校验通过后发 wengine_vpn_ticket，那才是「VPN 认过人」
    // 的凭据；之后还停在 /cas/login 是内网站点自己又要一次 CAS，不代表 VPN
    // 没通。上一版只看 finalUrl 就判失败，把成功报成了失败。
    final gotTicket = names.any((n) => n.contains('wengine_vpn_ticket'));
    out.add((
      'WebVPN 标准 CAS（${r2.statusCode}，${names.length} 个 Set-Cookie）',
      [
        '最终地址 $finalUrl',
        if (names.isNotEmpty) 'Set-Cookie: ${names.join(', ')}',
        gotTicket
            ? '✅ VPN 已认人（拿到 wengine_vpn_ticket）'
            : finalUrl.contains('cas/login')
                ? '⚠ CAS 没放行（TGC 没带上，或 service 不在白名单）'
                : '✅ 越过 CAS 登录页',
      ].join('\n'),
    ));
  } on DioException catch (e) {
    out.add(('WebVPN 标准 CAS 异常', '${e.type} ${e.message ?? ''}'.trim()));
  }

  // 第三步：回退到 VPN 改写的路径，但手动把 CAS 的票塞进 Cookie 头。
  // host 从 sso.hunau.edu.cn 换成 webvpn.hunau.edu.cn，jar 按域过滤不会自动
  // 带 TGC，必须自己拼；用 allCookies 遍历而不是 cookieHeaderFor(uri) 猜。
  final tgc = api.cookieJar.allCookies
      .where((c) => c.domain.endsWith('hunau.edu.cn'))
      .map((c) => '${c.name}=${c.value}')
      .join('; ');
  if (tgc.isEmpty) {
    out.add(('WebVPN 票据', '⚠ jar 里没有任何 hunau.edu.cn 的 Cookie，没法续会话'));
    return out;
  }
  final proxied = 'https://webvpn.hunau.edu.cn$hexPath'
      'cas/login?service=${Uri.encodeComponent(svc)}';
  try {
    final r3 = await dio.get<dynamic>(
      proxied,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 500,
        followRedirects: true,
        receiveTimeout: const Duration(seconds: 25),
        headers: {'cookie': tgc},
      ),
    );
    final finalUrl = r3.realUri.toString();
    final names = (r3.headers['set-cookie'] ?? const <String>[])
        .map((c) => c.split('=').first.trim())
        .where((n) => n.isNotEmpty)
        .toList();
    final gotTicket3 = names.any((n) => n.contains('wengine_vpn_ticket'));
    out.add((
      'WebVPN 代理 CAS + 手动票据（${r3.statusCode}，${names.length} 个 Set-Cookie）',
      [
        '最终地址 $finalUrl',
        if (names.isNotEmpty) 'Set-Cookie: ${names.join(', ')}',
        gotTicket3
            ? '✅ VPN 已认人（拿到 wengine_vpn_ticket）'
            : finalUrl.contains('cas/login')
                ? '⚠ 仍停在 CAS 登录页'
                : '✅ 越过 CAS 登录页（有戏）',
      ].join('\n'),
    ));
  } on DioException catch (e) {
    out.add(('WebVPN 代理 CAS 异常', '${e.type} ${e.message ?? ''}'.trim()));
  }

  // 第四步：验隧道。手上有 wengine_vpn_ticket 不等于真能用——能证的只有
  // 「经网关取到内网内容」。拿 /https/<hex>/ 和 /https/<hex>/portal 各试一次，
  // 回来的不是 CAS 登录页就说明这条隧道通了。
  for (final tail in const ['', 'portal']) {
    final url = 'https://webvpn.hunau.edu.cn$hexPath$tail';
    try {
      final r4 = await dio.get<dynamic>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final raw4 = r4.realUri.toString();
      final u4 =
          raw4.startsWith('/') ? 'https://webvpn.hunau.edu.cn$raw4' : raw4;
      final body4 = r4.data?.toString() ?? '';
      // 「统一登录门户」是 webvpn 自己的登录页，正文里带 __vpn_hostname_data
      // ——上一版只看"没跳到 cas/login"就判隧道通，把这个页当成内网内容了。
      // 真通了的标志是正文标题属于被代理站点，不是 webvpn 自己。
      final isVpnLogin = u4.contains('/cas/login') ||
          body4.contains('统一登录门户') ||
          body4.contains('__vpn_hostname_data');
      out.add((
        'WebVPN 隧道 /https/<hex>/$tail（${r4.statusCode}，${body4.length} 字符）',
        [
          '最终地址 $u4',
          isVpnLogin
              ? '⚠ 还是 webvpn 自己的登录门户（这个 hex 解出来是 webvpn 本身，不是内网站点）'
              : '✅ 取到内网内容（隧道通）',
          if (body4.isNotEmpty)
            '正文 ${body4.substring(0, body4.length > 1000 ? 1000 : body4.length)}',
        ].join('\n'),
      ));
    } on DioException catch (e) {
      out.add(('WebVPN 隧道 /$tail 异常', '${e.type} ${e.message ?? ''}'.trim()));
    }
  }

  // 第五步：用反推出来的站点 id 直接代理内网站点。
  // `/https/<域名>/` 这种写法网关不认（实测三条全被退回 CAS），真正认的是
  // `__vpn_app_hostname_data` 那种 32 字节 id，算法见 lib/core/webvpn_hex.dart：
  //   id = "wwwvpnisthebest!" 的 hex + AES-128-CFB(域名)，key/iv 同串。
  // 拿 sso 做过对照：用它算出的 id 请求 /selfservice/ 回 404（sso 自己的 404，
  // 说明请求真转过去了），随便编的 id 只会 302 回 /login。
  final hexTargets = <String>[
    webvpnUrl('sam.hunau.edu.cn', 'selfservice/') ?? '',
    // SAM 的内网真身是 http://10.0.0.11:8080（webvpn 报错页里露出来的）。
    // 走域名那个 id 时网关会 302 到绝对地址 http://10.0.0.11:8080/…，而网关
    // 不改写 Location，于是报 CONNECTION_FAILED；直接按 IP+端口 的 id 试一次。
    webvpnUrl('10.0.0.11:8080', 'selfservice/', 'http') ?? '',
    webvpnUrl('portal.hunau.edu.cn', '') ?? '',
  ].where((u) => u.isNotEmpty).toList();
  for (final form in hexTargets) {
    final short = form.replaceFirst('https://webvpn.hunau.edu.cn', '');
    try {
      final r5 = await dio.get<dynamic>(
        form,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 500,
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final body5 = r5.data?.toString() ?? '';
      final raw5 = r5.realUri.toString();
      final u5 =
          raw5.startsWith('/') ? 'https://webvpn.hunau.edu.cn$raw5' : raw5;
      final isVpnLogin5 = body5.contains('统一登录门户') ||
          body5.contains('__vpn_hostname_data');
      final toLogin = u5.endsWith('/login') || u5.contains('/login?');
      out.add((
        'WebVPN 代理 $short（${r5.statusCode}，${body5.length} 字符）',
        [
          '最终地址 $u5',
          if (r5.statusCode == 302 || toLogin)
            '⚠ 网关把请求退回登录页：webvpn 自身还没登录（id 是按算法生成的，$webvpnAlgoNote）'
          else if (isVpnLogin5)
            '⚠ 拿到的是 webvpn 自己的登录门户'
          else
            '✅ 这个站点 id 被网关接受，请求已转发到内网站点',
        ].join('\n'),
      ));
    } on DioException catch (e) {
      out.add(('WebVPN→SAM $short 异常', '${e.type} ${e.message ?? ''}'.trim()));
    }
  }

  // 第六步：自己跟着跳。SAM 的入口页会 302 到绝对地址
  // `http://10.0.0.11:8080/selfservice/module/sso/web/login_sso.jsf?code=OC-…`，
  // 而深信服网关只改写正文里的 URL、不改写 Location 头，浏览器跟着跳裸 IP
  // 就报「访问出错 / CONNECTION_FAILED」（用户 2026-12-12 实拍三张）。
  // 所以这里不交给浏览器：手动取 Location，把绝对内网地址换回 /https/<sam id>，
  // 最多跳 5 跳；能落到 200 就说明换完地址后链路是通的。
  final samBase =
      'https://webvpn.hunau.edu.cn${webvpnPathFor('sam.hunau.edu.cn')}';
  var cur6 = samBase;
  final hops = <String>[];
  var lastCode6 = 0;
  var lastBody6 = '';
  var needLogin6 = false;
  for (var i = 0; i < 5; i++) {
    try {
      final r = await dio.get<dynamic>(
        cur6,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 400,
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      lastCode6 = r.statusCode ?? 0;
      if (lastCode6 >= 300 && lastCode6 < 400) {
        final loc = r.headers.value('location') ?? '';
        hops.add('$lastCode6 → $loc');
        if (loc.isEmpty) break;
        final abs = RegExp(r'^https?://([^/]+)(/.*)?$').firstMatch(loc);
        if (abs != null) {
          final host = (abs.group(1) ?? '').toLowerCase();
          final path = abs.group(2) ?? '/';
          // Location 指回网关自己（/login、/portal）说明是「你没登录」的
          // 重定向，不是内网站点的跳转。这种地址再拼 /https/<id> 只会拼出
          // /https/<id>//login 这种废路径，直接判定为需要登录。
          if (host.endsWith('webvpn.hunau.edu.cn') &&
              (path.contains('login') || path.startsWith('/portal'))) {
            needLogin6 = true;
            cur6 = 'https://webvpn.hunau.edu.cn$path';
            break;
          }
          if (host.endsWith('webvpn.hunau.edu.cn')) {
            cur6 = 'https://webvpn.hunau.edu.cn$path';
          } else {
            cur6 = '$samBase$path';
          }
        } else if (loc.startsWith('/')) {
          if (loc.contains('login')) {
            needLogin6 = true;
            cur6 = 'https://webvpn.hunau.edu.cn$loc';
            break;
          }
          cur6 = '$samBase$loc';
        } else {
          break;
        }
        continue;
      }
      lastBody6 = r.data?.toString() ?? '';
      break;
    } on DioException catch (e) {
      hops.add('异常 ${e.type} ${e.message ?? ''}'.trim());
      break;
    }
  }
  final samOk = lastCode6 == 200 && lastBody6.isNotEmpty;
  out.add((
    'WebVPN→SAM 改写跟随（$lastCode6，${lastBody6.length} 字符）',
    [
      if (hops.isNotEmpty) ...hops,
      '落点 $cur6',
      if (needLogin6)
        '⚠ 网关要我们先登录：站点 id 已被接受（没 404、没退回门户），'
            '缺的只是 webvpn 自己的会话。到「校园网充值」点「走校园 VPN」登一次即可'
      else if (samOk)
        '✅ 换掉绝对地址后取到了 SAM 页面（浏览器做不到，App 能做到）'
      else
        '⚠ 仍未拿到 SAM 页面',
      if (lastBody6.isNotEmpty)
        '正文 ${lastBody6.substring(0, lastBody6.length > 300 ? 300 : lastBody6.length)}',
    ].join('\n'),
  ));
  return out;
}

/// 门户（portal.hunau.edu.cn）换票 + 应用清单全量抓取。
///
/// 用户实测：手机上不连校园网也能打开门户、点进各业务系统。那说明
/// 门户本身就是公网入口，业务系统靠门户的 CAS 单点放行。真正要确认的是
/// 「App 手里的 TGC 能不能换成门户会话」以及「全量应用清单里的 pcUrl 长什么样」——
/// 后者决定那些系统是能直达的原生入口，还是又一个超星壳。
Future<List<(String, String)>> probePortal(CampusApi api) async {
  final out = <(String, String)>[];
  final trace = <String>[];
  final dio = api.sessionDio.dio;

  var cur = Uri.parse(
    'https://sso.hunau.edu.cn/cas/login'
    '?service=https%3A%2F%2Fportal.hunau.edu.cn%2Ffusion%2Fcas%2Flogin',
  );
  for (var i = 0; i < 10; i++) {
    late final Response<dynamic> r;
    try {
      r = await dio.getUri<dynamic>(
        cur,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (s) => s != null && s < 600,
        ),
      );
    } catch (e) {
      trace.add('$i 异常 ${cur.host}${cur.path} ${e.runtimeType}');
      break;
    }
    final cookies = r.headers['set-cookie'];
    final loc = r.headers.value('location') ?? '';
    trace.add([
      '$i ${r.statusCode} ${cur.host}${cur.path}',
      if (cookies != null && cookies.isNotEmpty) '+cookie${cookies.length}',
      if (loc.isNotEmpty) '→ $loc',
    ].join(' '));
    if (loc.isEmpty) break;
    final next = cur.resolve(loc);
    if (next == cur) break;
    if (!next.host.endsWith('hunau.edu.cn')) {
      trace.add('$i 跳出校外 ${next.host}');
      break;
    }
    cur = next;
  }
  out.add(('门户 CAS 链路', trace.join('\n')));

  var dir = const <String>[];
  if (kDebugMode) {
    try {
      final d = await getApplicationDocumentsDirectory();
      dir = [d.path];
    } catch (_) {}
  }
  final base = dir.isEmpty ? '' : dir.first;

  for (final path in <String>[
    '/fusion/app/list',
    '/fusion/app/allList',
    '/fusion/app/queryAppList',
    '/fusion/workspace',
  ]) {
    try {
      final r = await dio.get<dynamic>(
        'https://portal.hunau.edu.cn$path',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 600,
          headers: const {
            'Accept': 'application/json, text/plain, */*',
            'X-Requested-With': 'XMLHttpRequest',
            'Referer': 'https://portal.hunau.edu.cn/fusion/page/toWorkDesk',
          },
        ),
      );
      final body = r.data?.toString() ?? '';
      out.add((
        '$path（${r.statusCode}，${body.length} 字符）',
        body.isEmpty
            ? '空响应'
            : body.substring(0, body.length > 260 ? 260 : body.length),
      ));
      if (kDebugMode && base.isNotEmpty && body.length > 200) {
        final name = path.replaceAll('/', '_');
        try {
          await File('$base/portal$name.json')
              .writeAsString(redactSensitiveText(body));
          out.add(('落盘', '$base/portal$name.json'));
        } catch (_) {}
      }
    } catch (e) {
      out.add(('$path 异常', e.toString().split('\n').first));
    }
  }
  return out;
}
