import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../theme/app_theme.dart';

/// 自主选座：拿阅览室座位图 + 实时占用，自己点座位。
class SeatMapPage extends StatefulWidget {
  const SeatMapPage({super.key});

  @override
  State<SeatMapPage> createState() => _SeatMapPageState();
}

class _SeatMapPageState extends State<SeatMapPage> {
  List<LibraryRoomModel> _rooms = const [];
  LibraryRoomModel? _room;
  LibrarySeatGridData? _grid;
  Set<String> _used = const {};

  String _day = '';
  int _dayIndex = 0;
  late List<String> _days;
  String _start = '08:00';
  String _end = '22:00';
  String? _picked;

  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_day.isEmpty) {
      final now = DateTime.now();
      final tomorrow = now.add(const Duration(days: 1));
      _days = [
        '${now.year}-${_two(now.month)}-${_two(now.day)}',
        '${tomorrow.year}-${_two(tomorrow.month)}-${_two(tomorrow.day)}',
      ];
      _day = _days.first;
      _boot();
    }
  }

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  Future<void> _switchDay(int index) async {
    if (index == _dayIndex || index < 0 || index >= _days.length) return;
    setState(() {
      _dayIndex = index;
      _day = _days[index];
      _picked = null;
    });
    await _boot();
  }

  Future<void> _boot() async {
    final api = CampusScope.of(context).api;
    try {
      final index = await api.library.fetchIndexData();
      final cfg = index.config;
      if (cfg != null) {
        if (cfg.monStartTime.isNotEmpty) _start = cfg.monStartTime;
        if (cfg.monEndTime.isNotEmpty) _end = cfg.monEndTime;
      }
      final rooms = await api.library.fetchRoomList(day: _day);
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _loading = false;
        _error = rooms.isEmpty ? '这一天没有可预约的阅览室' : null;
      });
      if (rooms.isNotEmpty) await _openRoom(rooms.first);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = humanize(e);
      });
    }
  }

  Future<void> _openRoom(LibraryRoomModel room) async {
    setState(() {
      _room = room;
      _grid = null;
      _picked = null;
      _error = null;
    });
    final api = CampusScope.of(context).api;
    try {
      final grid = await api.library.fetchSeatGrid(roomId: room.id);
      final used = await api.library.fetchUsedSeats(
        roomId: room.id,
        startTime: _start,
        endTime: _end,
        day: _day,
      );
      if (!mounted) return;
      setState(() {
        _grid = grid;
        _used = used;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = humanize(e));
    }
  }

  Future<void> _submit() async {
    final room = _room;
    final seat = _picked;
    if (room == null || seat == null) return;
    setState(() => _submitting = true);
    final api = CampusScope.of(context).api;
    try {
      await api.library.submitReservation(
        roomId: room.id,
        seatNum: seat,
        day: _day,
        startTime: _start,
        endTime: _end,
      );
      if (!mounted) return;
      // 预约成功：首页「近期预约记录」快照失效。
      await CampusScope.read(context).dataCache.remove('library.home');
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = humanize(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('自主选座')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _Header(
              days: _days,
              dayIndex: _dayIndex,
              start: _start,
              end: _end,
              room: _room,
              rooms: _rooms,
              onDay: _switchDay,
              onRoom: _openRoom,
            ),
            const Divider(height: 1),
            Expanded(child: _body(theme)),
            if (_picked != null) _confirmBar(theme),
          ],
        ),
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkSoft),
          ),
        ),
      );
    }
    final grid = _grid;
    if (grid == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _legendRow(theme, grid),
        Expanded(
          child: _SeatGrid(
            grid: grid,
            used: _used,
            picked: _picked,
            onPick: (seat) => setState(() => _picked = seat),
          ),
        ),
      ],
    );
  }

  Widget _legendRow(ThemeData theme, LibrarySeatGridData grid) {
    final free = grid.seats.length - _used.length;
    Widget dot(Color fill, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                color: fill,
                border: Border.all(color: Pal.rule),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 5),
            Text(label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Pal.inkSoft,
                  fontSize: 11,
                )),
          ],
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Row(
        children: [
          dot(Colors.white, '可选'),
          const SizedBox(width: 14),
          dot(const Color(0xFFE8E4DB), '已占'),
          const SizedBox(width: 14),
          dot(Pal.accent, '选中'),
          const Spacer(),
          Text(
            '空 $free / ${grid.seats.length}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Pal.inkSoft,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _confirmBar(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      decoration: const BoxDecoration(
        color: Pal.paper,
        border: Border(top: BorderSide(color: Pal.rule)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '座位 $_picked · $_start–$_end',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          SizedBox(
            width: 132,
            height: 46,
            child: FilledButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('确认预约'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.days,
    required this.dayIndex,
    required this.start,
    required this.end,
    required this.room,
    required this.rooms,
    required this.onDay,
    required this.onRoom,
  });

  final List<String> days;
  final int dayIndex;
  final String start;
  final String end;
  final LibraryRoomModel? room;
  final List<LibraryRoomModel> rooms;
  final ValueChanged<int> onDay;
  final ValueChanged<LibraryRoomModel> onRoom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: Pal.paper,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < days.length; i++) ...[
                GestureDetector(
                  onTap: () => onDay(i),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: i == dayIndex ? Pal.ink : Colors.transparent,
                      border: Border.all(
                        color: i == dayIndex ? Pal.ink : Pal.rule,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      i == 0 ? '今天' : '明天',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: i == dayIndex ? Colors.white : Pal.inkSoft,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              Text(
                '$start–$end',
                style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: rooms.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final r = rooms[i];
                final active = r.id == room?.id;
                return GestureDetector(
                  onTap: () => onRoom(r),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? Pal.ink : Pal.paper,
                      border: Border.all(
                        color: active ? Pal.ink : Pal.rule,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      r.displayName.isEmpty ? '阅览室 ${r.id}' : r.displayName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: active ? Colors.white : Pal.inkSoft,
                        fontSize: 12,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SeatGrid extends StatelessWidget {
  const _SeatGrid({
    required this.grid,
    required this.used,
    required this.picked,
    required this.onPick,
  });

  final LibrarySeatGridData grid;
  final Set<String> used;
  final String? picked;
  final ValueChanged<String> onPick;

  static const _cell = 34.0;
  static const _pad = 16.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (grid.seats.isEmpty) {
      return Center(
        child: Text(
          '这个阅览室没有座位图',
          style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkSoft),
        ),
      );
    }
    var maxX = 1;
    var maxY = 1;
    for (final s in grid.seats) {
      if (s.x > maxX) maxX = s.x;
      if (s.y > maxY) maxY = s.y;
    }
    final width = maxX * _cell + _pad * 2;
    final height = maxY * _cell + _pad * 2;

    return InteractiveViewer(
      minScale: 0.6,
      maxScale: 3,
      boundaryMargin: const EdgeInsets.all(80),
      child: SingleChildScrollView(
        child: Center(
          child: SizedBox(
            width: width < 320 ? 320 : width,
            height: height < 300 ? 300 : height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: CustomPaint(
                      painter: _GridPainter(maxX: maxX, maxY: maxY, cell: _cell, pad: _pad),
                    ),
                  ),
                ),
                for (final seat in grid.seats)
                  Positioned(
                    left: _pad + (seat.x - 1) * _cell,
                    top: _pad + (seat.y - 1) * _cell,
                    child: _SeatCell(
                      seatNum: seat.seatNum,
                      occupied: used.contains(seat.seatNum),
                      selected: picked == seat.seatNum,
                      size: _cell - 6,
                      onTap: () {
                        if (used.contains(seat.seatNum)) return;
                        onPick(seat.seatNum);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.maxX,
    required this.maxY,
    required this.cell,
    required this.pad,
  });

  final int maxX;
  final int maxY;
  final double cell;
  final double pad;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Pal.ruleSoft
      ..strokeWidth = 0.5;
    for (var x = 0; x <= maxX; x++) {
      final dx = pad + x * cell;
      canvas.drawLine(Offset(dx, pad), Offset(dx, pad + maxY * cell), paint);
    }
    for (var y = 0; y <= maxY; y++) {
      final dy = pad + y * cell;
      canvas.drawLine(Offset(pad, dy), Offset(pad + maxX * cell, dy), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.maxX != maxX || old.maxY != maxY || old.cell != cell;
}

class _SeatCell extends StatelessWidget {
  const _SeatCell({
    required this.seatNum,
    required this.occupied,
    required this.selected,
    required this.size,
    required this.onTap,
  });

  final String seatNum;
  final bool occupied;
  final bool selected;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Color bg;
    Color fg;
    Color border;
    if (selected) {
      bg = Pal.accent;
      fg = Colors.white;
      border = Pal.accent;
    } else if (occupied) {
      bg = const Color(0xFFE8E4DB);
      fg = Pal.inkFaint;
      border = const Color(0xFFDBD6CA);
    } else {
      bg = Colors.white;
      fg = Pal.ink;
      border = Pal.rule;
    }
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          seatNum,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: theme.textTheme.bodySmall?.copyWith(
            color: fg,
            fontSize: 10,
            height: 1,
          ),
        ),
      ),
    );
  }
}
