import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:nongda/app.dart';
import 'package:nongda/core/chaoxing_auth.dart';
import 'package:nongda/core/site_registry.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/theme/app_theme.dart';

/// 站内网页容器。
///
/// 外壳（顶栏、返回、刷新、进度、错误态）全部由 Flutter 画，站点内容区
/// 通过注入 CSS 做减法：改底色、去阴影、改字号。
///
/// 登录态怎么带进去：不搬各家的业务 cookie，只搬学校 CAS 的 TGC——
/// 在 CAS 自己的页面上写一次，之后超星系（fysso 换票）、缴费、办事大厅
/// 都由服务端自己 302 完成，不用手工拼 token。
/// 写 cookie 走 `document.cookie` 而不是 CookieManager：后者会把值做
/// URL 编码，base64 的 `+ / =` 全被转义，服务端直接判无效。
class _Ck {
  const _Ck(this.name, this.value, this.domain);
  final String name;
  final String value;
  final String domain;
}

class WebAppPage extends StatefulWidget {
  const WebAppPage({
    super.key,
    required this.title,
    required this.url,
    this.chaoxing = false,
    this.casCookie = true,
    this.css = '',
    this.zoom,
    this.stayOnHosts = const <String>[],
    this.desktop = false,
    this.autoTapText,
    this.userAgent,
    this.seedFinServCookies = false,
  });

  /// 从站点配置表按 id 构建：[SiteRegistry.byId] 取配置，
  /// 运行时才确定的入口地址通过 [url] 传入。
  factory WebAppPage.site(String id, {Key? key, String? url}) {
    return WebAppPage.fromConfig(SiteRegistry.byId(id), key: key, url: url);
  }

  /// 从已有 [SiteConfig] 构建；[url] 优先于配置里的静态入口地址。
  factory WebAppPage.fromConfig(
    SiteConfig config, {
    Key? key,
    String? url,
  }) {
    return WebAppPage(
      key: key,
      title: config.title,
      url: config.resolveUrl(url),
      chaoxing: config.chaoxing,
      casCookie: config.casCookie,
      css: config.css,
      zoom: config.zoom,
      stayOnHosts: config.stayOnHosts,
      desktop: config.desktop,
      autoTapText: config.autoTapText,
      userAgent: config.userAgent,
      seedFinServCookies: config.seedFinServCookies,
    );
  }

  final String title;
  final String url;

  /// 站点在超星域下（学工、体育馆预约）。CAS 登录态到位后
  /// fysso 会自己把超星登录态换回来，不需要额外处理。
  final bool chaoxing;

  /// 先把学校 CAS 的 cookie 写进 sso.hunau.edu.cn，免二次登录。
  final bool casCookie;

  /// 追加在基础样式后面的 CSS，用来隐藏站点自己的头部/底部。
  final String css;

  /// 站点是纯 PC 布局时传缩放比（如 0.38）：整页等比缩小塞进手机屏。
  /// PC 站的侧栏宽度、表格列宽都写死，压成单栏会把表格挤烂，
  /// 等比缩放至少能看能点。`zoom` 会触发重排，布局宽度按 1/zoom 算，
  /// 412dp 屏 × 0.38 ≈ 1084px 设计稿。
  final double? zoom;

  /// 允许留在容器内的域名后缀；空表示不限制。
  final List<String> stayOnHosts;

  /// 用桌面 UA。个别站点（jxpj 麦可思）看到移动 UA 会把带 token 的
  /// 入口重定向到 /wx/.../user/login，token 丢掉后报「登录失败，请重试」。
  final bool desktop;

  /// 到站后自动点一次文字完全匹配的入口（如缴费大厅的「学生网费」）。
  final String? autoTapText;

  /// 站点显式要求的 UA（如校园卡 H5 要超星 App 的 UA）。为空用默认移动 UA。
  final String? userAgent;

  /// 把 cookie jar 里 fin-serv 域的 cookie（含 HttpOnly 的 JSESSIONID）
  /// 经系统 CookieManager 注入 WebView。document.cookie 写不了 HttpOnly。
  final bool seedFinServCookies;

  @override
  State<WebAppPage> createState() => _WebAppPageState();
}

class _WebAppPageState extends State<WebAppPage> {
  late final WebViewController _c;
  var _progress = 0;

