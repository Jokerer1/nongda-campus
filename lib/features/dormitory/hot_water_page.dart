import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/theme/app_theme.dart';

import 'hot_water_service.dart';

/// 宿舍热水：开阀 / 结束用水 / 用水记录。
///
/// 所有结果都来自真实接口调用；接口失败时展示错误，不模拟成功状态。
class HotWaterPage extends StatefulWidget {
  const HotWaterPage({super.key});

  @override
  State<HotWaterPage> createState() => _HotWaterPageState();
}

class _HotWaterPageState extends State<HotWaterPage> {
  static const _activeKey = 'nongda.hotwater.active';
  static const _historyKey = 'nongda.hotwater.history';

  final TextEditingController _poscodeCtrl = TextEditingController();
  HotWaterService? _service;
  CampusController? _controller;
  bool _initialized = false;

  List<HotWaterRecord> _records = const [];
  bool _recordsLoading = true;
  Object? _recordsError;

  bool _busy = false;
  String? _actionError;

  String? _activeCode;
  String? _activeName;
  DateTime? _activeSince;
  Timer? _ticker;

  List<Map<String, String>> _history = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final controller = CampusScope.of(context);
    _controller = controller;
    _service = HotWaterService(
      dio: controller.api.sessionDio.dio,
      sessionDelegate: controller.api.electricitySessionDelegate,
    );
    _restoreLocalState();
    _refreshRecords();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _poscodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _restoreLocalState() async {
    final store = _controller?.store;
    if (store == null) return;
    final activeRaw = await store.getString(_activeKey);
    final historyRaw = await store.getString(_historyKey);
    if (!mounted) return;
    String? code;
    String? name;
    DateTime? since;
    if (activeRaw != null && activeRaw.isNotEmpty) {
      try {
        final map = jsonDecode(activeRaw) as Map<String, dynamic>;
        code = (map['poscode'] ?? '').toString();
        name = (map['posname'] ?? '').toString();
        since = DateTime.tryParse((map['since'] ?? '').toString());
      } catch (_) {
        // 旧状态损坏时忽略，不影响新操作。
      }
    }
    final history = <Map<String, String>>[];
    if (historyRaw != null && historyRaw.isNotEmpty) {
      try {
        final list = jsonDecode(historyRaw) as List<dynamic>;
        for (final item in list.whereType<Map>()) {
          final poscode = (item['poscode'] ?? '').toString();
          if (poscode.isNotEmpty) {
            history.add({
              'poscode': poscode,
              'posname': (item['posname'] ?? '').toString(),
            });
          }
        }
      } catch (_) {
        // 忽略损坏的历史记录。
      }
    }
    setState(() {
      if (code != null && code.isNotEmpty) {
        _activeCode = code;
        _activeName = name ?? '';
        _activeSince = since ?? DateTime.now();
      }
      _history = history;
    });
    if (_activeCode != null) _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _persistActive() async {
    final store = _controller?.store;
    if (store == null) return;
    final code = _activeCode;
    if (code == null) {
      await store.remove(_activeKey);
      return;
    }
    await store.setString(
      _activeKey,
      jsonEncode({
        'poscode': code,
        'posname': _activeName ?? '',
        'since': (_activeSince ?? DateTime.now()).toIso8601String(),
      }),
    );
  }

  Future<void> _rememberDevice(String poscode, String posname) async {
    final next = <Map<String, String>>[
      {'poscode': poscode, 'posname': posname},
      ..._history.where((e) => e['poscode'] != poscode),
    ];
    final trimmed = next.take(8).toList();
    final store = _controller?.store;
    if (store != null) {
      await store.setString(_historyKey, jsonEncode(trimmed));
    }
    if (!mounted) return;
    setState(() => _history = trimmed);
  }

  Future<void> _refreshRecords() async {
    final service = _service;
    if (service == null) return;
    setState(() {
      _recordsLoading = true;
      _recordsError = null;
    });
    try {
      final list = await service.getRecords();
      if (!mounted) return;
      setState(() {
        _records = list;
        _recordsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recordsError = e;
        _recordsLoading = false;
      });
    }
  }

  String _describeError(Object error) {
    if (error is HotWaterValveException) {
      final extra = <String>[
        if (error.rawMessage.trim().isNotEmpty) '后台提示：${error.rawMessage.trim()}',
        if (error.cmdrecno.isNotEmpty) '错误码 ${error.cmdrecno}',
      ];
      return extra.isEmpty
          ? error.message
          : '${error.message}\n${extra.join(' · ')}';
    }
    return humanize(error);
  }

  Future<bool> _confirm({
    required String title,
    required String content,
    required String confirmText,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmText),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _start() async {
    if (_busy) return;
    final code = _poscodeCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _actionError = '请输入热水器上的 6 位设备号');
      return;
    }
    if (_activeCode != null) {
      setState(() => _actionError = '当前还有未结束的用水，请先结束用水再开启新设备');
      return;
    }
    final ok = await _confirm(
      title: '开启设备 $code？',
      content: '开阀后将立即开始按用水计费，用完请及时点击「结束用水」。',
      confirmText: '开阀',
    );
    if (ok != true || !mounted) return;
    final service = _service;
    if (service == null) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final result = await service.start(code);
      await _rememberDevice(result.poscode, result.posname);
      if (!mounted) return;
      setState(() {
        _activeCode = result.poscode;
        _activeName = result.posname;
        _activeSince = DateTime.now();
        _busy = false;
      });
      await _persistActive();
      _startTicker();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.posname.isEmpty
                  ? '已开阀：${result.poscode}'
                  : '已开阀：${result.posname}',
            ),
          ),
        );
      }
      await _refreshRecords();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = _describeError(e);
      });
    }
  }

  Future<void> _stop() async {
    if (_busy) return;
    final code = _activeCode;
    if (code == null) return;
    final ok = await _confirm(
      title: '结束用水？',
      content: '确认设备已关闭？结束后将停止计费，并刷新用水记录。',
      confirmText: '结束用水',
    );
    if (ok != true || !mounted) return;
    final service = _service;
    if (service == null) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await service.stop(code);
      if (!mounted) return;
      _ticker?.cancel();
      setState(() {
        _activeCode = null;
        _activeName = null;
        _activeSince = null;
        _busy = false;
      });
      await _persistActive();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已结束用水')),
        );
      }
      await _refreshRecords();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError =
            '结束用水请求失败，设备可能仍在计费，请重试或到热水器端关闭。\n${_describeError(e)}';
      });
    }
  }

  Future<void> _scanOrPaste() async {
    final input = TextEditingController();
    String? sheetError;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                18,
                20,
                20 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('扫码 / 粘贴设备号', style: Theme.of(ctx).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '本机未集成相机扫码组件：请用系统相机或微信扫一扫热水器二维码，把识别出的文字粘贴到下面，自动提取 6 位设备号。',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: input,
                    maxLines: 3,
                    minLines: 2,
                    autofocus: false,
                    decoration: const InputDecoration(
                      hintText: '粘贴二维码内容，例如 https://...poscode=123456',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (sheetError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      sheetError!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final data = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          final text = data?.text ?? '';
                          if (text.trim().isEmpty) {
                            setSheetState(() => sheetError = '剪贴板为空');
                            return;
                          }
                          input.text = text.trim();
                          setSheetState(() => sheetError = null);
                        },
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: const Text('读取剪贴板'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () {
                          final code = extractHotWaterPoscode(input.text);
                          if (code == null) {
                            setSheetState(() => sheetError = '没有识别到 6 位设备号');
                            return;
                          }
                          Navigator.of(ctx).pop(code);
                        },
                        child: const Text('识别设备号'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    input.dispose();
    if (picked == null || !mounted) return;
    _poscodeCtrl.text = picked;
    setState(() => _actionError = null);
  }

  String _elapsedText() {
    final since = _activeSince;
    if (since == null) return '';
    final diff = DateTime.now().difference(since);
    final safe = diff.isNegative ? Duration.zero : diff;
    final h = safe.inHours;
    final m = safe.inMinutes.remainder(60);
    final s = safe.inSeconds.remainder(60);
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('宿舍热水')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          if (_activeCode != null) _buildActiveCard(theme) else _buildStartCard(theme),
          if (_actionError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: theme.colorScheme.error.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _actionError!,
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('用过的设备', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in _history)
                  ActionChip(
                    label: Text(
                      (item['posname'] ?? '').isEmpty
                          ? item['poscode']!
                          : '${item['posname']} · ${item['poscode']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: _busy
                        ? null
                        : () {
                            _poscodeCtrl.text = item['poscode'] ?? '';
                            setState(() => _actionError = null);
                          },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          const Divider(color: Pal.rule),
          Row(
            children: [
              Expanded(
                child: Text('用水记录', style: theme.textTheme.titleMedium),
              ),
              IconButton(
                tooltip: '刷新记录',
                onPressed: _recordsLoading ? null : _refreshRecords,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _buildRecords(theme),
        ],
      ),
    );
  }

  Widget _buildStartCard(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '6位设备号',
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.textTheme.bodyLarge?.color,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _poscodeCtrl,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          enabled: !_busy,
          decoration: InputDecoration(
            hintText: '请输入6位设备号',
            counterText: '',
            prefixIcon: const Icon(
              Icons.water_drop_outlined,
              color: Pal.accent,
              size: 20,
            ),
            suffixIcon: IconButton(
              icon: const Icon(Icons.qr_code_scanner_rounded),
              tooltip: '扫码 / 粘贴',
              onPressed: _busy ? null : _scanOrPaste,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Pal.rule),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Pal.accent, width: 1.5),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
          onSubmitted: (_) => _start(),
        ),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(46),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          onPressed: _busy ? null : _start,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('开始用水'),
        ),
      ],
    );
  }

  Widget _buildActiveCard(ThemeData theme) {
    final name = _activeName ?? '';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Pal.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Pal.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.water_drop_rounded, color: Pal.accent, size: 20),
              const SizedBox(width: 8),
              Text('正在用水', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(_elapsedText(), style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            name.isEmpty ? '设备 ${_activeCode!}' : '$name · ${_activeCode!}',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '开始于 ${_formatSince()}（本机记录，结束用水成功后清除）',
            style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
              ),
              onPressed: _busy ? null : _stop,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.stop_circle_outlined, size: 18),
              label: Text(_busy ? '请求中…' : '结束用水'),
            ),
          ),
        ],
      ),
    );
  }

  String _formatSince() {
    final since = _activeSince;
    if (since == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${since.year}-${two(since.month)}-${two(since.day)} '
        '${two(since.hour)}:${two(since.minute)}:${two(since.second)}';
  }

  Widget _buildRecords(ThemeData theme) {
    if (_recordsLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_recordsError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            Text(
              humanize(_recordsError!),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _refreshRecords,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_records.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            '暂无热水消费记录',
            style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkFaint),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final r in _records)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.receipt_long_outlined,
                    size: 18,
                    color: Pal.inkSoft,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.poscode.isEmpty ? '热水设备' : '设备 ${r.poscode}',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (r.beginTime.isNotEmpty) r.beginTime,
                          if (r.duration.isNotEmpty) '时长 ${r.duration}',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Pal.inkFaint,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  r.amount.isEmpty ? '—' : '¥${r.amount}',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
