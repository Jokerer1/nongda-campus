import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/todo_quick_add.dart';
import '../../theme/app_theme.dart';
import 'borrowing_records_page.dart';
import 'reserve_history_page.dart';
import 'seat_map_page.dart';

/// 图书馆座位：当前预约 + 快速预约。
class LibrarySeatPage extends StatefulWidget {
  const LibrarySeatPage({super.key});

  @override
  State<LibrarySeatPage> createState() => _LibrarySeatPageState();
}

class _LibrarySeatPageState extends State<LibrarySeatPage> {
  LibraryIndexData? _index;
  LibraryMatchedSeatModel? _matched;
  DateTime _day = DateTime.now();
  String? _start;
  String? _end;
  bool _loading = true;
  bool _busy = false;
  Object? _error;

  List<String> _slots = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_index == null && !_busy) _load();
  }

  String get _dayText =>
      '${_day.year}-${_day.month.toString().padLeft(2, '0')}-${_day.day.toString().padLeft(2, '0')}';

  Future<void> _openSeatMap() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SeatMapPage()),
    );
    if (ok == true) await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = CampusScope.of(context).api;
      final idx = await api.library.fetchIndexData();
      final live = await api.library.fetchLiveStartEndTime();
      final start = (live['startTime'] ?? live['start'] ?? '08:00').toString();
      final end = (live['endTime'] ?? live['end'] ?? '22:00').toString();
      if (!mounted) return;
      setState(() {
        _index = idx;
        var slots = _buildSlots(start, end);
        // 不在可预约时段（凌晨、闭馆日）时，服务端给的 start/end 会是一样或
        // 空字符串，算出来只有一个时间点 —— 结束时间下拉就是空的，点「找
        // 一个空座」会静默什么都不发生。这里退回配置里的开放时间，让页面
        // 至少有可选时段，也能把后端的真实报错显出来。
        if (slots.length < 2) {
          final cfg = idx.config;
          final openFrom = (cfg != null && cfg.monStartTime.isNotEmpty)
              ? cfg.monStartTime
              : '08:00';
          final openTo =
              (cfg != null && cfg.monEndTime.isNotEmpty) ? cfg.monEndTime : '22:00';
          slots = _buildSlots(openFrom, openTo);
        }
        _slots = slots;
        final first = _firstBookableIndex(slots, _day);
        _start ??= slots.isEmpty ? null : slots[first];
        _end ??= slots.isEmpty
            ? null
            : slots[(first + 2).clamp(0, slots.length - 1)];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// 今天只能从「当前时刻之后」的第一个时段开始；其余日期从 0 开始。
  int get _minIndex => _firstBookableIndex(_slots, _day);

  /// 第一个可约时段的下标：今天取「离现在最近的下一个半点」，其它日期取 0。
  static int _firstBookableIndex(List<String> slots, DateTime day) {
    if (slots.isEmpty) return 0;
    final now = DateTime.now();
    final isToday =
        day.year == now.year && day.month == now.month && day.day == now.day;
    if (!isToday) return 0;
    final cur = now.hour * 60 + now.minute;
    for (var i = 0; i < slots.length; i++) {
      if (_toMinutes(slots[i]) > cur) return i;
    }
    return slots.length - 1;
  }

  static int _toMinutes(String t) {
    final parts = t.split(':');
    if (parts.length < 2) return 8 * 60;
    return (int.tryParse(parts[0]) ?? 8) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  List<String> _buildSlots(String start, String end) {
    int toMin(String t) {
      final parts = t.split(':');
      if (parts.length < 2) return 8 * 60;
      return (int.tryParse(parts[0]) ?? 8) * 60 + (int.tryParse(parts[1]) ?? 0);
    }

    final s = toMin(start);
    final e = toMin(end);
    final out = <String>[];
    for (var m = s; m <= e; m += 30) {
      out.add('${(m ~/ 60).toString().padLeft(2, '0')}:'
          '${(m % 60).toString().padLeft(2, '0')}');
    }
    return out;
  }

  Future<void> _match() async {
    final start = _start;
    final end = _end;
    if (start == null || end == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前不在可预约时段，换个日期或稍后再试')),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _matched = null;
    });
    try {
      final seat = await CampusScope.of(context).api.library.matchSeat(
            startTime: start,
            endTime: end,
          );
      if (!mounted) return;
      setState(() {
        _matched = seat;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _busy = false;
      });
    }
  }

  Future<void> _submit() async {
    final seat = _matched;
    if (seat == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认预约'),
        content: Text(
          '${seat.thirdLevelName} · ${seat.seatNum} 号座\n'
          '$_dayText ${seat.startTime} - ${seat.endTime}\n'
          '时长 ${seat.duration}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await CampusScope.of(context).api.library.submitQuickReservation(
            roomId: seat.roomId,
            seatNum: seat.seatNum,
            day: _dayText,
            startTime: _start!,
            endTime: _end!,
          );
      // 预约成功：首页「近期预约记录」快照失效。
      if (mounted) {
        await CampusScope.read(context).dataCache.remove('library.home');
      }
      messenger.showSnackBar(const SnackBar(content: Text('预约成功')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(LibraryReserveModel r) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await CampusScope.of(context).api.library.cancelReservation(r.id);
      // 取消成功：首页「近期预约记录」快照失效。
      if (mounted) {
        await CampusScope.read(context).dataCache.remove('library.home');
      }
      messenger.showSnackBar(const SnackBar(content: Text('已取消')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }

  Widget _buildTimeSlider(BuildContext context) {
    final theme = Theme.of(context);
    if (_slots.length < 2) {
      return const SizedBox.shrink();
    }
    final minIdx = _minIndex;
    final maxIdx = _slots.length - 1;
    if (minIdx >= maxIdx) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          '今天已经没有可预约的时段了，换明天或后天',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    var s = _slots.indexOf(_start ?? _slots[minIdx]);
    var e = _slots.indexOf(_end ?? _slots[maxIdx]);
    if (s < minIdx) s = minIdx;
    if (e > maxIdx) e = maxIdx;
    if (e <= s) e = (s + 1).clamp(minIdx, maxIdx);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '时段',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Text('${_slots[s]} — ${_slots[e]}',
                style: theme.textTheme.titleMedium),
          ],
        ),
        RangeSlider(
          values: RangeValues(s.toDouble(), e.toDouble()),
          min: minIdx.toDouble(),
          max: maxIdx.toDouble(),
          divisions: maxIdx - minIdx,
          labels: RangeLabels(_slots[s], _slots[e]),
          onChanged: (v) {
            final a = v.start.round().clamp(minIdx, maxIdx);
            var b = v.end.round().clamp(minIdx, maxIdx);
            if (b <= a) b = (a + 1).clamp(minIdx, maxIdx);
            setState(() {
              _start = _slots[a];
              _end = _slots[b];
              _matched = null;
            });
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            children: [
              Text(_slots[minIdx], style: theme.textTheme.labelSmall),
              const Spacer(),
              Text(_slots[maxIdx], style: theme.textTheme.labelSmall),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _signIn(LibraryReserveModel r) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await CampusScope.of(context).api.library.signInSeat(r);
      // 签到后预约状态变了：首页卡片快照一并不用旧的。
      if (mounted) {
        await CampusScope.read(context).dataCache.remove('library.home');
      }
      messenger.showSnackBar(const SnackBar(content: Text('签到成功')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('图书馆座位'),
        actions: [
          TextButton(
            onPressed: _loading ? null : _openSeatMap,
            child: const Text('自主选座'),
          ),
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
              children: [
                if (_index?.config != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      '开放 ${_index!.config!.monStartTime} - ${_index!.config!.monEndTime}'
                      ' · 可提前 ${_index!.config!.reserveBeforeDay} 天',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const SeatHistoryPage(),
                          ),
                        ),
                        icon: const Icon(Icons.history_rounded, size: 18),
                        label: const Text('预约历史'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const BorrowingRecordsPage(),
                          ),
                        ),
                        icon: const Icon(Icons.menu_book_outlined, size: 18),
                        label: const Text('借阅记录'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_error != null) _ErrorBox(message: humanize(_error!)),
                if ((_index?.activeReservation) != null)
                  _ActiveCard(
                    reserve: _index!.activeReservation!,
                    onCancel: () => _cancel(_index!.activeReservation!),
                    onSignIn: () => _signIn(_index!.activeReservation!),
                  ),
                const SizedBox(height: 18),
                Text('快速预约', style: theme.textTheme.titleMedium),
                const SizedBox(height: 10),
                _DayChips(
                  value: _day,
                  onChanged: (d) => setState(() {
                    _day = d;
                    _matched = null;
                  }),
                ),
                const SizedBox(height: 10),
                _buildTimeSlider(context),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _match,
                    child: Text(_busy ? '正在找座位…' : '找一个空座'),
                  ),
                ),
                if (_matched != null) ...[
                  const SizedBox(height: 16),
                  _MatchedCard(seat: _matched!, onConfirm: _submit),
                ],
                const SizedBox(height: 24),
                Text(
                  '需要先在图书馆座位系统里绑定学号；到场后记得签到，超时会记违规。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
    );
  }
}

class _DayChips extends StatelessWidget {
  const _DayChips({required this.value, required this.onChanged});

  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Row(
      children: List.generate(3, (i) {
        final d = now.add(Duration(days: i));
        final same = d.year == value.year &&
            d.month == value.month &&
            d.day == value.day;
        final label = i == 0 ? '今天' : (i == 1 ? '明天' : '后天');
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text('$label ${d.month}/${d.day}'),
            selected: same,
            onSelected: (_) => onChanged(d),
          ),
        );
      }),
    );
  }
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard({
    required this.reserve,
    required this.onCancel,
    required this.onSignIn,
  });

  final LibraryReserveModel reserve;
  final VoidCallback onCancel;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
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
              Text('当前预约', style: theme.textTheme.labelSmall),
              const Spacer(),
              Text(reserve.today, style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${reserve.thirdLevelName} · ${reserve.seatNum} 号座',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '${reserve.startTime.hour.toString().padLeft(2, '0')}:'
            '${reserve.startTime.minute.toString().padLeft(2, '0')}'
            ' - '
            '${reserve.endTime.hour.toString().padLeft(2, '0')}:'
            '${reserve.endTime.minute.toString().padLeft(2, '0')}',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(onPressed: onSignIn, child: const Text('签到')),
              OutlinedButton(onPressed: onCancel, child: const Text('取消预约')),
              TextButton.icon(
                onPressed: () => addCampusTodo(
                  context,
                  title:
                      '图书馆座位：${reserve.thirdLevelName.isNotEmpty ? reserve.thirdLevelName : reserve.firstLevelName} ${reserve.seatNum}号座',
                  note: reserve.fullRoomName,
                  due: reserve.startTime,
                  source: 'library_seat',
                  sourceId: '${reserve.id}',
                  remindMinutes: 30,
                ),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('加入待办'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MatchedCard extends StatelessWidget {
  const _MatchedCard({required this.seat, required this.onConfirm});

  final LibraryMatchedSeatModel seat;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: Pal.ink, width: 1.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('匹配到空座', style: theme.textTheme.labelSmall),
          const SizedBox(height: 8),
          Text(
            '${seat.firstLevelName} · ${seat.secondLevelName} · ${seat.thirdLevelName}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text('${seat.seatNum} 号座', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('${seat.startTime} - ${seat.endTime} · ${seat.duration}',
              style: theme.textTheme.bodyMedium),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onConfirm,
              child: const Text('确认预约'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Pal.accent.withValues(alpha: 0.06),
        border: Border.all(color: Pal.accent.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        message,
        style: TextStyle(color: Pal.accent, fontSize: 13, height: 1.5),
      ),
    );
  }
}
