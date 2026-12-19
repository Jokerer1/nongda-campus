import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'package:nongda/app.dart';
import 'package:nongda/features/webapp/webapp_page.dart';
import 'package:nongda/theme/app_theme.dart';

/// 校园网充值（深澜 SAM 自助）。
///
/// 站点是 JSF 服务端渲染页，没有 JSON 接口，只能把页面读出来再自己排版：
/// 在屏幕外挂一个 WebView 走完 CAS 单点登录，读 `document.body.innerText`
/// 按字段抽出来，本页只负责画原生卡片；真正的充值/明细操作仍回落到
/// [WebAppPage] 打开原站。
///
/// 链路限制：SAM 的真实服务在内网 `10.100.0.11:8080`，公网 DNS 无 A 记录，
/// 只在校园网内可达。抓不到数据时按「需要校园网」处理，不报成崩溃。
class SamPage extends StatefulWidget {
  const SamPage({super.key});

  @override
  State<SamPage> createState() => _SamPageState();
}

/// 从 SAM 首页文本里抽出来的账户信息。
class SamAccount {
  const SamAccount({
    this.account,
    this.name,
    this.status,
    this.balance,
    this.recharge,
    this.consume,
    this.pending,
    this.plan,
    this.policy,
    this.period,
    this.daysLeft,
  });

  final String? account;
  final String? name;
  final String? status;
  final double? balance;
  final double? recharge;
  final double? consume;
  final double? pending;
  final String? plan;
  final String? policy;
  final String? period;
  final int? daysLeft;

  bool get isEmpty =>
      account == null &&
      name == null &&
      balance == null &&
      plan == null &&
      policy == null;

  /// 字段名按 SAM 移动版首页的实测文案：余额 / 充值 / 消费 / 用户状态 /
  /// 当前套餐 / 计费策略 / 周期 / 剩余天数 / 待扣款。
  static SamAccount parse(String text) {
    String? str(String label) {
      final m = RegExp('$label\\s*[:：]?\\s*([^\\n]{1,40})').firstMatch(text);
      final v = m?.group(1)?.trim();
      if (v == null || v.isEmpty) return null;
      return v;
    }

    double? num_(String label) {
      final m = RegExp('$label\\s*[:：]?\\s*(-?[\\d.]+)').firstMatch(text);
      if (m == null) return null;
      return double.tryParse(m.group(1)!);
    }

    final acc = RegExp(r'(?:账户|账号|帐号)\s*[:：]?\s*(\d{6,})').firstMatch(text);
    final name = RegExp(
      r'姓名\s*[:：]?\s*([\u4e00-\u9fa5]{2,4})',
    ).firstMatch(text);
    final days = RegExp(r'剩余\s*[:：]?\s*(\d+)\s*天').firstMatch(text);

    return SamAccount(
      account: acc?.group(1),
      name: name?.group(1),
      status: str('用户状态'),
      balance: num_('余额'),
      recharge: num_('充值'),
      consume: num_('消费'),
      pending: num_('待扣款'),
      plan: str('当前套餐'),
      policy: str('计费策略'),
      period: str('周期'),
      daysLeft: days == null ? null : int.tryParse(days.group(1)!),
    );
  }
}

class _SamPageState extends State<SamPage> {
  late final WebViewController _c;

  /// 0 = CAS 探针写 cookie，1 = 已跳目标页，2 = 抓取数据
  var _stage = 0;

  var _retried = false;
  var _busy = true;
  String? _fail;
  SamAccount? _acc;
  DateTime? _at;
  Timer? _poll;
  int _ticks = 0;

  /// 最近一次落到的地址与最后一次加载错误，失败时显示出来。
  String _here = '';
  String _err = '';
  String _snippet = '';
  String _diag = '';

  /// 首帧后再取，避免在 initState 里依赖 InheritedWidget。
  late final _api = CampusScope.of(context).api;

  static const _ua =
      'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const _probe = 'https://sso.hunau.edu.cn/cas/login';

