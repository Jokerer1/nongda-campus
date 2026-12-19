import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/theme/app_theme.dart';

/// 校园卡充值渠道。两者都走学校 fin-serv 网关下单。
enum CardPayChannel { alipay, wechat }

/// 校园卡充值付款页。
///
/// 支付宝：学校返回的是整页 HTML 表单（`htmlpost`），必须让表单在自己的
/// 页面里 POST 出去；把 form action 当普通网址丢给浏览器会丢掉隐藏字段。
/// 这里用可见的 WebView 自动提交表单并展示收银台（未装支付宝时页面上还有
/// 「打开支付宝APP付款」「继续浏览器付款」按钮），遇到 `alipays://` 深链
/// 再交给系统支付宝打开，同时轮询余额变化确认到账。
///
/// 微信：先下单拿 `mweb_url`，再从 H5 里抽 `weixin://wap/pay` 深链唤起微信；
/// 抽不到或唤起失败就退到 WebView 直接加载 H5（必须显式带 fin-serv 的
/// Referer，否则微信回 errcode 268498482「商家参数格式有误」），并轮询
/// 订单状态 / 余额。
class CardPayPage extends StatefulWidget {
  const CardPayPage({
    super.key,
    required this.channel,
    required this.amount,
    this.balanceBefore,
  });

  final CardPayChannel channel;
  final double amount;

  /// 进入充值前的余额（字符串，来自卡片信息），用于轮询到账。
  final String? balanceBefore;

  @override
  State<CardPayPage> createState() => _CardPayPageState();
}

