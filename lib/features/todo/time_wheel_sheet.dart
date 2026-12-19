import 'package:flutter/material.dart';
import 'package:nongda/theme/app_theme.dart';

/// 24 小时制双列滚轮时间选择（没有上午/下午）。
/// 返回选中的 [TimeOfDay]；点取消或返回键返回 null。
Future<TimeOfDay?> showTimeWheelSheet(
  BuildContext context, {
  required int initialHour,
  required int initialMinute,
}) {
  return showModalBottomSheet<TimeOfDay>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _TimeWheelSheet(
      initialHour: initialHour,
      initialMinute: initialMinute,
    ),
  );
}

const double _itemExtent = 46;
const int _visibleItems = 5;

class _TimeWheelSheet extends StatefulWidget {
  const _TimeWheelSheet({
    required this.initialHour,
    required this.initialMinute,
  });

  final int initialHour;
  final int initialMinute;

  @override
  State<_TimeWheelSheet> createState() => _TimeWheelSheetState();
}

class _TimeWheelSheetState extends State<_TimeWheelSheet> {
  late int _hour;
  late int _minute;
  late final FixedExtentScrollController _hourCtrl;
  late final FixedExtentScrollController _minuteCtrl;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialHour.clamp(0, 23);
    // 58 / 59 分四舍五入会得到 60 → %60 变 0，小时不变等于把时间偷偷改掉一小时；
    // 先夹到 0..55 再取最近的 5 分钟档。
    _minute = (widget.initialMinute.clamp(0, 55) / 5).round() * 5;
    _hourCtrl = FixedExtentScrollController(initialItem: _hour);
    _minuteCtrl = FixedExtentScrollController(initialItem: _minute ~/ 5);
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(int hour, int minute) {
    setState(() {
      _hour = hour;
      _minute = minute;
    });
    _hourCtrl.animateToItem(
      hour,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    _minuteCtrl.animateToItem(
      minute ~/ 5,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _wheelItem(String text, bool selected) {
    return Center(
      child: AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 120),
        style: displaySerif(
          size: selected ? 40 : 26,
          weight: selected ? FontWeight.w700 : FontWeight.w600,
          letterSpacing: 0,
          color: selected ? Pal.ink : Pal.inkFaint,
        ),
        child: Text(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final surface = t.colorScheme.surface;
    final presets = <List<int>>[
      [_hour, 0],
      [_hour, 30],
      [(_hour + 1) % 24, 0],
    ];
    final wheelHeight = _itemExtent * _visibleItems;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Pal.inkFaint.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Text('选择时间', style: t.textTheme.titleMedium),
                  const Spacer(),
                  TextButton(
                    key: const Key('time-wheel-done'),
                    onPressed: () => Navigator.of(context)
                        .pop(TimeOfDay(hour: _hour, minute: _minute)),
                    child: Text(
                      '完成',
                      style: TextStyle(
                        color: t.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: wheelHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 26,
                    right: 26,
                    top: _itemExtent * 2,
                    height: _itemExtent,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Pal.paperAlt,
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 96,
                        height: wheelHeight,
                        child: ListWheelScrollView.useDelegate(
                          key: const Key('time-wheel-hour'),
                          controller: _hourCtrl,
                          physics: const FixedExtentScrollPhysics(),
                          itemExtent: _itemExtent,
                          diameterRatio: 1.5,
                          onSelectedItemChanged: (i) =>
                              setState(() => _hour = i),
                          childDelegate: ListWheelChildBuilderDelegate(
                            childCount: 24,
                            builder: (_, i) => _wheelItem(
                              i.toString().padLeft(2, '0'),
                              i == _hour,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          ':',
                          style: displaySerif(
                            size: 42,
                            weight: FontWeight.w700,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 96,
                        height: wheelHeight,
                        child: ListWheelScrollView.useDelegate(
                          key: const Key('time-wheel-minute'),
                          controller: _minuteCtrl,
                          physics: const FixedExtentScrollPhysics(),
                          itemExtent: _itemExtent,
                          diameterRatio: 1.5,
                          onSelectedItemChanged: (i) =>
                              setState(() => _minute = i * 5),
                          childDelegate: ListWheelChildBuilderDelegate(
                            childCount: 12,
                            builder: (_, i) => _wheelItem(
                              (i * 5).toString().padLeft(2, '0'),
                              i == _minute ~/ 5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 44,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              surface,
                              surface.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 44,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              surface,
                              surface.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final p in presets)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: _PresetChip(
                      label:
                          '${p[0].toString().padLeft(2, '0')}:${p[1].toString().padLeft(2, '0')}',
                      onTap: () => _applyPreset(p[0], p[1]),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text('上下滑动两列 · 分钟 5 分钟一档', style: t.textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: t.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: t.colorScheme.outlineVariant),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, color: Pal.inkSoft),
        ),
      ),
    );
  }
}
