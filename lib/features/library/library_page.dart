import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import 'book_search_page.dart';
import 'borrowing_records_page.dart';
import 'reserve_history_page.dart';
import 'seat_map_page.dart';
import 'seat_page.dart';

/// 图书馆首页：快速预约 / 预约选座 / 图书查询 / 借阅记录 四个入口，
/// 下方展示近期预约记录（数据来自图书馆座位预约历史接口）。
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  /// 建议路由：由 lead 在路由表/服务页入口接入。
  static const String routeName = '/library';

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  static const int _recentLimit = 5;

  /// 首页主数据的固定缓存键（子页预约/取消成功后也按这个键失效）。
  static const String _homeCacheKey = 'library.home';

  List<LibraryReserveModel> _recent = const [];
  bool _loading = true;
  String? _error;
  bool _started = false;
  DateTime? _updatedAt;
  int _loadSeq = 0;

  static Map<String, dynamic> _decodeSnapshot(Object? json) =>
      (json as Map).cast<String, dynamic>();

  /// 只存首页卡片要显示的字段（不存 uname / uid 等身份字段）。
  static Map<String, dynamic> _encodeRecord(LibraryReserveModel r) => {
        'id': r.id,
        'seatNum': r.seatNum,
        'startTime': r.startTime.millisecondsSinceEpoch,
        'endTime': r.endTime.millisecondsSinceEpoch,
        'signInTime': r.signInTime?.millisecondsSinceEpoch,
        'status': r.status,
        'firstLevelName': r.firstLevelName,
        'secondLevelName': r.secondLevelName,
        'thirdLevelName': r.thirdLevelName,
        'today': r.today,
        'duration': r.duration,
        'learnDuration': r.learnDurationMs,
        'type': r.type,
      };

  static List<LibraryReserveModel> _decodeRecent(Object? json) {
    final m = _decodeSnapshot(json);
    final list = m['recent'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => LibraryReserveModel.fromJson(e.cast<String, dynamic>()))
        .toList(growable: false);
  }

  static String _hhmm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    final cache = CampusScope.read(context).dataCache;
    setState(() {
      // 刷新中不清空已有列表：只有既无列表也无快照时才转圈。
      _loading = _recent.isEmpty && _updatedAt == null;
      _error = null;
    });
    // 1) 先读缓存填满界面。
    final entry = await cache.read<List<LibraryReserveModel>>(
      _homeCacheKey,
      _decodeRecent,
    );
    if (!mounted || seq != _loadSeq) return;
    if (entry != null) {
      setState(() {
        _recent = entry.value.take(_recentLimit).toList(growable: false);
        _updatedAt = entry.at;
        _loading = false;
        _error = null;
      });
    }
    // 2) 再网络刷新。
    try {
      final api = CampusScope.read(context).api;
      final page = await api.library.fetchReserveHistoryPage(
        indexId: 0,
        pageSize: _recentLimit,
      );
      if (!mounted || seq != _loadSeq) return;
      final records = page.records.take(_recentLimit).toList(growable: false);
      setState(() {
        _recent = records;
        _updatedAt = DateTime.now();
        _loading = false;
        _error = null;
      });
      await cache.write(_homeCacheKey, {
        'recent': [for (final r in records) _encodeRecord(r)],
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        if (_recent.isEmpty && _updatedAt == null) _error = humanize(e);
      });
      if (_recent.isNotEmpty || _updatedAt != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('刷新失败，显示的是缓存数据：${humanize(e)}'),
          ),
        );
      }
    }
  }

  Future<void> _open(Widget page, {bool refreshOnReturn = false}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => page),
    );
    if (refreshOnReturn && mounted) {
      // 子页可能刚预约/取消/签到过：先让首页快照失效，再走既有刷新。
      await CampusScope.read(context).dataCache.remove(_homeCacheKey);
      if (!mounted) return;
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('图书馆'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            _buildEntries(),
            const SizedBox(height: 22),
            Row(
              children: [
                Text('近期预约记录', style: theme.textTheme.titleMedium),
                const Spacer(),
                if (_updatedAt != null) ...[
                  Text(
                    '更新于 ${_hhmm(_updatedAt!)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                TextButton(
                  onPressed: () => _open(const SeatHistoryPage()),
                  child: const Text('查看全部'),
                ),
              ],
            ),
            const SizedBox(height: 2),
            _buildRecent(theme),
          ],
        ),
      ),
    );
  }

  Widget _buildEntries() {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 2.6,
      children: [
        _EntryCard(
          icon: Icons.bolt_rounded,
          title: '快速预约',
          onTap: () => _open(const LibrarySeatPage(), refreshOnReturn: true),
        ),
        _EntryCard(
          icon: Icons.event_seat_rounded,
          title: '预约选座',
          onTap: () => _open(const SeatMapPage(), refreshOnReturn: true),
        ),
        _EntryCard(
          icon: Icons.menu_book_rounded,
          title: '图书查询',
          onTap: () => _open(const BookSearchPage()),
        ),
        _EntryCard(
          icon: Icons.library_books_outlined,
          title: '借阅记录',
          onTap: () => _open(const BorrowingRecordsPage()),
        ),
      ],
    );
  }

  Widget _buildRecent(ThemeData theme) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_recent.isEmpty && _error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_recent.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text('还没有预约记录', style: theme.textTheme.bodySmall),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final record in _recent)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ReserveHistoryCard(record: record),
          ),
        if (_error != null)
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(12);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
