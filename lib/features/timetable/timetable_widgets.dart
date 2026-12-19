part of 'timetable_page.dart';

class _WeekBar extends StatelessWidget {
  const _WeekBar({
    required this.week,
    required this.maxWeek,
    required this.showToday,
    this.onPrev,
    this.onNext,
    this.onToday,
  });

  final int week;
  final int maxWeek;
  final bool showToday;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final VoidCallback? onToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Row(
        children: [
          IconButton(
            onPressed: onPrev,
            icon: const Icon(Icons.chevron_left, color: _ttInk),
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '第 $week 周',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: _ttInk,
            ),
          ),
          IconButton(
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right, color: _ttInk),
            visualDensity: VisualDensity.compact,
          ),
          const Spacer(),
          if (showToday) _TodayPill(label: '回到本周', onTap: onToday),
        ],
      ),
    );
  }
}

/// 「回到本周 / 回到今天」小胶囊：只在看别的周/天时出现。
class _TodayPill extends StatelessWidget {
  const _TodayPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: _ttPillBg,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            height: 1.2,
            fontWeight: FontWeight.w700,
            color: _ttPillInk,
          ),
        ),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.week, required this.dateOf});

  final int week;
  final DateTime? Function(int day) dateOf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime.now();
    return Container(
      padding: const EdgeInsets.only(bottom: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _ttLine)),
      ),
      child: Row(
        children: [
          const SizedBox(width: _gutterWidth),
          for (var day = 1; day <= 7; day++)
            Expanded(
              child: Builder(
                builder: (context) {
                  final date = dateOf(day);
                  final isToday = date != null &&
                      date.year == today.year &&
                      date.month == today.month &&
                      date.day == today.day;
                  return Column(
                    children: [
                      Text(
                        '周${_dayNames[day - 1]}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: isToday ? _ttToday : _ttInk,
                          fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        date == null ? '--' : '${date.month}/${date.day}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: isToday ? _ttToday : _ttMuted,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _PeriodGutter extends StatelessWidget {
  const _PeriodGutter();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var m = 0; m < _sections ~/ 2; m++)
          SizedBox(
            height: _cellHeight * 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${m * 2 + 1}–${m * 2 + 2}',
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: _ttInkSoft,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  hhmm(minuteOfPeriod(m * 2 + 1)),
                  style: const TextStyle(
                    fontSize: 9,
                    height: 1.2,
                    color: _ttMuted,
                  ),
                ),
                Text(
                  hhmm(endMinuteOfPeriod(m * 2 + 2)),
                  style: const TextStyle(
                    fontSize: 9,
                    height: 1.2,
                    color: _ttMuted,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.day,
    required this.courses,
    this.livePeriod = 0,
    this.trackTime = false,
    required this.colorOf,
    required this.onCourseTap,
  });

  final int day;
  final List<CourseModel> courses;

  /// 当前正在上第几小节（0 表示今天已全部结束或非今天）。
  final int livePeriod;

  /// 只有「本周 + 今天」这一列才按时间做状态分级。
  final bool trackTime;

  final String? Function(CourseModel course) colorOf;
  final ValueChanged<CourseModel> onCourseTap;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (trackTime)
          const Positioned.fill(child: ColoredBox(color: _ttTodayBg)),
        for (var i = 0; i < _sections; i++)
          Positioned(
            top: i * _cellHeight,
            left: 0,
            right: 0,
            height: _cellHeight,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: _ttLine),
                  right: BorderSide(color: _ttLine),
                ),
              ),
            ),
          ),
        for (final course in courses)
          Positioned(
            top: (course.startPeriod.clamp(1, _sections) - 1) * _cellHeight + 1.5,
            left: 3,
            right: 3,
            height: ((course.endPeriod.clamp(1, _sections) -
                            course.startPeriod.clamp(1, _sections) +
                            1) *
                        _cellHeight) -
                3,
            child: Builder(
              builder: (context) {
                var status = _ClassStatus.upcoming;
                if (trackTime && livePeriod > 0) {
                  if (course.endPeriod < livePeriod) {
                    status = _ClassStatus.passed;
                  } else if (course.startPeriod <= livePeriod &&
                      course.endPeriod >= livePeriod) {
                    status = _ClassStatus.live;
                  }
                }
                return _CourseBlock(
                  course: course,
                  status: status,
                  colorId: colorOf(course),
                  onTap: () => onCourseTap(course),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// 日视图里的单节课：时间在左，课名与教室在右。
class _DayCard extends StatelessWidget {
  const _DayCard({
    required this.course,
    required this.livePeriod,
    required this.trackTime,
    required this.colorId,
    required this.onTap,
  });

  final CourseModel course;
  final int livePeriod;
  final bool trackTime;
  final String? colorId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = courseTone(course, colorId, theme.brightness);
    final custom = swatchById(colorId) != null;
    var passed = false;
    var live = false;
    if (trackTime && livePeriod > 0) {
      if (course.endPeriod < livePeriod) {
        passed = true;
      } else if (course.startPeriod <= livePeriod &&
          course.endPeriod >= livePeriod) {
        live = true;
      }
    }
    final start = minuteOfPeriod(course.startPeriod);
    final end = endMinuteOfPeriod(course.endPeriod);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
          decoration: BoxDecoration(
            border: Border.all(
              color: live
                  ? _ttToday
                  : custom
                      ? tone.bar.withValues(alpha: 0.45)
                      : _ttLine,
            ),
            borderRadius: BorderRadius.circular(12),
            color: passed
                ? _ttPaper
                : Color.alphaBlend(
                    tone.bg.withValues(alpha: 0.6),
                    Colors.white,
                  ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 46,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _TimetablePageState._hhmm(start),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: passed ? _ttMuted : _ttInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _TimetablePageState._hhmm(end),
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.3,
                        color: _ttMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 3,
                height: 38,
                margin: const EdgeInsets.only(right: 11, top: 1),
                color: passed ? tone.bar.withValues(alpha: 0.35) : tone.bar,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            course.name,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.35,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: passed ? _ttInkSoft : _ttInk,
                            ),
                          ),
                        ),
                        if (live)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: _ttToday,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '正在上',
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.2,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${course.periods} 节 · '
                      '${course.classroom.isEmpty ? '地点待定' : course.classroom}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: _ttMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一节课相对「现在」的位置：上完了、正在上、还没到。
enum _ClassStatus { passed, live, upcoming }

class _CourseBlock extends StatelessWidget {
  const _CourseBlock({
    required this.course,
    this.status = _ClassStatus.upcoming,
    required this.colorId,
    required this.onTap,
  });

  final CourseModel course;
  final _ClassStatus status;
  final String? colorId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = courseTone(course, colorId, theme.brightness);
    final passed = status == _ClassStatus.passed;
    final live = status == _ClassStatus.live;
    final fg = passed ? tone.fg.withValues(alpha: 0.42) : tone.fg;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: passed ? tone.bg.withValues(alpha: 0.45) : tone.bg,
        borderRadius: BorderRadius.circular(11),
        border: live ? Border.all(color: _ttToday, width: 1.4) : null,
        boxShadow: passed
            ? null
            : const [
                BoxShadow(
                  color: Color(0x12785A28),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: Text(
                    course.name,
                    maxLines: 8,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
                if (course.classroom.isNotEmpty)
                  Flexible(
                    child: Text(
                      course.classroom,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 8.5,
                        height: 1.2,
                        color: fg.withValues(alpha: passed ? 0.32 : 0.8),
                      ),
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

/// 课程详情底部面板，周视图与日视图共用；点开课程后可在这里改颜色。
class _CourseDetailSheet extends StatefulWidget {
  const _CourseDetailSheet({
    required this.course,
    required this.colorId,
    required this.onPick,
  });

  final CourseModel course;
  final String? colorId;
  final Future<void> Function(String? swatchId) onPick;

  @override
  State<_CourseDetailSheet> createState() => _CourseDetailSheetState();
}

class _CourseDetailSheetState extends State<_CourseDetailSheet> {
  String? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.colorId;
  }

  void _pick(String? swatchId) {
    if (_selected == swatchId) return;
    setState(() => _selected = swatchId);
    unawaited(widget.onPick(swatchId));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final course = widget.course;
    final preview = courseTone(course, _selected, theme.brightness);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              course.name,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            _DetailRow(icon: Icons.person_outline, text: course.teacher),
            _DetailRow(
              icon: Icons.place_outlined,
              text: course.classroom.isEmpty ? '未安排教室' : course.classroom,
            ),
            _DetailRow(
              icon: Icons.schedule,
              text: '周${_dayNames[course.dayOfWeek.clamp(1, 7) - 1]} '
                  '第 ${course.startPeriod}-${course.endPeriod} 节',
            ),
            _DetailRow(icon: Icons.date_range, text: course.weeks),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 14),
            Text(
              '课程颜色',
              style: theme.textTheme.labelMedium?.copyWith(
                color: Pal.inkSoft,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _ColorDot(
                  label: '默认马卡龙色',
                  swatch: null,
                  selected: _selected == null,
                  onTap: () => _pick(null),
                ),
                for (final s in courseSwatches)
                  _ColorDot(
                    label: s.label,
                    swatch: s,
                    selected: _selected == s.id,
                    onTap: () => _pick(s.id),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 3,
                  height: 16,
                  color: preview.bar,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '仅影响本机课表显示，导出表格与日历（ICS）不受影响。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Pal.inkFaint,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.label,
    required this.swatch,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final CourseSwatch? swatch;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = swatch;
    final bg = s?.bg ?? Pal.paperAlt;
    final fg = s?.fg ?? Pal.inkSoft;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bg,
            border: Border.all(
              color: selected ? Pal.accent : Pal.rule,
              width: selected ? 1.8 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: selected
              ? Icon(Icons.check, size: 16, color: fg)
              : s == null
                  ? Icon(Icons.format_color_reset_outlined,
                      size: 16, color: fg)
                  : Container(
                      width: 4,
                      height: 14,
                      decoration: BoxDecoration(
                        color: s.bar,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text.isEmpty ? '—' : text,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

