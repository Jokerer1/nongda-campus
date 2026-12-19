part of 'notices_page.dart';

// ---------------------------------------------------------------------------
// 分组纸卡：数据与零件
// ---------------------------------------------------------------------------

/// 合并列表里的一条：学习通通知或课程实况提醒。
class _NoticeEntry {
  _NoticeEntry.notice(MessageModel item)
      : notice = item,
        alert = null;

  _NoticeEntry.alert(CourseReminderAlert item)
      : notice = null,
        alert = item;

  final MessageModel? notice;
  final CourseReminderAlert? alert;

  String get source {
    if (alert != null) return '课程提醒';
    final name = notice!.createrName.trim();
    return name.isEmpty ? '学习通通知' : name;
  }

  bool get unread => alert != null ? !alert!.read : !notice!.isRead;

  String get title {
    if (alert != null) {
      final t = alert!.title.trim();
      return t.isEmpty ? '课程提醒' : t;
    }
    final t = notice!.title.trim();
    return t.isEmpty ? '无标题' : t;
  }

  String get preview {
    final raw = alert != null ? alert!.body : notice!.content;
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  DateTime? get at => alert != null ? alert!.at : _parseNoticeTime(notice!.sendTime);
}

class _SourceStyle {
  const _SourceStyle(this.glyph, this.bg, this.fg);

  final String glyph;
  final Color bg;
  final Color fg;
}

_SourceStyle _styleForSource(String source) {
  if (source.contains('教务')) {
    return const _SourceStyle('教', Color(0xFFF3E7E3), Pal.accent);
  }
  if (source.contains('图书')) {
    return const _SourceStyle('图', Color(0xFFDDE9E2), Color(0xFF2F5D4A));
  }
  if (source.contains('学习通') || source.contains('超星')) {
    return const _SourceStyle('星', Color(0xFFE1E8EE), Color(0xFF2C3E50));
  }
  if (source.contains('认证')) {
    return const _SourceStyle('身', Color(0xFFEADFE8), Color(0xFF5A3455));
  }
  if (source.contains('课程')) {
    return const _SourceStyle('铃', Color(0xFFE6EADA), Color(0xFF4A5330));
  }
  final glyph = source.isEmpty ? '知' : source.substring(0, 1);
  return _SourceStyle(glyph, Pal.paperAlt, Pal.inkSoft);
}

/// 来源印章：小方块里的衬线单字。
class _SourceSeal extends StatelessWidget {
  const _SourceSeal({
    required this.style,
    required this.size,
    required this.radius,
    required this.fontSize,
  });

  final _SourceStyle style;
  final double size;
  final double radius;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Text(
        style.glyph,
        style: TextStyle(
          fontFamily: 'serif',
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: style.fg,
          height: 1.1,
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? Pal.ink : Pal.panel,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? Pal.ink : Pal.rule),
          ),
          child: Text(
            '$label${count > 0 ? ' $count' : ''}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? Pal.paper : Pal.inkSoft,
            ),
          ),
        ),
      ),
    );
  }
}