  /// 桌面版 `/selfservice/` 是 frameset（没有 body，textContent 读出来是空的），
  /// 移动版才是带数据的单页，也是 CAS 换票后该落的地方。
  static const _samUrl =
      'https://sam.hunau.edu.cn/selfservice/module/selfmobileservice/web/'
      'index_self_mobile.jsf';

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_ua)
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (e) {
            if (!(e.isForMainFrame ?? true)) return;
            _err = 'load ${e.errorCode} ${e.description}';
          },
        ),
      );
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  /// SAM 移动版在会话失效时会调用 `alert('您还未登录或会话过期…')`。
  /// 原生对话框会把页面 JS 线程锁住，之后所有 `runJavaScript` 都排队等它，
  /// 表现就是「一直读不到数据」。这里把三类弹窗全部接管掉，页面不再被卡。
  Future<void> _hookDialogs() async {
    final p = _c.platform;
    if (p is! AndroidWebViewController) return;
    try {
      await p.setOnJavaScriptAlertDialog((_) async {});
      await p.setOnJavaScriptConfirmDialog((_) async => true);
      await p.setOnJavaScriptTextInputDialog((_) async => '');
    } catch (_) {}
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// 先进 CAS 探针域建立 cookie 作用域，再带着 TGC 跳 SAM。
  ///
  /// 刻意不依赖 onPageFinished：在不显示（甚至 1 像素）的 WebView 上实测
  /// 这个回调不触发，页面只会一直空转。改成固定节奏轮询
  /// `currentUrl` + `innerText`，加载器回调是否可靠都不影响结果。
  Future<void> _boot() async {
    if (!mounted) return;
    await _hookDialogs();
    // 乐观登录进来时 cookie jar 可能还没恢复，先确保有 CAS 登录态再探针。
    try {
      await _api.ensureAuthenticated();
    } catch (_) {}
    if (!mounted) return;
    try {
      await _c.loadRequest(Uri.parse(_probe));
    } catch (e) {
      _err = 'probe $e';
    }
    _poll?.cancel();
    _ticks = 0;
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  Future<void> _tick() async {
    if (!mounted) {
      _poll?.cancel();
      return;
    }
    _ticks++;
    try {
      final u = await _c.currentUrl();
      if (u != null && u.isNotEmpty) _here = u;
    } catch (_) {}

    // 第 1 轮：CAS 域已加载，写 TGC 后进 SAM。
    if (_stage == 0) {
      _stage = 1;
      await _writeCookies();
      final target = _samUrl;
      try {
        await _c.loadRequest(Uri.parse(target));
      } catch (e) {
        _err = 'sam $e';
      }
      return;
    }

    // 第 4 轮起仍停在 CAS 登录页：TGC 没带进去，强制重登一次再走。
    if (_here.contains('/cas/login') && !_retried && _ticks >= 4) {
      _retried = true;
      try {
        await _api.ensureAuthenticated(force: true);
      } catch (e) {
        _err = 'reauth $e';
      }
      _stage = 0;
      _ticks = 0;
      try {
        await _c.loadRequest(Uri.parse(_probe));
      } catch (_) {}
      return;
    }

    // DNS 都解析不了（流量下公网没有 sam 的 A 记录）就别等满 24 秒。
    if (_busy && _err.contains('ERR_NAME_NOT_RESOLVED')) {
      _poll?.cancel();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _fail = '没读到账户信息（需要校园网）';
      });
      return;
    }

    await _grab();

    // 12 轮（约 24 秒）还没读到就收尾，不无限转圈。
    if (_busy && _ticks >= 12) {
      _poll?.cancel();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _fail = _here.contains('/cas/login')
            ? '登录态没带进去'
            : '没读到账户信息（需要校园网）';
      });
    }
  }

  Future<void> _grab() async {
    await _muteDialogs();
    String text = '';
    try {
      // 用 textContent 而不是 innerText：innerText 走布局计算，WebView 不可见
      // 时返回空串或残缺文本；textContent 只依赖 DOM。顺带把同源 iframe 的
      // 正文拼进来，桌面版 frameset 也能兜住。
      final r = await _c.runJavaScriptReturningResult(
        '(function(){try{var o=[];function g(d){try{if(d&&d.body&&d.body.textContent)'
        'o.push(d.body.textContent)}catch(e){}}g(document);'
        'try{for(var i=0;i<window.frames.length;i++){g(window.frames[i].document)}}'
        'catch(e){}return o.join("\\n").slice(0,20000)}catch(e){return "JSERR:"+e.message}})()',
      );
      text = _unquote(r);
      _diag = 'len=${text.length} tick=$_ticks stage=$_stage';
    } catch (e) {
      _diag = 'js-err $e';
    }

    // 浏览器自己的错误页（404 / net::ERR_*）不是账户数据，别拿去解析。
    final bad = text.contains('Error response') ||
        text.contains('ERR_') ||
        text.contains('net::');
    if (bad) {
      _snippet = text.replaceAll(RegExp(r'\s+'), ' ').trim();
      return;
    }

    final acc = SamAccount.parse(text);
    if (acc.isEmpty) {
      final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
      _snippet = flat.length > 200 ? flat.substring(0, 200) : flat;
      return;
    }

    _poll?.cancel();
    if (!mounted) return;
    setState(() {
      _acc = acc;
      _at = DateTime.now();
      _busy = false;
      _fail = null;
    });
  }

  /// SAM 移动版在会话失效时会自己 `alert('您还未登录或会话过期...')`。
  /// 原生对话框会把页面 JS 卡住，之后所有 runJavaScript 都排队等它 ——
  /// 实测就是「一直读不到数据」的直接原因，这里提前换成静默版本。
  Future<void> _muteDialogs() async {
    try {
      await _c.runJavaScript(
        'try{window.alert=function(){};window.confirm=function(){return true};'
        'window.prompt=function(){return ""}}catch(e){}',
      );
    } catch (_) {}
  }

  /// runJavaScriptReturningResult 在 Android 上会带回 JSON 引号，统一剥一层。
  String _unquote(Object? r) {
    var s = r.toString();
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
      try {
        s = jsonDecode(s) as String;
      } catch (_) {}
    }
    return s;
  }

  Future<List<(String, String, String)>> _casCookies() async {
    final out = <(String, String, String)>[];
    for (final c in _api.sessionDio.cookieJar.allCookies) {
      final d = c.domain.toLowerCase();
      if (!d.endsWith('hunau.edu.cn')) continue;
      out.add((c.name, c.value, d));
    }
    return out;
  }

  /// 写 cookie 走 document.cookie：CookieManager 会对 base64 的 + / = 做
  /// URL 编码，服务端直接判无效。
  Future<void> _writeCookies() async {
    final cookies = await _casCookies();
    if (cookies.isEmpty) return;
    final sb = StringBuffer();
    for (final c in cookies) {
      sb.writeln('try{document.cookie=${jsonEncode('${c.$1}=${c.$2}; path=/; domain=.hunau.edu.cn')};}catch(e){}');
    }
    try {
      await _c.runJavaScript(sb.toString());
    } catch (_) {}
  }

  void _openWeb() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WebAppPage.site('sam'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final acc = _acc;
    return Scaffold(
      appBar: AppBar(
        title: const Text('校园网充值'),
        actions: [
          IconButton(
            tooltip: '重新读取',
            onPressed: _busy
                ? null
                : () {
                    setState(() {
                      _busy = true;
                      _fail = null;
                      _stage = 0;
                      _retried = false;
                    });
                    _boot();
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          // WebView 铺满底层、由上面这层纸色挡住：缩到 1 像素或移出屏幕时，
          // JSF 页面读出来是空的（Chromium 不给极小 viewport 正常渲染），
          // 只有正常尺寸才拿得到 DOM 文本。
          Positioned.fill(
            child: IgnorePointer(
              child: WebViewWidget(controller: _c),
            ),
          ),
          Positioned.fill(
            child: ColoredBox(color: Pal.paper, child: _body(acc)),
          ),
        ],
      ),
    );
  }

  Widget _body(SamAccount? acc) {
    if (_busy && acc == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 16),
              const Text(
                '正在读取校园网账户…',
                textAlign: TextAlign.center,
                style: TextStyle(color: Pal.inkSoft),
              ),
            ],
          ),
        ),
      );
    }
    if (acc == null) return _failView();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        _balanceCard(acc),
        const SizedBox(height: 12),
        _planCard(acc),
        const SizedBox(height: 12),
        _actionCard(),
        const SizedBox(height: 18),
        Center(
          child: Text(
            _at == null
                ? '数据来源：SAM 自助服务'
                : '数据来源：SAM 自助服务 · '
                      '${_at!.hour.toString().padLeft(2, '0')}:'
                      '${_at!.minute.toString().padLeft(2, '0')} 读取',
            style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
          ),
        ),
      ],
    );
  }

  Widget _failView() {
    final needNet = (_fail ?? '').contains('校园网');
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              needNet ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
              size: 34,
              color: Pal.inkFaint,
            ),
            const SizedBox(height: 16),
            Text(
              _fail ?? '读取失败',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: Pal.ink, height: 1.5),
            ),
            if (needNet) ...[
              const SizedBox(height: 8),
              const Text(
                '校园网自助服务的真实服务在校内网 10.100.0.11:8080，\n'
                '公网 DNS 不返回 A 记录，只有连校园网 HUNAU 才到得了。\n'
                '智慧湘农走的也是这条 sam.hunau.edu.cn，一样要连校园网；\n'
                '学校的 WebVPN 没有配置这个站点，流量下没有绕行通道。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Pal.inkSoft, height: 1.6),
              ),
            ],
            if (_here.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                _here.length > 76
                    ? '…${_here.substring(_here.length - 76)}'
                    : _here,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Pal.inkFaint),
              ),
            ],
            if (_err.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _err,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Pal.inkFaint),
              ),
            ],
            if (_snippet.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Pal.paperAlt,
                  borderRadius: BorderRadius.circular(Dim.cardRadius),
                ),
                child: Text(
                  _snippet,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Pal.inkFaint, height: 1.5),
                ),
              ),
            ],
            if (_diag.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _diag,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Pal.inkFaint),
              ),
            ],
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _busy = true;
                      _fail = null;
                      _stage = 0;
                      _retried = false;
                      _err = '';
                      _snippet = '';
                      _here = '';
                      _diag = '';
                    });
                    _boot();
                  },
                  child: const Text('重试'),
                ),
                FilledButton(
                  onPressed: _openWeb,
                  child: const Text('打开网页版'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _balanceCard(SamAccount a) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: Pal.panel,
        borderRadius: BorderRadius.circular(Dim.cardRadius),
        border: Border.all(color: Pal.rule, width: 0.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  [a.name, a.account].whereType<String>().join('  ·  '),
                  style: const TextStyle(
                    fontSize: 13,
                    color: Pal.inkSoft,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              if (a.status != null && a.status!.isNotEmpty)
                Text(
                  a.status!,
                  style: const TextStyle(fontSize: 12, color: Pal.accent),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                a.balance?.toStringAsFixed(2) ?? '--',
                style: const TextStyle(
                  fontSize: 40,
                  height: 1.0,
                  fontWeight: FontWeight.w300,
                  color: Pal.ink,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                '元',
                style: TextStyle(fontSize: 14, color: Pal.inkSoft),
              ),
              const Spacer(),
              if (a.pending != null)
                Text(
                  '待扣款 ${a.pending!.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Pal.ruleSoft),
          const SizedBox(height: 14),
          Row(
            children: [
              _metric('累计充值', a.recharge),
              const SizedBox(width: 28),
              _metric('累计消费', a.consume),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, double? v) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
        ),
        const SizedBox(height: 4),
        Text(
          v == null ? '--' : v.toStringAsFixed(2),
          style: const TextStyle(fontSize: 17, color: Pal.ink),
        ),
      ],
    );
  }

  Widget _planCard(SamAccount a) {
    final rows = <(String, String?)>[
      ('当前套餐', a.plan),
      ('计费策略', a.policy),
      ('计费周期', a.period),
      ('剩余天数', a.daysLeft == null ? null : '${a.daysLeft} 天'),
    ].where((e) => e.$2 != null && e.$2!.isNotEmpty).toList();
    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 6),
      decoration: BoxDecoration(
        color: Pal.panel,
        borderRadius: BorderRadius.circular(Dim.cardRadius),
        border: Border.all(color: Pal.rule, width: 0.6),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: Pal.ruleSoft),
            SizedBox(
              height: Dim.rowMin,
              child: Row(
                children: [
                  Text(
                    rows[i].$1,
                    style: const TextStyle(fontSize: 14, color: Pal.inkSoft),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      rows[i].$2!,
                      textAlign: TextAlign.right,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, color: Pal.ink),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Pal.paperAlt,
        borderRadius: BorderRadius.circular(Dim.cardRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              onPressed: _openWeb,
              icon: const Icon(Icons.add_card_outlined, size: 18),
              label: const Text('去充值'),
            ),
          ),
          Container(width: 0.6, height: 22, color: Pal.rule),
          Expanded(
            child: TextButton.icon(
              onPressed: _openWeb,
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: const Text('账务明细'),
            ),
          ),
        ],
      ),
    );
  }
}
