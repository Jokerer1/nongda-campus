part of 'home_page.dart';

/// 首页顶部细线公告：暗红小字 + 关闭 ×，不遮挡内容；点击看全文。
class _NoticeStrip extends StatelessWidget {
  const _NoticeStrip({required this.notice});

  final NoticeItem notice;

  void _showFull(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Pal.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: Pal.rule),
        ),
        title: Text('公告', style: displaySerif(size: 20, color: Pal.ink)),
        content: SingleChildScrollView(
          child: Text(
            notice.text,
            style: const TextStyle(fontSize: 14, height: 1.6, color: Pal.ink),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              RemoteConfig.instance.markNoticeRead(notice.id);
            },
            style: TextButton.styleFrom(foregroundColor: Pal.accent),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Pal.rule)),
      ),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _showFull(context),
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  notice.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Pal.accent,
                  ),
                ),
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => RemoteConfig.instance.markNoticeRead(notice.id),
            child: const Padding(
              padding: EdgeInsets.only(left: 10, top: 1, bottom: 2),
              child: Icon(Icons.close, size: 15, color: Pal.inkFaint),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${now.month} 月 ${now.day} 日  ·  周${weekdays[now.weekday - 1]}',
              style: labelCaps(color: Pal.inkFaint, size: 11.5),
            ),
          ),
        ),
        if (name.isNotEmpty)
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Pal.ink,
              borderRadius: BorderRadius.circular(2),
            ),
            child: Text(
              name.substring(0, 1),
              style: const TextStyle(
                color: Pal.paper,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({
    required this.name,
    required this.courseCount,
    required this.sections,
  });

  final String name;
  final int courseCount;

  /// 今天所有课合起来占了多少节（同一天的课可能重叠，这里按各自跨度相加）。
  final int sections;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hour = DateTime.now().hour;
    final salutation = hour < 11 ? '早上好' : (hour < 18 ? '下午好' : '晚上好');

    // 学校一天 10 小节 = 5 大节，1 大节 = 2 小节（上午一大节、二大节…）。
    // 只有 5 个大节全部排满才叫「满课」。
    final blocks = (sections / 2).ceil();
    final String line;
    if (courseCount == 0 || sections == 0) {
      line = '今天没有课';
    } else if (blocks >= 5) {
      line = '今天满课';
    } else {
      line = '今天 $blocks 大节';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(salutation, style: labelCaps(color: Pal.inkFaint, size: 12)),
        const SizedBox(height: 8),
        RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: name.isEmpty ? '同学' : name,
                style: displaySerif(size: 33, color: Pal.ink),
              ),
              TextSpan(
                text: '  $line',
                style: displaySerif(
                  size: 33,
                  color: Pal.accent,
                  weight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        if (courseCount > 0 && sections > 0) ...[
          const SizedBox(height: 8),
          Text(
            '今天共 $sections 节',
            style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkSoft),
          ),
        ],
      ],
    );
  }
}

/// 双余额格：校园卡 / 电费（照明 + 空调）。点哪个进哪个充值页。
class _BalanceRow extends StatelessWidget {
  const _BalanceRow({
    required this.cardBalance,
    required this.electricity,
    required this.electricitySlots,
    required this.bindHint,
    required this.autoBinding,
    required this.onTapCard,
    required this.onTapElectricity,
    required this.onAutoBindElectricity,
  });

  final String? cardBalance;
  final ElectricityBalance? electricity;
  final List<({String label, ElectricityBalance? balance})> electricitySlots;

  /// 上一次一键匹配的失败/部分失败原因，未绑定时留在卡片上，不只靠 SnackBar。
  final String bindHint;
  final bool autoBinding;
  final VoidCallback onTapCard;
  final VoidCallback onTapElectricity;
  final VoidCallback onAutoBindElectricity;

  @override
  Widget build(BuildContext context) {
    final elec = electricity?.balance;
    final extras = [
      for (final slot in electricitySlots.skip(1))
        if (slot.balance?.balance != null)
          '${slot.label} ${slot.balance!.balance}',
    ];
    return Row(
      children: [
        Expanded(
          child: _BalanceCell(
            label: '校园卡',
            value: cardBalance,
            unit: '元',
            hint: '点击充值',
            onTap: onTapCard,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: elec == null
              // 还没绑电表时不显示空数字，直接给两条路：自动或手动。
              ? _BindPromptCard(
                  onAuto: onAutoBindElectricity,
                  onManual: onTapElectricity,
                  busy: autoBinding,
                  hint: bindHint.isEmpty ? null : bindHint,
                )
              : _BalanceCell(
            label: electricitySlots.isEmpty ? '电费' : electricitySlots.first.label,
            value: elec.toString(),
            unit: '元',
            hint: extras.isEmpty ? (electricity?.accname ?? '点击充值') : extras.join(' · '),
            accent: _isLow(elec),
            onTap: onTapElectricity,
          ),
        ),
      ],
    );
  }

  static bool _isLow(Object? balance) {
    final value = double.tryParse(balance?.toString() ?? '');
    return value != null && value < 20;
  }
}

class _BindPromptCard extends StatelessWidget {
  const _BindPromptCard({
    required this.onAuto,
    required this.onManual,
    required this.busy,
    required this.hint,
  });

