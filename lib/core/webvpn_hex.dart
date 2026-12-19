/// 深信服 Sangfor WEngine（webvpn.hunau.edu.cn）的 `/https/<hex>/` 站点 id。
///
/// 算法已经反推出来并验证过（2026-12-12）：
///   hex = "wwwvpnisthebest!" 的 ASCII + AES-128-CFB(明文 = 目标域名)
///   其中 key = iv = "wwwvpnisthebest!"（16 字节），CFB 用 128 位段。
///
/// 验证对（取自 webvpn 自己吐出来的 `__vpn_app_hostname_data`）：
///   明文 sso.hunau.edu.cn
///   → 0e03473ff678aae237e91e44aaddcc6d
///   前缀 77777776706e69737468656265737421 就是 "wwwvpnisthebest!" 的 hex。
///   两者拼起来正好等于报文里的 32 字节值，且用它请求 `/https/<hex>/selfservice/`
///   返回 404（404 是 sso 自己的 404，说明网关真的把请求转过去了），
///   而随便一个 hex 只会 302 回 /login。
///
/// 域名长度不限，CFB 输出与明文等长。下面这张表是离线算好的，运行时不用
/// 引入加密库；以后要加站点，照上面的公式算一条补进来即可。
library;

/// "wwwvpnisthebest!" 的 ASCII 十六进制，所有站点 id 的公共前缀。
const String _wenginePrefix = '77777776706e69737468656265737421';

const Map<String, String> _hostHex = {
  // sso.hunau.edu.cn —— 拿来做算法的对照样本，别删，改算法时靠它验。
  'sso.hunau.edu.cn': '${_wenginePrefix}0e03473ff678aae237e91e44aaddcc6d',
  // sam.hunau.edu.cn —— 校园网自助（深澜 SAM），公网只有 AAAA，流量下必须走 VPN。
  'sam.hunau.edu.cn': '${_wenginePrefix}0e11453ff678aae237e91e44aaddcc6d',
  // portal.hunau.edu.cn —— 智慧门户
  'portal.hunau.edu.cn':
      '${_wenginePrefix}0d1f5a65ff61eaeb37a91a55f196cb76ec58c7',
  // ehall.hunau.edu.cn —— 网上办事大厅
  'ehall.hunau.edu.cn':
      '${_wenginePrefix}1818497df223acf62ca60e0eba97da2dbbf6',
  // jwxt.hunau.edu.cn —— 教务（内网）
  'jwxt.hunau.edu.cn':
      '${_wenginePrefix}17075065b065b1ed23b25545bb868160e0',
  // 直接写内网地址也能代理。10.0.0.11:8080 是 SAM 的内网真身（2026-12-12
  // 由 webvpn 报错页反推：网关把 sam.hunau.edu.cn 解成了 http://10.0.0.11:8080）。
  '10.0.0.11': '${_wenginePrefix}4c400621b03deab273',
  '10.0.0.11:8080': '${_wenginePrefix}4c400621b03deab273fd4310e7c3',
};

/// 拿某个站点的 `/https/<hex>/` 段（含前后斜杠），算不出来返回 null。
String? webvpnPathFor(String host) {
  final hex = _hostHex[host.trim().toLowerCase()];
  return hex == null ? null : '/https/$hex/';
}

/// 直接把内网地址包成 webvpn 的代理 URL。
/// 例：`webvpnUrl('sam.hunau.edu.cn', 'selfservice/')`
///   → `https://webvpn.hunau.edu.cn/https/<hex>/selfservice/`
///
/// [scheme] 是网关回源用的协议（默认 https）。SAM 的内网真身是 http://10.0.0.11:8080，
/// 所以验 SAM 时要传 http，路径变成 `/http/<hex>/…`。
String? webvpnUrl(String host, [String path = '', String scheme = 'https']) {
  final hex = _hostHex[host.trim().toLowerCase()];
  if (hex == null) return null;
  final tail = path.startsWith('/') ? path.substring(1) : path;
  return 'https://webvpn.hunau.edu.cn/$scheme/$hex/$tail';
}

/// 这套 id 覆盖的站点，自检里用来遍历。
const List<String> webvpnKnownHosts = [
  'sam.hunau.edu.cn',
  '10.0.0.11:8080',
  'portal.hunau.edu.cn',
  'ehall.hunau.edu.cn',
  'jwxt.hunau.edu.cn',
];

/// 算法说明，给「项目介绍」和自检失败提示复用。
const String webvpnAlgoNote =
    '站点 id = "wwwvpnisthebest!" 的 hex + AES-128-CFB(域名)，'
    'key 与 iv 都是 "wwwvpnisthebest!"';