  /// 0 = 正在 CAS 探针页准备写 cookie，1 = 写完等刷新，2 = 已在目标页
  var _stage = 2;
  List<_Ck> _casCookies = const <_Ck>[];
  bool _retried = false;
  int _casJump = 0;
  String? _error;

  /// 登录/换票过程中的中转页（CAS、探针、openPcApp）不让用户看见，
  /// 统一用原生加载页盖住，直到落到真正的业务页面。
  bool _showContent = false;
  Timer? _revealTimer;
  Timer? _autoTapTimer;
  int _autoTapTries = 0;
  bool _autoTapped = false;

  // 教学评价（jxpj）：PC /user/init 用 URL 里的 token 换用户上下文后才写
  // localStorage['current-user']；旧值可能留在上次会话里。必须等它写新值
  // 再切移动版，否则会把上次的旧 token 带进 wx 的 sessionStorage。
  bool _jxpjWaiting = false;
  bool _jxpjSwitched = false;
  bool _jxpjRecovering = false;
  int _jxpjRecoveries = 0;
  int _jxpjWxRestores = 0;

  static const _ua =
      'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static const _casProbe = 'https://sso.hunau.edu.cn/cas/login';

  static const _baseCss = '''
html, body { background: #FBFAF8 !important; -webkit-tap-highlight-color: transparent; }
::-webkit-scrollbar { width: 0; height: 0; }
/* 站点自带的顶栏/底栏一律去掉——外壳已经由 App 画了一层，留着就是两条顶栏。 */
header, #header, .app-header, .head-bar, .navbar, .nav-bar,
.tabbar, .weui-tabbar, .van-tabbar, .mint-header, .mui-bar { display: none !important; }
/* 铺满，禁止横向滚动。 */
html, body { width: 100% !important; max-width: 100% !important; margin: 0 !important;
  padding: 0 !important; overflow-x: hidden !important; }
body { padding-top: 0 !important; margin-top: 0 !important; }
img, video, table, iframe { max-width: 100% !important; }
''';

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Pal.paper)
      ..setUserAgent(widget.desktop
          ? _desktopUa
          : (widget.userAgent ?? _ua))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            _log('开始 $url');
            _noteUrl(url);
          },
          onProgress: (p) {
            if (p == 10 || p == 50 || p == 90) _log('进度 $p');
            if (mounted) setState(() => _progress = p);
          },
          onPageFinished: (_) => _onFinished(),
          onWebResourceError: (e) {
            _log('错误 ${e.errorCode} ${e.description} ${e.url ?? ''}');
            if (!mounted) return;
            if (e.isForMainFrame ?? true) {
              setState(() => _error = e.description);
            }
          },
          onNavigationRequest: (req) {
            if (widget.stayOnHosts.isEmpty) return NavigationDecision.navigate;
            final host = Uri.tryParse(req.url)?.host ?? '';
            if (widget.stayOnHosts.any(host.endsWith)) {
              return NavigationDecision.navigate;
            }
            if (mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(content: Text('这个链接要跳到站外：$host')),
                );
            }
            return NavigationDecision.prevent;
          },
        ),
      );
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  Future<void> _boot() async {
    if (!mounted) return;
    if (widget.casCookie) {
      // 乐观登录进来时 cookie jar 可能还没从本地恢复，先确保登录态到位。
      try {
        await CampusScope.of(context).ensureAuthenticated();
      } catch (_) {}
      if (!mounted) return;
      _casCookies = await _readCasCookies();
      if (widget.seedFinServCookies) await _seedFinServCookies();
    }
    if (_casCookies.isEmpty) {
      _stage = 2;
      await _c.loadRequest(Uri.parse(widget.url));
      return;
    }
    _stage = 0;
    await _c.loadRequest(Uri.parse(_casProbe));
    // 探针页只负责让 CAS 域先有 cookie 上下文；卡住也不能把整个流程拖死。
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (mounted && _stage == 0) _onFinished();
    });
  }

  Future<List<_Ck>> _readCasCookies() async {
    final ctrl = CampusScope.of(context);
    final out = <_Ck>[];
    final names = <String>[];
    for (final c in ctrl.api.sessionDio.cookieJar.allCookies) {
      final d = c.domain.toLowerCase();
      // 学校 CAS 和超星两套登录态都搬：超星域有 cookie 就不用再走 fysso 换票。
      if (!(d.endsWith('hunau.edu.cn') || d.endsWith('chaoxing.com'))) continue;
      out.add(_Ck(c.name, c.value, d));
      names.add('${c.name}@$d');
    }
    await _log('登录 cookie ${out.length} 条：${names.join(', ')}');
    return out;
  }

  /// fin-serv 的 JSESSIONID 是 HttpOnly，document.cookie 写不进去；
  /// 必须经系统 CookieManager 原样写入（该域 cookie 只有十六进制串，无编码问题）。
  Future<void> _seedFinServCookies() async {
    final manager = WebViewCookieManager();
    var n = 0;
    for (final c in _casCookies) {
      final d = c.domain.toLowerCase();
      if (!d.endsWith('fin-serv.hunau.edu.cn')) continue;
      try {
        await manager.setCookie(
          WebViewCookie(
            name: c.name,
            value: c.value,
            domain: 'fin-serv.hunau.edu.cn',
            path: '/',
          ),
        );
        n++;
      } catch (e) {
        await _log('注入 fin-serv cookie 失败 ${c.name}: $e');
      }
    }
    await _log('CookieManager 注入 fin-serv cookie $n 条');
  }

  /// 中转页判定：学校 CAS / 探针 / 超星换票入口都属于「不该给用户看」的页。
  bool _isGate(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return true;
    final h = u.host.toLowerCase();
    if (h == 'sso.hunau.edu.cn' ||
        h == 'auth.chaoxing.com' ||
        h == 'v1.chaoxing.com' ||
        h == 'passport2-api.chaoxing.com') {
      return true;
    }
    if (u.path.contains('/cas/login')) return true;
    return false;
  }

  /// 页面开始加载时更新遮罩：中转页立刻盖住；业务页稳定 700ms 后才露出，
  /// 避免「业务页 → 立刻又跳 CAS」时闪一下。
  void _noteUrl(String url) {
    if (!mounted) return;
    _revealTimer?.cancel();
    _revealTimer = null;
    if (_isGate(url)) {
      if (_showContent) setState(() => _showContent = false);
      return;
    }
    _revealTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      if (!_showContent) setState(() => _showContent = true);
      _maybeAutoTap();
    });
  }

  /// 到站后自动点指定文字的入口（如缴费大厅 → 学生网费）。
  void _maybeAutoTap() {
    final target = widget.autoTapText;
    if (target == null || _autoTapped || _autoTapTimer != null) return;
    _autoTapTries = 0;
    _autoTapTimer = Timer.periodic(const Duration(milliseconds: 800), (t) async {
      if (!mounted || _autoTapped) {
        t.cancel();
        _autoTapTimer = null;
        return;
      }
      _autoTapTries++;
      var url = '';
      try {
        url = await _c.currentUrl() ?? '';
      } catch (_) {}
      if (url.contains('netPackageCostPay')) {
        _autoTapped = true;
        t.cancel();
        _autoTapTimer = null;
        return;
      }
      final js = '''
(function(){
  var target=${jsonEncode(target)};
  var els=document.querySelectorAll('a,li,div,span,p,button');
  for (var i=0;i<els.length;i++){
    var e=els[i];
    if (e.children.length===0 && (e.textContent||'').trim()===target){
      var p=e;
      for (var k=0;k<3 && p.parentElement;k++){
        if (p.tagName==='A'||p.tagName==='LI'||p.getAttribute('role')==='button'||p.onclick){break;}
        p=p.parentElement;
      }
      try{p.click();}catch(err){}
      try{e.click();}catch(err){}
      return 'ok';
    }
  }
  return 'nf';
})()
''';
      try {
        await _c.runJavaScript(js);
      } catch (_) {}
      if (_autoTapTries >= 8) {
        _autoTapped = true;
        t.cancel();
        _autoTapTimer = null;
      }
    });
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _autoTapTimer?.cancel();
    super.dispose();
  }

  Future<void> _onFinished() async {
    if (mounted) setState(() => _progress = 100);

    if (_stage == 0) {
      _stage = 1;
      await _writeCasCookies();
      // 不 reload：CAS 登录页一刷新就会重新 Set-Cookie，把刚写进去的 TGC 顶掉。
      await _c.loadRequest(Uri.parse(widget.url));
      return;
    }
    if (_stage == 1) {
      _stage = 2;
      // 目标页在别的域（超星），补写该域自己的 cookie 再刷一次。
      final n = await _writeCasCookies();
      if (n > 0) {
        await _c.reload();
        return;
      }
    }
    if (_stage == 2) {
      _stage = 3;
      // 目标页可能落在超星域，这里再按当前域补一次自己的 cookie。
      final n = await _writeCasCookies();
      if (n > 0) {
        // 不能 reload：CAS 的登录页 reload 后 query 里的 service 会丢，
        // 变成「Log In Successful」死页。重新从入口 URL 走一遍整条 302 链。
        await _c.loadRequest(Uri.parse(widget.url));
        return;
      }
    }
    var here = '';
    try {
      here = await _c.currentUrl() ?? '';
    } catch (_) {}
    await _log('当前页 $here');
    // CAS 会先渲染一个「登录成功」中间页，再靠页面自己的脚本跳到 service。
    // webvpn 那套部署这段脚本不生效，会一直停在中间页 —— 这里读 service 主动跳一次。
    if (widget.casCookie && here.contains('/cas/login')) {
      var okPage = false;
      var hasLoginForm = false;
      try {
        final r = await _c.runJavaScriptReturningResult(
          'document.body?document.body.innerText.slice(0,120):""',
        );
        // Apereo CAS 的默认 locale 是英文，成功页写的是 “Log In Successful”，
        // 只认中文「登录成功」会把英文部署漏掉。
        okPage = r.toString().contains('登录成功') ||
            r.toString().contains('Log In Successful');
        // 新版统一身份认证页（2026-12 起）改用 iframe 二维码登录，没有
        // input[type=password]；用它的表单/容器 id 一起判。
        final f = await _c.runJavaScriptReturningResult(
          "document.querySelector('input[type=password], #cims_form, #ssonewloginOutine1') ? 'yes' : 'no'",
        );
        hasLoginForm = f.toString().contains('yes');
      } catch (_) {}
      final svc = Uri.tryParse(here)?.queryParameters['service'];
      await _log('CAS 页 ok=$okPage form=$hasLoginForm svc=${svc == null ? 'null' : 'yes'}');
      if (okPage && svc != null && svc.isNotEmpty && _casJump < 3) {
        _casJump++;
        await _log('CAS 成功页未自动跳转，主动跳 $svc');
        await _c.loadRequest(Uri.parse(svc));
        return;
      }
      // 只有页面上真的出现了密码输入框才判 TGC 失效。带 service 的 /cas/login
      // 往往只是 302 链中间的一跳（这时 CAS 正拿着 TGC 换票），误判会把
      // 已经成功的登录硬拽回探针页。
      if (hasLoginForm && !_retried) {
        _retried = true;
        await _log('TGC 失效，强制重登后重试');
        final scope = mounted ? CampusScope.of(context) : null;
        try {
          await scope?.ensureAuthenticated(force: true);
        } catch (e) {
          await _log('重登失败 $e');
        }
        _casCookies = await _readCasCookies();
        // 重登拿到的新 TGC 还没进 WebView，回探针页重新写一遍再进目标页。
        _stage = 0;
        await _c.loadRequest(Uri.parse(_casProbe));
        return;
      }
    }
    if (await _handleJxpj(here)) return;
    await _injectStyle();
  }

  /// 取一段 JS 字符串结果。Android WebView 会把返回的字符串再 JSON 编码一次，
  /// 这里解一层，避免拿 `"{\"Token\":...}"` 这种带转义的文本去做判断。
  Future<String> _jsString(String js) async {
    final raw = (await _c.runJavaScriptReturningResult(js)).toString();
    try {
      final d = jsonDecode(raw);
      if (d is String) return d;
    } catch (_) {}
    return raw;
  }

  /// 读 localStorage / sessionStorage 里 current-user 的摘要（不取明文）。
  Future<Map<String, dynamic>> _jxpjReadState() async {
    final js = '''JSON.stringify((function(){
  function info(st){
    try{
      var raw=st.getItem('current-user')||'';
      var o=null; try{o=raw?JSON.parse(raw):null;}catch(e){}
      var tk=(o&&(o.Token||o.token))?String(o.Token||o.token):'';
      var h=0; for(var i=0;i<tk.length;i++){h=(h*31+tk.charCodeAt(i))>>>0;}
      return {len:raw.length, token:!!tk,
        tok:tk?(tk.length+'-'+h):'',
        role:o?(parseInt(o.RoleID,10)||0):0,
        login:o&&o.LoginTime?String(o.LoginTime):''};
    }catch(e){return {len:0,token:false,tok:'',role:0,login:'',err:String(e)};}
  }
  return {href:String(location.href), local:info(localStorage), session:info(sessionStorage)};
})())''';
    try {
      final m = jsonDecode(await _jsString(js));
      if (m is Map) {
        return <String, dynamic>{
          'href': (m['href'] ?? '').toString(),
          'local': m['local'] is Map
              ? Map<String, dynamic>.from(m['local'] as Map)
              : <String, dynamic>{},
          'session': m['session'] is Map
              ? Map<String, dynamic>.from(m['session'] as Map)
              : <String, dynamic>{},
        };
      }
    } catch (_) {}
    return <String, dynamic>{
      'href': '',
      'local': <String, dynamic>{},
      'session': <String, dynamic>{},
    };
  }

  /// 把当前有效的 current-user 写进移动版 SPA 的 sessionStorage，再进 wx 首页。
  Future<bool> _jxpjSwitchToWx() async {
    try {
      final js = '''JSON.stringify((function(){
  var raw=localStorage.getItem('current-user')||sessionStorage.getItem('current-user')||'';
  if(!raw) return {ok:false,why:'empty'};
  var o=null; try{o=JSON.parse(raw);}catch(e){}
  if(!o||!(o.Token||o.token)) return {ok:false,why:'no-token'};
  sessionStorage.setItem('current-user', raw);
  return {ok:true, role:parseInt(o.RoleID,10)||8, len:raw.length,
    login:o.LoginTime?String(o.LoginTime):''};
})())''';
      final m = jsonDecode(await _jsString(js)) as Map<String, dynamic>;
      if (m['ok'] != true) {
        await _log('教学评价: current-user 不可用 ${m['why']}');
        return false;
      }
      final role = (m['role'] as num?)?.toInt() ?? 8;
      final home = role <= 7 ? 'teacher-main' : 'main';
      _jxpjSwitched = true;
      await _log('教学评价转移动版 $home（role=$role len=${m['len']} '
          'loginTime=${m['login']}）');
      await _c.loadRequest(
        Uri.parse(
          'https://jxpj.hunau.edu.cn/wx/ver4.8.0/index.html#/home/homepage/$home',
        ),
      );
      return true;
    } catch (e) {
      await _log('教学评价转移动版失败 $e');
      return false;
    }
  }

  /// PC /user/init 只负责「拿 URL 里的新 token 换用户上下文」，写完
  /// localStorage['current-user'] 才跳 /home。onPageFinished 往往在它完成
  /// 之前就到了，所以这里轮询等登录态真的换成新的（LoginTime/Token 变化），
  /// 再切移动版；init 落到登录页或超时就刷新会话重走入口。
  Future<bool> _jxpjWaitPcInit() async {
    if (_jxpjWaiting) return true;
    _jxpjWaiting = true;
    try {
      final first = await _jxpjReadState();
      final l0 = first['local'] as Map<String, dynamic>? ?? const <String, dynamic>{};
      final sig0 = '${l0['login']}|${l0['len']}|${l0['tok']}|${l0['token']}';
      await _log('教学评价 PC /user/init 等待新登录态（旧 $sig0）');
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (!mounted) return true;
        Map<String, dynamic> st;
        try {
          st = await _jxpjReadState();
        } catch (_) {
          continue;
        }
        final href = (st['href'] ?? '').toString();
        final local = st['local'] as Map<String, dynamic>? ?? const <String, dynamic>{};
        final sig = '${local['login']}|${local['len']}|${local['tok']}|${local['token']}';
        if (i == 0 || i == 9 || i == 19) {
          await _log('教学评价 PC init 等待 #$i href=$href local=$sig');
        }
        if (href.contains('/user/login')) {
          await _log('教学评价 PC init 落到登录页');
          return await _jxpjRecover('PC init 落到登录页');
        }
        if (local['token'] == true && sig != sig0) {
          await _log('教学评价 PC init 完成，新登录态 $sig');
          if (_jxpjSwitched) return true;
          return await _jxpjSwitchToWx();
        }
        if (!href.contains('/user/init') &&
            local['token'] == true &&
            sig != sig0) {
          await _log('教学评价 PC init 结束，使用当前登录态 $sig');
          if (_jxpjSwitched) return true;
          return await _jxpjSwitchToWx();
        }
      }
      await _log('教学评价 PC init 超时');
      return await _jxpjRecover('PC init 超时');
    } catch (e) {
      await _log('教学评价 PC init 等待异常 $e');
      return false;
    } finally {
      _jxpjWaiting = false;
    }
  }

  /// 学校 CAS / 超星会话可能已失效：重新登录学校 CAS，再走 fysso 换超星票，
  /// 重新搬 cookie 回探针页并重走 openPcApp 整条链路拿新的 /user/init token。
  Future<bool> _jxpjRecover(String why) async {
    if (_jxpjRecovering) return true;
    if (_jxpjRecoveries >= 3) {
      await _log('教学评价自动恢复已达上限（$why）');
      return false;
    }
    _jxpjRecovering = true;
    _jxpjRecoveries++;
    try {
      await _log('教学评价恢复会话 #$_jxpjRecoveries：$why');
      final scope = mounted ? CampusScope.of(context) : null;
      if (scope != null) {
        try {
          await scope.ensureAuthenticated(force: true);
        } catch (e) {
          await _log('重登学校 CAS 失败 $e');
        }
        try {
          final ck = await ChaoxingAuth().casssoLogin(scope.api.sessionDio.dio);
          await _log('超星换票成功 ${ck.length} 条');
        } catch (e) {
          await _log('超星换票失败 $e');
        }
        _casCookies = await _readCasCookies();
      }
      _jxpjSwitched = false;
      _stage = 0;
      await _c.loadRequest(Uri.parse(_casProbe));
      return true;
    } finally {
      _jxpjRecovering = false;
    }
  }

  /// 教学评价（麦可思）只有带 token 的 PC 入口认桌面 UA；它的移动版
  /// /wx/ver4.8.0 是同域 SPA，只认 sessionStorage['current-user']。
  /// PC 版 /user/init 用新 token 换完用户上下文写进 localStorage 后，
  /// 这里等新值落地再搬过去；wx 自己回登录页或 sessionStorage 丢失时
  /// 先尝试恢复，仍不行就刷新 CAS/超星会话重走入口。
  Future<bool> _handleJxpj(String here) async {
    if (!here.contains('jxpj.hunau.edu.cn')) return false;
    if (here.contains('/wx/')) {
      final st = await _jxpjReadState();
      final sess = st['session'] as Map<String, dynamic>? ?? const <String, dynamic>{};
      final loc = st['local'] as Map<String, dynamic>? ?? const <String, dynamic>{};
      final lost = sess['token'] != true;
      final localOk = loc['token'] == true;
      if (here.contains('/user/login')) {
        if (lost && localOk && _jxpjWxRestores < 2) {
          _jxpjWxRestores++;
          await _log('教学评价 wx 登录页：sessionStorage 丢登录态，从 localStorage 恢复');
          return await _jxpjSwitchToWx();
        }
        await _log('教学评价 wx 登录页：登录态无效，刷新会话重走入口');
        return await _jxpjRecover('wx 落到登录页');
      }
      if (lost && localOk && _jxpjWxRestores < 2) {
        _jxpjWxRestores++;
        await _log('教学评价 wx 页面 sessionStorage 丢登录态，从 localStorage 恢复');
        return await _jxpjSwitchToWx();
      }
      return false;
    }
    if (here.contains('/index.html')) {
      if (here.contains('/user/init')) {
        return await _jxpjWaitPcInit();
      }
      if (here.contains('/user/login')) {
        return await _jxpjRecover('PC 落到登录页');
      }
      if (_jxpjWaiting || _jxpjSwitched) return true;
      // PC 业务页说明 init 已完成。
      return await _jxpjSwitchToWx();
    }
    return false;
  }

  /// SAM 自助服务是 750px 设计稿的移动页，浏览器拿到的视口比它窄会横向溢出，
  /// 内容挤在中间、左边被切。给它一个默认缩放把视口撑开。
  double? _autoZoom() {
    final host = Uri.tryParse(widget.url)?.host ?? '';
    if (host.contains('sam.hunau.edu.cn') || host.contains('10.100.0.11')) {
      return 0.55;
    }

    return null;
  }

  Future<void> _injectStyle() async {
    final zoomValue = widget.zoom ?? _autoZoom();
    final zoomCss =
        zoomValue == null ? '' : '\nhtml { zoom: $zoomValue !important; }';
    final css = '$_baseCss$zoomCss\n${widget.css}';
    final js = '''
(function(){
  var id='__nd_style';
  var s=document.getElementById(id);
  if(!s){s=document.createElement('style');s.id=id;(document.head||document.documentElement).appendChild(s);}
  s.textContent=${jsonEncode(css)};
  // 站点图裂了（mixed-content / 资源 404）就把破图藏掉，别留一堆占位图标。
  var imgs=document.querySelectorAll('img');
  for(var i=0;i<imgs.length;i++){
    (function(im){
      if(im.complete && im.naturalWidth===0){ im.style.visibility='hidden'; }
      im.addEventListener('error', function(){ im.style.visibility='hidden'; });
    })(imgs[i]);
  }
})();
''';
    try {
      await _c.runJavaScript(js);
    } catch (_) {
      // 注入失败不影响使用。
    }
  }

  /// 按当前页面的域写对应 cookie，值原样写，不做 URL 编码。
  /// 返回本次实际写入的条数。
  Future<int> _writeCasCookies() async {
    String host = '';
    try {
      host = Uri.parse(await _c.currentUrl() ?? widget.url).host.toLowerCase();
    } catch (_) {
      host = Uri.parse(widget.url).host.toLowerCase();
    }
    final sb = StringBuffer();
    var n = 0;
    for (final c in _casCookies) {
      final d = _normDomain(c.domain);
      if (!host.endsWith(d)) continue;
      sb
        ..writeln('try {')
        ..writeln(
          '  document.cookie = ${jsonEncode('${c.name}=${c.value}; path=/; domain=.$d')};',
        )
        ..writeln('} catch (e) {}');
      n++;
    }
    if (n == 0) return 0;
    try {
      await _c.runJavaScript(sb.toString());
      await _log('已写入 cookie $n 条（$host）');
      return n;
    } catch (e) {
      await _log('写入 cookie 失败: $e');
      return 0;
    }
  }

  /// 写 cookie 时统一落到二级域：Chrome 不接受 domain 与 host 完全同名的写法。
  String _normDomain(String raw) {
    final d = raw.startsWith('.') ? raw.substring(1) : raw;
    if (d.endsWith('hunau.edu.cn')) return 'hunau.edu.cn';
    if (d.endsWith('chaoxing.com')) return 'chaoxing.com';
    return d;
  }
  Future<void> _log(String line) async {
    // 发布版不落盘：日志里带完整 URL（含 token/wfw_token），只给调试构建用。
    // ignore: dead_code
    if (!kDebugMode) return;
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      await File('${dir.path}/webapp_debug.txt').writeAsString(
        '${DateTime.now().toIso8601String()} [${widget.title}] $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // 调试日志失败不影响使用。
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: () {
              setState(() => _error = null);
              _c.reload();
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress / 100,
                  minHeight: 2,
                  backgroundColor: Pal.ruleSoft,
                  color: theme.colorScheme.primary,
                ),
              )
            : null,
      ),
      body: _error == null
          ? Stack(
              children: [
                WebViewWidget(controller: _c),
                if (!_showContent)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Pal.paper,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 26,
                              height: 26,
                              child: CircularProgressIndicator(strokeWidth: 2.4),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '正在进入${widget.title}…',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '正在同步学校登录状态',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            )
          : AsyncErrorView(
              message: _error!,
              onRetry: () {
                setState(() => _error = null);
                _c.reload();
              },
            ),
    );
  }
}
