import 'dart:convert';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/telemetry.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/features/wallet/card_pay_page.dart';
import 'package:nongda/theme/app_theme.dart';

/// 校园卡：付款码 + 余额 + 充值入口。
///
/// 付款码有时效，进页面拉一次；扫码前可以下拉刷新。充值只负责把金额交给
/// 学校支付网关，本机不碰任何支付密码。
class CardPage extends StatefulWidget {
  const CardPage({super.key, this.openCode = false});

  /// 从首页「付款码」直接进来时，把码放到最显眼的位置。
  final bool openCode;

  @override
  State<CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<CardPage> with WidgetsBindingObserver {
  CampusCardInfo? _info;
  CampusCardPaymentCode? _code;
  bool _loading = true;
  bool _fetching = false;
  Object? _error;

  /// 退到后台后付款码只隐藏不展示，回前台需用户点击重新取码。
  bool _codeHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_codeHidden) {
        setState(() {
          _codeHidden = true;
          _code = null;
        });
      }
    }
  }

  /// 用户主动点击后重新取码并显示。
  Future<void> _revealCode() async {
    if (_fetching) return;
    setState(() {
      _codeHidden = false;
      _code = null;
      _loading = true;
      _error = null;
    });
    await _load(force: true);
  }

  Future<void> _load({bool force = false}) async {
    if (_fetching) return;
    _fetching = true;
    final controller = CampusScope.of(context);
    final api = controller.api;
    // 后台预热过的码（55 秒内）先直接出图，不再整页转圈；余额也先用缓存。
    final cached = force ? null : api.campusCard.getCachedPaymentCode();
    if (!mounted) {
      _fetching = false;
      return;
    }
    if (cached != null && _code == null) {
      setState(() {
        _code = cached;
        _info ??= controller.cardInfoCache;
        _loading = false;
        _error = null;
      });
    } else if (_code == null && _info == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    final sw = Stopwatch()..start();
    try {
      final info = await api.campusCard.fetchRechargeInfo(forceRefresh: force);
      final code = await api.campusCard.fetchPaymentCode(forceRefresh: force);
      if (!mounted) return;
      setState(() {
        _info = info;
        _code = code;
        _loading = false;
        _error = null;
      });
      Telemetry.track(
        'action',
        page: 'wallet',
        ok: true,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'paycode_ok'},
      );
    } catch (e) {
      if (!mounted) return;
      Telemetry.track(
        'action',
        page: 'wallet',
        ok: false,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'paycode_fail'},
      );
      // 码已经在屏幕上（缓存先出）时刷新失败不清屏，只提示。
      if (_code != null) {
        setState(() {
          _loading = false;
          _error = null;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(e)}')),
        );
      } else {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    } finally {
      _fetching = false;
    }
  }

  Uint8List? _qrBytes(String raw) {
    try {
      var text = raw;
      final comma = text.indexOf(',');
      if (comma >= 0) text = text.substring(comma + 1);
      return base64Decode(text.replaceAll(RegExp(r'\s'), ''));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('校园卡'),
        actions: [
          IconButton(
            onPressed: _loading
                ? null
                : () => _codeHidden ? _revealCode() : _load(force: true),
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return AsyncErrorView(
        message: humanize(_error!),
        onRetry: _codeHidden ? _revealCode : () => _load(force: true),
      );
    }
    final theme = Theme.of(context);
    final bytes =
        (_codeHidden || _code == null) ? null : _qrBytes(_code!.qrBase64);

    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 30),
        children: [
          Text('可用余额', style: labelCaps(color: Pal.inkFaint, size: 11)),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                _info?.balance ?? '—',
                style: displaySerif(size: 40, weight: FontWeight.w500),
              ),
              const SizedBox(width: 6),
              Text('元', style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint)),
            ],
          ),
          if (_info != null && _info!.idserial.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '卡号 ${_info!.idserial}',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
            ),
          ],
          const SizedBox(height: 26),
          const Divider(),
          const SizedBox(height: 18),
          Text('付款码', style: labelCaps(color: Pal.inkSoft, size: 11.5)),
          const SizedBox(height: 14),
          if (_codeHidden)
            InkWell(
              onTap: _revealCode,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                height: 210,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: Pal.rule),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.visibility_off_outlined,
                        color: Pal.inkFaint),
                    const SizedBox(height: 10),
                    Text(
                      '付款码已隐藏，点击刷新显示',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: Pal.inkFaint),
                    ),
                  ],
                ),
              ),
            )
          else if (bytes == null)
            Container(
              height: 210,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: Pal.rule),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                _code == null ? '付款码暂不可用' : '二维码解码失败',
                style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkFaint),
              ),
            )
          else
            Center(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Pal.rule),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Image.memory(
                  bytes,
                  width: 186,
                  height: 186,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox(
                    width: 186,
                    height: 186,
                    child: Center(child: Text('图片加载失败')),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              '打开此页会把码显示在屏幕上，用完记得退出；退到后台会自动隐藏，回到前台需点击刷新重新显示',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: Pal.inkFaint,
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(height: 26),
          const Divider(),
          const SizedBox(height: 18),
          Text('充值', style: labelCaps(color: Pal.inkSoft, size: 11.5)),
          const SizedBox(height: 12),
          _RechargePanel(
            onPick: (amount, channel) => _startRecharge(amount, channel),
          ),
          const SizedBox(height: 22),
          const Divider(),
          const SizedBox(height: 14),
          // 挂失和改密学校只给了 H5 页面，没有 API。这里拉起系统浏览器，
          // 不用 WebView，密码在学校页面上输，本应用不接触。
          Row(
            children: [
              Expanded(
                child: _CardAction(
                  label: '挂失 / 解挂',
                  icon: Icons.credit_card_off_outlined,
                  onTap: () => _openOfficial('cardloss'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _CardAction(
                  label: '修改密码',
                  icon: Icons.password_outlined,
                  onTap: () => _openOfficial('modifypwd'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '这两项学校只提供网页版，会用浏览器打开官方页面；'
            '本应用不接触你的卡密码。',
            style: labelCaps(color: Pal.inkSoft, size: 10.5),
          ),
        ],
      ),
    );
  }

  Future<void> _startRecharge(double amount, CardPayChannel channel) async {
    Telemetry.track('action', page: 'wallet', props: {'name': 'recharge_open'});
    final info = _info;
    // 学校返回的支付宝是整页 HTML 表单、微信是 mweb 深链，都要在 WebView /
    // 系统支付 App 里完成；不能把 form action 当普通网址丢给浏览器。
    final paid = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CardPayPage(
          channel: channel,
          amount: amount,
          balanceBefore: info?.balance,
        ),
      ),
    );
    if (!mounted) return;
    if (paid == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('充值成功，余额已刷新')),
      );
      _load(force: true);
    }
  }

  /// 挂失/改密没有 API，只能打开学校官方 H5。用系统浏览器，
  /// 不进 WebView，密码在学校页面上输。
  Future<void> _openOfficial(String anchor) async {
    final api = CampusScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final home = api.campusCard.getCampusCardHomeUrl();
      final target = anchor.isEmpty ? home : '$home#$anchor';
      await const MethodChannel('nongda/open').invokeMethod<bool>(
        'openUrl',
        <String, dynamic>{'url': target},
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }
}