  final VoidCallback onAuto;
  final VoidCallback onManual;
  final bool busy;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Pal.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('电费', style: labelCaps(color: Pal.inkFaint, size: 11)),
          const SizedBox(height: 8),
          Text(
            '还没绑定电表',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Pal.inkSoft,
                  fontSize: 11.5,
                ),
          ),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              '自动匹配：$hint',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Pal.accent,
                    fontSize: 10.5,
                    height: 1.4,
                  ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MiniButton(
                  text: busy ? '匹配中…' : '一键匹配',
                  filled: true,
                  onTap: busy ? null : onAuto,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MiniButton(
                  text: '手动选择',
                  filled: false,
                  onTap: busy ? null : onManual,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.text,
    required this.filled,
    required this.onTap,
  });

  final String text;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.55 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled ? Pal.ink : Colors.transparent,
            border: Border.all(color: filled ? Pal.ink : Pal.rule),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: filled ? Colors.white : Pal.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _BalanceCell extends StatelessWidget {
  const _BalanceCell({
    required this.label,
    required this.value,
    required this.unit,
    required this.hint,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final String? value;
  final String unit;
  final String hint;
  final VoidCallback onTap;
  final bool accent;

  /// 服务端返回的余额可能是 70.07000000000001 这种浮点尾巴，
  /// 统一收敛到两位小数，避免卡片里出现一长串被截断的数字。
  static String _money(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    final d = double.tryParse(raw.trim());
    if (d == null) return raw;
    final fixed = d.toStringAsFixed(2);
    return fixed.endsWith('.00')
        ? fixed.substring(0, fixed.length - 3)
        : fixed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = _money(value);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Pal.rule),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(label, style: labelCaps(color: Pal.inkFaint, size: 11)),
                const Spacer(),
                Icon(
                  Icons.arrow_outward,
                  size: 13,
                  color: Pal.inkFaint.withValues(alpha: 0.8),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    shown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: displaySerif(
                      size: 26,
                      weight: FontWeight.w500,
                      color: accent ? Pal.accent : Pal.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  unit,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.inkFaint,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: accent ? Pal.accent : Pal.inkFaint,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickGrid extends StatelessWidget {
  const _QuickGrid();

  @override
  Widget build(BuildContext context) {
    final entries = <(IconData, String, Widget Function())>[
      (Icons.qr_code_2, '付款码', () => const CardPage(openCode: true)),
      (Icons.bolt_outlined, '电费', () => const ElectricityPage()),
      (Icons.assessment_outlined, '成绩', () => const ScoresPage()),
      (Icons.event_seat, '座位', () => const LibrarySeatPage()),
    ];
    return Row(
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => entries[i].$3()),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  border: Border.all(color: Pal.rule),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  children: [
                    Icon(entries[i].$1, size: 19, color: Pal.inkSoft),
                    const SizedBox(height: 7),
                    Text(
                      entries[i].$2,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Pal.ink,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 「接下来」：把最近一节课拎成一张卡，看得见几点开始、在哪、还有多久。
/// 借 Things 3 的 Up Next —— 早上打开 App 只想知道这一件事。
/// 首页待办摘要：最多三条，勾一下就完成，右边箭头进完整列表。
class _TodoBrief extends StatelessWidget {
  const _TodoBrief({
    required this.items,
    required this.onToggle,
    required this.onOpen,
  });

  final List<TodoItem> items;
  final void Function(TodoItem) onToggle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hidden = CampusScope.read(context).todoHidden;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Pal.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('待办', style: labelCaps(color: Pal.inkFaint, size: 11)),
              const SizedBox(width: 6),
              InkWell(
                onTap: () => CampusScope.read(context).setTodoHidden(!hidden),
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                  child: Icon(
                    hidden
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                    color: hidden ? Pal.accent : Pal.inkFaint,
                  ),
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onOpen,
                borderRadius: BorderRadius.circular(3),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    children: [
                      Text(
                        '全部',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: Pal.inkSoft,
                        ),
                      ),
                      const Icon(Icons.chevron_right,
                          size: 14, color: Pal.inkFaint),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in items)
            InkWell(
              onTap: () => onToggle(item),
              borderRadius: BorderRadius.circular(3),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.radio_button_unchecked,
                      size: 16,
                      color: Pal.inkFaint,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        hidden ? '••••••' : item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: Pal.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      hidden ? '•••' : item.remainingLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: item.overdue ? Pal.accent : Pal.inkFaint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 学期进度：第几周 / 共几周，一根细进度条。
class _SemesterBar extends StatelessWidget {
  const _SemesterBar({required this.controller});

  final CampusController controller;

  @override
  Widget build(BuildContext context) {
    final result = controller.timetableCache;
    final week = result == null
        ? 1
        : _HomePageState._weekNumber(result.firstWeekMonday, DateTime.now());
    final total = result?.weeksFetched ?? 20;
    final ratio = total <= 0 ? 0.0 : (week / total).clamp(0.0, 1.0);

    return Row(
      children: [
        Text(
          '第 $week / $total 周',
          style: const TextStyle(fontSize: 11, color: Pal.inkSoft),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 3,
              backgroundColor: Pal.rule,
              valueColor: const AlwaysStoppedAnimation<Color>(Pal.accent),
            ),
          ),
        ),
      ],
    );
  }
}

/// 各模块最后一次刷新的相对时间，随时知道屏上的数字有多旧。
class _FreshnessLine extends StatelessWidget {
  const _FreshnessLine({required this.controller});

  final CampusController controller;

  @override
  Widget build(BuildContext context) {
    String rel(DateTime? at) {
      if (at == null) return '未加载';
      final d = DateTime.now().difference(at);
      if (d.inMinutes < 1) return '刚刚';
      if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
      if (d.inHours < 24) return '${d.inHours} 小时前';
      return '${d.inDays} 天前';
    }

    return Text(
      '课表 ${rel(controller.timetableUpdatedAt)} · '
      '余额 ${rel(controller.electricityUpdatedAt)}',
      style: const TextStyle(fontSize: 10.5, color: Pal.inkFaint),
    );
  }
}

class _NextUpCard extends StatelessWidget {
  const _NextUpCard({required this.courses});

  final List<CourseModel> courses;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final minutesNow = now.hour * 60 + now.minute;

    CourseModel? target;
    var live = false;
    for (final c in courses) {
      final start = minuteOfPeriod(c.startPeriod);
      final end = endMinuteOfPeriod(c.endPeriod);
      if (minutesNow < end) {
        target = c;
        live = minutesNow >= start;
        break;
      }
    }

    final theme = Theme.of(context);

    if (target == null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: Pal.paper,
          border: Border.all(color: Pal.rule),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            const Icon(Icons.check_circle_outline,
                size: 18, color: Pal.inkFaint),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                courses.isEmpty ? '今天没有课，好好休息' : '今天的课都上完了',
                style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkSoft),
              ),
            ),
          ],
        ),
      );
    }

    final start = minuteOfPeriod(target.startPeriod);
    final end = endMinuteOfPeriod(target.endPeriod);
    final tone = toneFor(target.name, theme.brightness);

    String hint;
    if (live) {
      hint = '还有 ${end - minutesNow} 分钟';
    } else {
      final gap = start - minutesNow;
      hint = gap >= 60
          ? '${gap ~/ 60} 小时 ${gap % 60} 分后开始'
          : '$gap 分钟后开始';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: live ? Pal.accent : Pal.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                live ? '正在上' : '接下来',
                style: labelCaps(
                  color: live ? Pal.accent : Pal.inkFaint,
                  size: 11,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hint,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: live ? Pal.accent : Pal.inkSoft,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 3,
                height: 34,
                margin: const EdgeInsets.only(top: 2, right: 11),
                color: tone.bar,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      target.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: Pal.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${target.periods} 节 · '
                      '${target.classroom.isEmpty ? '地点待定' : target.classroom} · '
                      '${hhmm(start)} 开始',
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: Pal.inkFaint,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 一周节奏：七根竖条，高度表示当天排了几大节（1 大节 = 2 小节）。
/// 一眼看出哪天满、哪天空，比一排小方块有信息量。
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({required this.controller});

  final CampusController controller;

  @override
  Widget build(BuildContext context) {
    final result = controller.timetableCache;
    // 每天累计的是「小节数」，最后除以 2 得大节数。
    final sections = List<double>.filled(7, 0);
    if (result != null) {
      final week =
          _HomePageState._weekNumber(result.firstWeekMonday, DateTime.now());
      for (final c in result.courses) {
        if (c.dayOfWeek >= 1 && c.dayOfWeek <= 7 && weekMatches(c.weeks, week)) {
          sections[c.dayOfWeek - 1] +=
              (c.endPeriod - c.startPeriod + 1).clamp(0, 20);
        }
      }
    }
    final majors = sections.map((s) => (s / 2).ceil()).toList();
    final maxCount = majors.fold<int>(1, (a, b) => b > a ? b : a);
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    final today = DateTime.now().weekday - 1;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 7; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: Column(
              children: [
                Text(
                  '${majors[i]}',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: i == today ? FontWeight.w700 : FontWeight.w600,
                    color: i == today ? Pal.accent : Pal.ink,
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  height: majors[i] == 0 ? 6 : 10 + 44 * (majors[i] / maxCount),
                  decoration: BoxDecoration(
                    color: i == today
                        ? Pal.accent
                        : (majors[i] == 0 ? Pal.rule : Pal.inkFaint),
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
                const SizedBox(height: 7),
                Text(names[i], style: labelCaps(size: 10, color: Pal.inkFaint)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
