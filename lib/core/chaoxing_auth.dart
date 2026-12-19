import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;

/// 超星（学习通）机构登录。
///
/// 农大在超星的机构号是 `fid=1896`，登录走「机构登录」这条路：
///   GET  https://passport2.chaoxing.com/mlogin?loginType=3&fid=1896
///   GET  https://passport2.chaoxing.com/num/code?<时间戳>   取四位图形验证码
///   POST https://passport2.chaoxing.com/unitlogin           学号 + 密码 + 验证码
///
/// 密码和学号要先做 AES-CBC-PKCS7，key 与 iv 都是同一个固定串
/// （从 passport2-static 的 util.js 里读出来的）。
class ChaoxingAuth {
  ChaoxingAuth({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              responseType: ResponseType.plain,
              validateStatus: (s) => s != null && s < 500,
            ));

  static const fid = '1896';
  static const fidName = '湖南农业大学';
  static const _transferKey = 'u2oh6Vu^HWe4_AES';
  static const _base = 'https://passport2.chaoxing.com';

  final Dio _dio;

  /// 取验证码图片。返回的字节直接丢给 Image.memory 显示。
  /// 注意必须和后面的 unitlogin 用同一个 Dio（cookie 要连上）。
  Future<Uint8List> fetchCaptcha() async {
    final r = await _dio.get<List<int>>(
      '$_base/num/code?${DateTime.now().millisecondsSinceEpoch}',
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(r.data ?? const <int>[]);
  }

  /// 提交机构登录。成功返回 cookie 列表（name=value 形式），失败抛异常。
  Future<List<String>> login({
    required String uname,
    required String password,
    required String captcha,
  }) async {
    final r = await _dio.post<String>(
      '$_base/unitlogin',
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: <String, dynamic>{
          'Referer': '$_base/mlogin?loginType=3&newversion=true&fid=$fid',
          'X-Requested-With': 'XMLHttpRequest',
        },
      ),
      data: <String, dynamic>{
        'pid': '-1',
        'fid': fid,
        'uname': _encrypt(uname),
        'password': _encrypt(password),
        'numcode': captcha,
        'validate': '',
        'refer': 'http%3A%2F%2Fi.chaoxing.com',
        't': 'true',
        'doubleFactorLogin': '0',
        'forbidotherlogin': '0',
      },
    );

    final raw = r.data ?? '';
    final Map<String, dynamic> body;
    try {
      body = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      throw ChaoxingLoginError('超星返回的不是 JSON：${raw.substring(0, raw.length > 120 ? 120 : raw.length)}');
    }

    final status = body['status'] == true;
    final mes = (body['mes'] ?? '').toString();
    if (!status) {
      // 账号密码错、验证码错、要二次验证，都会走到这里，把原话透出去。
      throw ChaoxingLoginError(mes.isEmpty ? '超星登录失败（未知原因）' : mes);
    }

    // 关键：超星在「验证码错」时也回 status:true，只把原因塞在 mes 里
    // （实测量到的是 {"mes":"验证码错误","type":1,"status":true}）。
    // 真正的成功判据是「响应里带没带 Set-Cookie」，所以先取 cookie，
    // 拿不到就把 mes 抛出去，不能当成功。
    final cookies = _cookiesFrom(r);
    if (cookies.isEmpty) {
      throw ChaoxingLoginError(
        mes.isEmpty ? '超星没有下发登录 cookie（多半是验证码不对）' : mes,
      );
    }
    return cookies;
  }

  /// 走 CAS 单点拿超星 cookie —— 这条路不需要「学习通密码」。
  ///
  /// 链路（2026-12 实测）：
  ///   GET  https://fysso.chaoxing.com/cassso/hunau
  ///        → 302，同时种 INGRESSCOOKIE / jrose / route 三个超星会话 cookie
  ///        → Location 指向 sso.hunau.edu.cn/cas/login?service=...
  ///   带着学校 TGC 跟这一跳 → CAS 签票 302 回 fysso
  ///   fysso 验票 → 下发超星登录态 cookie
  ///
  /// 关键：必须先访问超星入口把会话建起来，再去 CAS 换票；
  /// 直接请求 CAS 的登录 URL 会退化成登录页（那是之前的误判）。
  Future<List<String>> casssoLogin(Dio sessionDio) async {
    var url = 'https://fysso.chaoxing.com/cassso/hunau';
    final out = <String>[];
    for (var hop = 0; hop < 8; hop++) {
      final isCx = Uri.parse(url).host.contains('chaoxing');
      final r = await sessionDio.get<dynamic>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (s) => s != null && s < 500,
          // Referer 跟着 host 走：跳到学校 CAS 那几跳若还挂着超星 Referer，
          // CAS 可能判定来源不符，直接回 200 登录页而不签票。
          headers: <String, dynamic>{
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
            'Referer': isCx
                ? 'https://i.chaoxing.com/'
                : 'https://portal.hunau.edu.cn/',
          },
        ),
      );

      // 每一步都把超星域下发的 cookie 攒起来
      final raw = r.headers['set-cookie'] ?? const <String>[];
      for (final line in raw) {
        final first = line.split(';').first.trim();
        if (first.contains('=') && !out.contains(first)) out.add(first);
      }

      final loc = r.headers.value('location');
      if (loc == null || loc.isEmpty) break;

      final next = Uri.parse(url).resolve(loc).toString();
      if (next == url) break;
      url = next;

      // 票已经换到手（回跳里带 ticket），再跟一跳让超星验收
      if (url.contains('ticket=') && url.contains('chaoxing.com')) {
        // 继续循环，下一跳会把登录态 cookie 下发
      }
    }

    // 去掉入口那三个「非登录态」的 cookie，只留有意义的
    final meaningful = out
        .where((c) => !c.startsWith('INGRESSCOOKIE=') && !c.startsWith('route='))
        .toList();
    if (meaningful.isEmpty) {
      throw ChaoxingLoginError('CAS 换票没换来超星登录态（拿到 ${out.length} 个非登录 cookie）');
    }
    return meaningful;
  }

  /// 密码/学号加密：AES-CBC-PKCS7，key 与 iv 相同，输出 Base64。
  static String _encrypt(String plain) {
    final key = enc.Key.fromUtf8(_transferKey);
    final iv = enc.IV.fromUtf8(_transferKey);
    final e = enc.Encrypter(
      enc.AES(key, mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    return e.encrypt(plain, iv: iv).base64;
  }

  static List<String> _cookiesFrom(Response<dynamic> r) {
    final out = <String>[];
    final raw = r.headers['set-cookie'];
    for (final line in raw ?? const <String>[]) {
      final first = line.split(';').first.trim();
      if (first.contains('=')) out.add(first);
    }
    return out;
  }
}

class ChaoxingLoginError implements Exception {
  ChaoxingLoginError(this.message);
  final String message;
  @override
  String toString() => message;
}