/// 空状态：细线圆环 + 衬线一句话，未读清零时给一个回「全部」的出口。
class _NoticeEmpty extends StatelessWidget {
  const _NoticeEmpty({
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 34),
      child: Column(
        children: [
          Container(
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Pal.rule),
              gradient: const RadialGradient(
                colors: [Colors.white, Color(0xFFFAF8F4)],
                stops: [0, 0.72],
              ),
            ),
            child: const Icon(
              Icons.notifications_none_rounded,
              size: 34,
              color: Color(0xFFBFB8AC),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            title,
            textAlign: TextAlign.center,
            style: displaySerif(size: 22, weight: FontWeight.w600)
                .copyWith(letterSpacing: 0.5),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              height: 1.7,
              color: Pal.inkFaint,
            ),
          ),
          if (actionLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: 22),
              child: OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Pal.rule),
                  foregroundColor: Pal.ink,
                  backgroundColor: Pal.panel,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                child: Text(
                  actionLabel!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 时间分段 / 格式化
// ---------------------------------------------------------------------------

Map<String, dynamic> _noticeToMap(MessageModel m) => {
      'idCode': m.idCode,
      'title': m.title,
      'content': m.content,
      'createrName': m.createrName,
      'sendTime': m.sendTime,
      'isRead': m.isRead,
      'hasRedDot': m.hasRedDot,
    };

MessageModel _noticeFromMap(Map<String, dynamic> j) => MessageModel(
      idCode: (j['idCode'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      content: (j['content'] ?? '').toString(),
      createrName: (j['createrName'] ?? '').toString(),
      sendTime: (j['sendTime'] ?? '').toString(),
      isRead: j['isRead'] == true,
      hasRedDot: j['hasRedDot'] == true,
      countAll: 0,
      countRead: 0,
    );

Map<String, dynamic> _upcomingToMap(CourseReminderItem item) => {
      'courseId': item.courseId,
      'title': item.title,
      'classroom': item.classroom,
      'startAt': item.startAt.toIso8601String(),
      'remindAt': item.remindAt.toIso8601String(),
      'leadMinutes': item.leadMinutes,
    };

CourseReminderItem _upcomingFromMap(Map<String, dynamic> j) {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  return CourseReminderItem(
    courseId: (j['courseId'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    classroom: (j['classroom'] ?? '').toString(),
    startAt: DateTime.tryParse((j['startAt'] ?? '').toString()) ?? epoch,
    remindAt: DateTime.tryParse((j['remindAt'] ?? '').toString()) ?? epoch,
    leadMinutes:
        j['leadMinutes'] is int ? j['leadMinutes'] as int : 15,
  );
}

DateTime? _parseNoticeTime(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final direct = DateTime.tryParse(text.replaceFirst(' ', 'T'));
  if (direct != null) return direct;

  final full = RegExp(
    r'(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?'
    r'(?:[ T]?(\d{1,2})[:：](\d{2}))?',
  ).firstMatch(text);
  if (full != null) {
    return DateTime(
      int.parse(full.group(1)!),
      int.parse(full.group(2)!),
      int.parse(full.group(3)!),
      full.group(4) == null ? 0 : int.parse(full.group(4)!),
      full.group(5) == null ? 0 : int.parse(full.group(5)!),
    );
  }

  final md = RegExp(
    r'^(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?'
    r'(?:[ T]?(\d{1,2})[:：](\d{2}))?',
  ).firstMatch(text);
  if (md != null) {
    final now = DateTime.now();
    return DateTime(
      now.year,
      int.parse(md.group(1)!),
      int.parse(md.group(2)!),
      md.group(3) == null ? 0 : int.parse(md.group(3)!),
      md.group(4) == null ? 0 : int.parse(md.group(4)!),
    );
  }
  return null;
}

String _sectionOf(DateTime? at, DateTime now) {
  if (at == null) return '更早';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return '今天';
  if (diff == 1) return '昨天';
  return '更早';
}

String _formatEntryTime(DateTime? at, String raw, DateTime now) {
  if (at == null) return raw.trim();
  String two(int n) => n.toString().padLeft(2, '0');
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final diff = today.difference(day).inDays;
  if (diff == 0 || diff == 1) return '${two(at.hour)}:${two(at.minute)}';
  if (at.year == now.year) return '${two(at.month)}-${two(at.day)}';
  return '${at.year}-${two(at.month)}-${two(at.day)}';
}

// ---------------------------------------------------------------------------
// 课程提醒 tab 沿用的小部件
// ---------------------------------------------------------------------------

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: Pal.inkSoft,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({required this.item, required this.now});

  final CourseReminderItem item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.alarm, size: 18, color: Pal.inkSoft),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Pal.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${courseReminderWhenText(item.startAt, now)} 上课'
                  '${item.classroom.isEmpty ? '' : ' · ${item.classroom}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.inkSoft,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '提前 ${item.leadMinutes} 分钟 · '
                  '${courseReminderWhenText(item.remindAt, now)} 提醒',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Pal.inkFaint,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.alert, required this.onTap});

  final CourseReminderAlert alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unread = !alert.read;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unread)
              Container(
                width: 3,
                height: 34,
                margin: const EdgeInsets.only(right: 11, top: 2),
                color: Pal.accent,
              )
            else
              const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 15, color: Pal.inkSoft),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          alert.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.4,
                            fontWeight:
                                unread ? FontWeight.w600 : FontWeight.w400,
                            color: unread ? Pal.ink : Pal.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    alert.body,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: unread ? Pal.inkSoft : Pal.inkFaint,
                      height: 1.5,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        '课程实况',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Pal.inkFaint,
                          fontSize: 11,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        courseReminderWhenText(alert.at, DateTime.now()),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Pal.inkFaint,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 通知详情
// ---------------------------------------------------------------------------

class _NoticeDetailPage extends StatelessWidget {
  const _NoticeDetailPage({required this.item});

  final MessageModel item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceName = item.createrName.trim();
    final source = sourceName.isEmpty ? '学习通通知' : sourceName;
    final style = _styleForSource(source);
    final content = item.content.trim();
    final readMinutes = content.isEmpty
        ? 1
        : (content.length / 400).ceil().clamp(1, 60);
    return Scaffold(
      backgroundColor: Pal.paper,
      appBar: AppBar(
        backgroundColor: Pal.paper,
        centerTitle: true,
        title: const Text(
          '通知详情',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: Pal.ink,
            letterSpacing: 0.5,
          ),
        ),
        actions: const [SizedBox(width: 8)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 40),
        children: [
          Row(
            children: [
              _SourceSeal(style: style, size: 20, radius: 6, fontSize: 10),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$source · 官方通知',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.6,
                    color: Pal.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            item.title.trim().isEmpty ? '无标题' : item.title.trim(),
            style: displaySerif(size: 26, weight: FontWeight.w600)
                .copyWith(height: 1.4, letterSpacing: 0.3),
          ),
          const SizedBox(height: 10),
          Text(
            '${item.sendTime} · 阅读约 $readMinutes 分钟',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Pal.inkFaint,
              fontSize: 11,
              letterSpacing: 0.4,
            ),
          ),
          const Divider(height: 30, thickness: 1, color: Pal.rule),
          if (content.isEmpty)
            Text(
              '（无正文）',
              style: theme.textTheme.bodyMedium?.copyWith(color: Pal.inkFaint),
            )
          else
            SelectableText(
              content,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: const Color(0xFF393632),
                fontSize: 13.5,
                height: 1.9,
              ),
            ),
        ],
      ),
    );
  }
}
