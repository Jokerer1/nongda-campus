import 'dart:convert';

import 'package:encrypt/encrypt.dart' as enc;

/// 深信服 WEngine（webvpn.hunau.edu.cn）站点 id 的在线算法与链接转换。
///
/// hex = "wwwvpnisthebest!" 的 ASCII 十六进制 + AES-128-CFB(明文 = 目标主机)
/// key = iv = "wwwvpnisthebest!"，CFB 用 128 位段（CFB128）。
///
/// 离线常量在 `webvpn_hex.dart` 里；这里用 `encrypt` 包的 AES-ECB 生成
/// CFB128 的密钥流，再逐字节异或，不额外引入加密依赖。
const String _wenginePrefix = '77777776706e69737468656265737421';
const String _wengineKey = 'wwwvpnisthebest!';
const String _webvpnHost = 'webvpn.hunau.edu.cn';

/// 对任意主机名（可带 :port）算 WEngine `/https/<hex>/` 的 hex 段。
String wengineHostHex(String host) {
  final plain = utf8.encode(host.trim().toLowerCase());
  if (plain.isEmpty) return _wenginePrefix;
  final key = enc.Key.fromUtf8(_wengineKey);
  final iv = enc.IV.fromUtf8(_wengineKey);
  final ecb = enc.Encrypter(
    enc.AES(key, mode: enc.AESMode.ecb, padding: null),
  );
  final out = <int>[];
  var feedback = List<int>.from(iv.bytes);
  for (var i = 0; i < plain.length; i += 16) {
    final keystream = ecb.encryptBytes(feedback).bytes;
    final end = i + 16 < plain.length ? i + 16 : plain.length;
    final cipher = <int>[];
    for (var j = i; j < end; j++) {
      cipher.add(plain[j] ^ keystream[j - i]);
    }
    out.addAll(cipher);
    feedback = List<int>.filled(16, 0);
    for (var j = 0; j < cipher.length; j++) {
      feedback[j] = cipher[j];
    }
  }
  final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return _wenginePrefix + hex;
}

/// 普通校内链接 → WebVPN 代理链接。无法解析时返回 null。
///
/// 例：`https://sam.hunau.edu.cn/selfservice/`
///   → `https://webvpn.hunau.edu.cn/https/<hex>/selfservice/`
/// 没有写协议的裸域名按 https 处理；已经是 webvpn 链接则原样返回。
String? webvpnConvertUrl(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  var uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    uri = Uri.tryParse('https://${text.replaceFirst(RegExp(r'^/+'), '')}');
  }
  if (uri == null || uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase();
  final scheme = uri.scheme == 'http' ? 'http' : 'https';
  if (host == _webvpnHost) {
    return uri.toString();
  }
  final port = uri.hasPort &&
          !((scheme == 'https' && uri.port == 443) ||
              (scheme == 'http' && uri.port == 80))
      ? ':${uri.port}'
      : '';
  final hostKey = '$host$port';
  final hex = wengineHostHex(hostKey);
  final tail = uri.path.startsWith('/')
      ? uri.path.substring(1)
      : uri.path;
  final query = uri.hasQuery ? '?${uri.query}' : '';
  final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
  return 'https://$_webvpnHost/$scheme/$hex/$tail$query$fragment';
}

/// 是否校内域名（用于界面提示；转发本身不限制 host）。
bool isHunauHost(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return false;
  var uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    uri = Uri.tryParse('https://$text');
  }
  final host = uri?.host.toLowerCase() ?? '';
  return host == 'hunau.edu.cn' || host.endsWith('.hunau.edu.cn');
}
