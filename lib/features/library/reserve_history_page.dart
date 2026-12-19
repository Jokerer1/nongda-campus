import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/todo_quick_add.dart';
import '../../theme/app_theme.dart';

String _two(int v) => v.toString().padLeft(2, '0');

String _fmtDate(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String _fmtTime(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

/// 图书馆座位预约历史（游标分页）。
class SeatHistoryPage extends StatefulWidget {
  const SeatHistoryPage({super.key});

  @override
  State<SeatHistoryPage> createState() => _SeatHistoryPageState();
}

class _SeatHistoryPageState extends State<SeatHistoryPage> {
  static const int _pageSize = 20;
  static const double _loadMoreThreshold = 200;

  final ScrollController _scroll = ScrollController();
  final List<LibraryReserveModel> _records = [];
  final Set<int> _seenIds = {};
  int? _nextIndexId;
  bool _hasNextPage = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load(reset: true);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.maxScrollExtent - _scroll.position.pixels <
        _loadMoreThreshold) {
      _load(reset: false);
    }
  }

  Future<void> _load({required bool reset}) async {
    if (!reset && (_loadingMore || !_hasNextPage || _nextIndexId == null)) {
      return;
    }
    if (reset) {
      if (!mounted) return;
      setState(() {
        _loading = _records.isEmpty;
        _error = null;
      });
    } else {
      if (!mounted) return;
      setState(() => _loadingMore = true);
    }
    try {
      final api = CampusScope.of(context).api;
      final page = await api.library.fetchReserveHistoryPage(
        indexId: reset ? 0 : (_nextIndexId ?? 0),
        pageSize: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _records.clear();
          _seenIds.clear();
        }
        for (final r in page.records) {
          if (_seenIds.add(r.id)) _records.add(r);
        }
        _hasNextPage = page.hasNextPage;
        _nextIndexId = page.nextIndexId;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = humanize(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('预约历史'),
        actions: [
          IconButton(
            onPressed: _loading ? null : () => _load(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _records.isEmpty && _error != null
              ? _ErrorState(message: _error!, onRetry: () => _load(reset: true))
              : RefreshIndicator(
                  onRefresh: () => _load(reset: true),
                  child: _records.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 120),
                            _EmptyState(),
                          ],
                        )
                      : ListView.separated(
                          controller: _scroll,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                          itemCount: _records.length + 1,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            if (index == _records.length) {
                              return _buildFooter(theme);
                            }
                            return ReserveHistoryCard(record: _records[index]);
                          },
                        ),
                ),
    );
  }

  Widget _buildFooter(ThemeData theme) {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_hasNextPage) {
      return Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Pal.accent, fontSize: 12.5),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: OutlinedButton(
              onPressed: () => _load(reset: false),
              child: Text(_error != null ? '重试' : '加载更多'),
            ),
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: Text('没有更多了', style: theme.textTheme.bodySmall),
      ),
    );
  }
}

/// 单条座位预约记录卡片（预约历史页与图书馆首页近期记录共用）。
class ReserveHistoryCard extends StatelessWidget {
  const ReserveHistoryCard({super.key, required this.record});

  final LibraryReserveModel record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final room = record.fullRoomName;
    final day = record.today.isNotEmpty ? record.today : _fmtDate(record.startTime);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Pal.paperAlt,
        border: Border.all(color: Pal.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${record.seatNum.isNotEmpty ? '${record.seatNum} 号座' : '座位'}'
                  '${room.isNotEmpty ? ' · $room' : ''}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: Pal.rule),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  record.reserveStatus.label,
                  style: theme.textTheme.labelSmall?.copyWith(color: Pal.inkSoft),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$day  ${_fmtTime(record.startTime)} - ${_fmtTime(record.endTime)}',
            style: theme.textTheme.bodyMedium,
          ),
          if (record.hasLearned) ...[
            const SizedBox(height: 4),
            Text(
              record.learnDurationMs > 0
                  ? '在座 ${(record.learnDurationMs / 60000).round()} 分钟'
                  : '已签到',
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (record.endTime.isAfter(DateTime.now())) ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => addCampusTodo(
                  context,
                  title:
                      '图书馆座位：${record.thirdLevelName.isNotEmpty ? record.thirdLevelName : record.firstLevelName} ${record.seatNum}号座',
                  note: record.fullRoomName,
                  due: record.startTime,
                  source: 'library_seat',
                  sourceId: '${record.id}',
                  remindMinutes: 30,
                ),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('加入待办'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Icon(Icons.event_note_outlined, size: 40, color: Pal.inkFaint),
        const SizedBox(height: 10),
        Text('还没有座位预约记录', style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 36, color: Pal.accent),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