class _CardPayPageState extends State<CardPayPage>
    with WidgetsBindingObserver {
  static const _baseUrl = 'https://fin-serv.hunau.edu.cn/';

  /// 与 fin-serv 网关一致的超星内嵌 WebView UA（上游充值页用的同一串）。
  static const _ua =
      'Mozilla/5.0 (Linux; Android 16; MEIZU 20 Build/BQ2A.251110.001-BP2A.250605.031.A3; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/147.0.7727.55 '
      'Mobile Safari/537.36 (device:MEIZU 20) Language/zh_CN '
      'com.chaoxing.mobile.hunannongyedaxue/ChaoXingStudy_1000257_5.3_android_phone_53_234 (Kalimdor)';

  WebViewController? _web;
  WeChatRechargeOrder? _order;
  Timer? _poll;
  bool _starting = true;
  bool _checking = false;
  bool _finished = false;
  bool _formSubmitted = false;
  String? _error;
  String _note = '正在创建支付订单…';
  double? _baseline;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _baseline = double.tryParse(widget.balanceBefore ?? '');
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _set(void Function() fn) {
    if (!mounted) return;
    setState(fn);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkStatus();
    }
  }

  Future<void> _start() async {
    if (!mounted) return;
    final api = CampusScope.of(context).api;
    _poll?.cancel();
    _set(() {
      _starting = true;
      _error = null;
      _finished = false;
      _formSubmitted = false;
      _note = '正在创建支付订单…';
    });
    try {
      if (widget.channel == CardPayChannel.alipay) {
        final form = await api.campusCard.getAlipayForm(widget.amount);
        if (!mounted) return;
        final web = _createWeb();
        _web = web;
        _set(() => _note = '正在跳转支付宝，请在支付宝中完成支付');
        await web.loadHtmlString(form, baseUrl: _baseUrl);
        _set(() => _starting = false);
      } else {
        final order = await api.campusCard.createWeChatOrder(widget.amount);
        _order = order;
        String? deep;
        try {
          deep = await api.campusCard.getWeChatDeepLink(order.mwebUrl);
        } catch (_) {
          deep = null;
        }
        var launched = false;
        if (deep != null && deep.isNotEmpty) {
          launched = await _openExternal(deep);
        }
        if (!mounted) return;
        if (!launched) {
          final web = _createWeb();
          _web = web;
          _set(() {
            _starting = false;
            _note = '请在下方页面完成微信支付；页面会自动尝试唤起微信';
          });
          // 微信 checkmweb 校验来源：不带 Referer 或 Referer 不是学校网关时回
          // errcode 268498482「商家参数格式有误，请联系商家解决」。
          // loadHtmlString(baseUrl: 学校) 的本地 stub 页在 Android WebView 里
          // 不会把学校域名作为 Referer 带出去，所以直接 loadRequest 并显式带头。
          await web.loadRequest(
            Uri.parse(order.mwebUrl),
            headers: <String, String>{'Referer': _baseUrl, 'User-Agent': _ua},
          );
        } else {
          _set(() {
            _starting = false;
            _note = '已唤起微信，请在微信中完成支付';
          });
        }
      }
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      _set(() {
        _starting = false;
        _error = humanize(e);
      });
    }
  }

  WebViewController _createWeb() {
    final web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setUserAgent(_ua);
    web.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (req) {
          final url = req.url;
          final scheme = (Uri.tryParse(url)?.scheme ?? '').toLowerCase();
          if (scheme == 'http' ||
              scheme == 'https' ||
              scheme == 'about' ||
              scheme == 'data' ||
              scheme == 'blob') {
            if (url.contains('paySuccess')) _markSuccess('支付成功');
            return NavigationDecision.navigate;
          }
          if (scheme == 'intent') {
            _openIntent(url);
          } else {
            _openExternal(url).then((ok) {
              if (ok || !mounted || _finished) return;
              final label = scheme == 'weixin'
                  ? '微信'
                  : (scheme.startsWith('alipay') ? '支付宝' : '支付');
              _set(() => _note = '未能打开$label，请确认已安装$label后重试');
            });
          }
          return NavigationDecision.prevent;
        },
        onPageFinished: (url) => _onWebFinished(url, web),
      ),
    );
    final platform = web.platform;
    if (platform is AndroidWebViewController) {
      platform.setOnJavaScriptAlertDialog((_) async {});
      platform.setOnJavaScriptConfirmDialog((_) async => true);
      platform.setOnJavaScriptTextInputDialog((_) async => '');
    }
    return web;
  }

  Future<void> _onWebFinished(String url, WebViewController web) async {
    if (!mounted) return;
    if (url.contains('paySuccess')) {
      _markSuccess('支付成功');
      return;
    }
    if (widget.channel == CardPayChannel.alipay && !_formSubmitted) {
      try {
        final hasForm = await web.runJavaScriptReturningResult(
          "document.forms && document.forms.length > 0 ? 'y' : 'n'",
        );
        if ('$hasForm'.contains('y')) {
          _formSubmitted = true;
          await web.runJavaScript('document.forms[0].submit();');
        }
      } catch (_) {
        // 页面已自己提交或已跳走时忽略。
      }
    }
  }

  Future<bool> _openExternal(String url) async {
    try {
      final ok = await const MethodChannel('nongda/open').invokeMethod<bool>(
        'openUrl',
        <String, dynamic>{'url': url},
      );
      return ok ?? true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('没有找到可打开支付的应用，请先安装支付宝 / 微信')),
        );
      }
      return false;
    }
  }

  Future<void> _openIntent(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final frag = uri.fragment;
    final m = RegExp(r'scheme=([^;]+)').firstMatch(frag);
    final scheme = m?.group(1);
    if (scheme != null && scheme != 'intent') {
      final query = uri.query.isEmpty ? '' : '?${uri.query}';
      await _openExternal('$scheme://${uri.host}${uri.path}$query');
      return;
    }
    final fb = RegExp(r'S\.browser_fallback_url=([^;]+)').firstMatch(frag);
    if (fb != null) {
      await _openExternal(Uri.decodeComponent(fb.group(1)!));
      return;
    }
    await _openExternal(url);
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _checkStatus());
  }

  Future<void> _checkStatus() async {
    if (!mounted || _checking || _finished) return;
    _checking = true;
    try {
      if (widget.channel == CardPayChannel.wechat) {
        final order = _order;
        if (order != null) {
          try {
            final st = await CampusScope.of(context)
                .api
                .campusCard
                .queryWeChatPayStatus(
                  partnerjourno: order.partnerjourno,
                  returnurl: order.returnurl,
                );
            if (!mounted) return;
            if (st.isSuccess) {
              _markSuccess('支付成功');
              return;
            }
            final msg = st.message ?? '';
            if (!st.isPending && msg.isNotEmpty) {
              _set(() => _note = msg);
            }
          } catch (_) {}
        }
      }
      if (await _balanceIncreased()) {
        _markSuccess('充值成功');
      }
    } finally {
      _checking = false;
    }
  }

  Future<bool> _balanceIncreased() async {
    try {
      final api = CampusScope.of(context).api;
      final info = await api.campusCard.fetchRechargeInfo(forceRefresh: true);
      final now = double.tryParse(info.balance);
      if (now == null) return false;
      final base = _baseline;
      if (base == null) {
        _baseline = now;
        return false;
      }
      return now > base + 0.001;
    } catch (_) {
      return false;
    }
  }

  void _markSuccess(String note) {
    if (!mounted || _finished) return;
    _finished = true;
    _poll?.cancel();
    _set(() => _note = note);
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAlipay = widget.channel == CardPayChannel.alipay;
    final title = isAlipay ? '支付宝充值' : '微信支付充值';
    final web = _web;
    Widget content;
    if (_error != null) {
      content = AsyncErrorView(message: _error!, onRetry: _start);
    } else if (web != null) {
      // 支付宝的收银台页面在没有支付宝 App 时不会自动跳转，会停在
      // 「打开支付宝APP付款」按钮页；微信没装微信时也停在 H5 页。
      // 所以 WebView 必须可见，让用户能点页面上的按钮。
      content = WebViewWidget(controller: web);
    } else {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.open_in_new, size: 30, color: Pal.inkSoft),
            const SizedBox(height: 12),
            Text(
              isAlipay ? '请在支付宝中完成支付' : '请在微信中完成支付',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '完成后回到本页，会自动刷新余额',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '充值金额 ¥${widget.amount.toStringAsFixed(0)}',
                    style: displaySerif(size: 22, weight: FontWeight.w500),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (_starting || (!_finished && _error == null))
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _note,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Pal.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: _starting || _finished || _error != null
                            ? null
                            : _checkStatus,
                        child: const Text('我已完成支付'),
                      ),
                      if (_error != null) ...[
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: _start,
                          child: const Text('重试'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}
