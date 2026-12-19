import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/theme/app_theme.dart';

/// 我的账单：校园卡流水。
///
/// SDK 的 `TransactionGateway.queryTransactions` 需要起止日期和类型，
/// 这里给「近 7 天 / 近 30 天 / 本学期」三档，外加类型筛选。
class TransactionsPage extends StatefulWidget {
  const TransactionsPage({super.key});

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  static const _ranges = <String, int>{'近 7 天': 7, '近 30 天': 30, '近 90 天': 90};

  String _range = '近 30 天';
  TransactionType _type = TransactionType.all;
  bool _loading = true;
  Object? _error;
  List<TransactionRecord> _items = const [];
  DateTime? _updatedAt;
  int _loadSeq = 0;

  /// 按时间范围 + 类型区分，避免不同筛选混用一条缓存。
  String get _cacheKey =>
      'transactions.${_ranges[_range] ?? 30}d.${_type.name}';

  static List<TransactionRecord> _decodeItems(Object? json) {
    final m = (json as Map).cast<String, dynamic>();
    final list = m['items'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => TransactionRecord.fromJson(e.cast<String, dynamic>()))
        .toList(growable: false);
  }

  static String _hhmm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool filterChanged = false}) async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    final key = _cacheKey;
    final cache = CampusScope.read(context).dataCache;
    setState(() {
      if (filterChanged) {
        _items = const [];
        _updatedAt = null;
      }
      // 刷新中不清空已有列表：只有既无列表也无快照时才转圈。
      _loading = _items.isEmpty && _updatedAt == null;
      _error = null;
    });
    // 1) 先读缓存填满界面。
    final entry = await cache.read<List<TransactionRecord>>(
      key,
      _decodeItems,
    );
    if (!mounted || seq != _loadSeq) return;
    if (entry != null) {
      setState(() {
        _items = entry.value;
        _updatedAt = entry.at;
        _loading = false;
        _error = null;
      });
    }
    // 2) 再网络刷新。
    try {
      final api = CampusScope.read(context).api;
      await CampusScope.read(context).ensureAuthenticated();
      final now = DateTime.now();
      final begin = now.subtract(Duration(days: _ranges[_range] ?? 30));
      String fmt(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final list = await api.transactions.queryTransactions(
        beginDate: fmt(begin),
        endDate: fmt(now),
        tradeType: _type.value,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = list;
        _updatedAt = DateTime.now();
        _loading = false;
        _error = null;
      });
      await cache.write(key, {
        'items': [for (final t in list) t.toJson()],
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        if (_items.isEmpty && _updatedAt == null) _error = e;
      });
      if (_items.isNotEmpty || _updatedAt != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('刷新失败，显示的是缓存数据：${humanize(e)}'),
          ),
        );
      }
    }
  }

  double get _total {
    var sum = 0.0;
    for (final t in _items) {
      final v = double.tryParse(t.amount.replaceAll(RegExp(r'[^\d.\-]'), ''));
      if (v != null) sum += v;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的账单')),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final r in _ranges.keys) ...<Widget>[
                    _Chip(
                      label: r,
                      on: _range == r,
                      onTap: () {
                        setState(() => _range = r);
                        _load(filterChanged: true);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final t in TransactionType.values) ...<Widget>[
                    _Chip(
                      label: t.label,
                      on: _type == t,
                      onTap: () {
                        setState(() => _type = t);
                        _load(filterChanged: true);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
          if (_updatedAt != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '更新于 ${_hhmm(_updatedAt!)}',
                  style: const TextStyle(fontSize: 11, color: Pal.inkFaint),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return AsyncErrorView(message: humanize(_error!), onRetry: _load);
    }
    if (_items.isEmpty) {
      return const Center(
        child: Text('这段时间没有流水', style: TextStyle(color: Pal.inkFaint)),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        itemCount: _items.length + 1,
        separatorBuilder: (_, i) => i == 0
            ? const SizedBox(height: 0)
            : const Divider(height: 1, color: Pal.rule),
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Text('${_items.length} 笔', style: const TextStyle(color: Pal.inkFaint, fontSize: 12)),
                  const Spacer(),
                  Text(
                    '合计 ${_total.toStringAsFixed(2)}',
                    style: const TextStyle(color: Pal.inkFaint, fontSize: 12),
                  ),
                ],
              ),
            );
          }
          final t = _items[i - 1];
          final out = t.amount.startsWith('-');
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.merchantName.isEmpty ? '未知商户' : t.merchantName,
                        style: const TextStyle(fontSize: 14, color: Pal.ink, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        t.time,
                        style: const TextStyle(fontSize: 11, color: Pal.inkFaint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  t.amount,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: out ? Pal.ink : Pal.accent,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: on ? Pal.ink : Colors.transparent,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: on ? Pal.ink : Pal.rule),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: on ? Colors.white : Pal.inkSoft,
          ),
        ),
      ),
    );
  }
}