class _CardAction extends StatelessWidget {
  const _CardAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Pal.rule),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: Pal.inkSoft),
              const SizedBox(width: 6),
              Text(label, style: labelCaps(color: Pal.ink, size: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RechargePanel extends StatefulWidget {
  const _RechargePanel({required this.onPick});

  final void Function(double amount, CardPayChannel channel) onPick;

  static const _amounts = [20.0, 50.0, 100.0, 200.0];

  @override
  State<_RechargePanel> createState() => _RechargePanelState();
}

class _RechargePanelState extends State<_RechargePanel> {
  final TextEditingController _controller = TextEditingController();
  double? _selected;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _select(double amount) {
    setState(() {
      _selected = amount;
      _controller.text = amount.toInt().toString();
    });
  }

  void _pay(CardPayChannel channel) {
    final amount = int.tryParse(_controller.text.trim());
    if (amount == null || amount < 1 || amount > 1000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入 1–1000 元的整数金额')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    widget.onPick(amount.toDouble(), channel);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final a in _RechargePanel._amounts)
              OutlinedButton(
                onPressed: () => _select(a),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(84, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  backgroundColor:
                      _selected == a ? Pal.accent.withValues(alpha: 0.08) : null,
                  foregroundColor: _selected == a ? Pal.accent : null,
                  side: _selected == a ? BorderSide(color: Pal.accent) : null,
                ),
                child: Text('¥${a.toInt()}'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: '其他金额',
            prefixText: '¥ ',
            hintText: '1–1000',
            isDense: true,
          ),
          onChanged: (_) => setState(() => _selected = null),
          onSubmitted: (_) => _pay(CardPayChannel.alipay),
        ),
        const SizedBox(height: 14),
        Text('支付方式', style: labelCaps(color: Pal.inkSoft, size: 10.5)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: () => _pay(CardPayChannel.alipay),
              icon: const Icon(Icons.account_balance_wallet_outlined, size: 15),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              label: const Text('支付宝支付'),
            ),
            OutlinedButton.icon(
              onPressed: () => _pay(CardPayChannel.wechat),
              icon: const Icon(Icons.chat_bubble_outline, size: 15),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              label: const Text('微信支付'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '充值走学校 fin-serv 网关下单，在支付宝 / 微信内完成支付；'
          '本应用不接触支付密码，完成后余额会自动刷新。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: Pal.inkFaint,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
