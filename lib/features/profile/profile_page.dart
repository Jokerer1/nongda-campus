import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_info.dart';
import '../../core/campus_controller.dart';
import '../../core/crash_reporter.dart';
import '../../core/remote_config.dart';
import '../../core/semester_picker.dart';
import '../../core/telemetry.dart';
import '../../core/update_service.dart';
import '../../theme/app_theme.dart';
import '../timetable/timetable_page.dart' show weekMatches;
import 'changelog_page.dart';
import 'feedback_page.dart';
import 'project_intro_page.dart';
import 'update_dialog.dart';

/// 「我的」：极简设置——头像行 + 本学期概览卡 + 两组设置 + 退出登录。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _telemetryEnabled = Telemetry.enabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTelemetryPref());
  }

  Future<void> _loadTelemetryPref() async {
    final store = CampusScope.read(context).store;
    final enabled = await Telemetry.loadEnabled(store);
    await CrashReporter.setReportingEnabled(enabled);
    if (mounted) {
      setState(() => _telemetryEnabled = enabled);
    }
  }

  Future<void> _toggleTelemetry(bool value) async {
    final store = CampusScope.read(context).store;
    setState(() => _telemetryEnabled = value);
    await Telemetry.setEnabled(value, store: store);
    await CrashReporter.setReportingEnabled(value);
  }

  Future<void> _checkUpdate(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final info = await UpdateService.checkForUpdate(manual: true);
    if (!context.mounted) return;
    if (info == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('检查失败，请检查网络后重试')),
      );
      return;
    }
    if (info.hasUpdate) {
      await showUpdateDialog(context, info);
    } else {
      messenger.showSnackBar(const SnackBar(content: Text('已是最新版本')));
    }
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final controller = CampusScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('本机会话会被清除，下次需重新登录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await controller.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = CampusScope.of(context);
    final theme = Theme.of(context);
    final name = controller.realName.isEmpty ? '已登录' : controller.realName;
    final initial = name.isEmpty ? '我' : name.substring(0, 1);

    var weekCount = 0;
    var totalCourses = 0;
    int? weekNo;
    final tt = controller.timetableCache;
    if (tt != null) {
      totalCourses = tt.courses.length;
      final fm = tt.firstWeekMonday;
      if (fm != null) {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final week = today.difference(fm).inDays ~/ 7 + 1;
        weekNo = week;
        weekCount = tt.courses.where((c) => weekMatches(c.weeks, week)).length;
      }
    }

    final idLine = controller.username.isEmpty
        ? '学号未知 · 湖南农业大学'
        : '${controller.username} · 湖南农业大学';

    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Pal.panel,
                  shape: BoxShape.circle,
                  border: Border.all(color: Pal.rule),
                ),
                child: Text(initial, style: displaySerif(size: 22)),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: displaySerif(size: 24)),
                    const SizedBox(height: 3),
                    Text(
                      idLine,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: Pal.inkFaint,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _OverviewCard(
            controller: controller,
            weekCount: weekCount,
            totalCourses: totalCourses,
            weekNo: weekNo,
          ),
          const SizedBox(height: 14),
          _SettingGroup(
            children: [
              _SettingRow(
                icon: Icons.receipt_long_outlined,
                title: '更新日志',
                subtitle: '这一版改了什么',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ChangelogPage(),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: RemoteConfig.instance,
                builder: (context, _) {
                  final latest = UpdateService.latest;
                  final hasNew =
                      RemoteConfig.instance.hasUpdate && latest != null;
                  return _SettingRow(
                    icon: Icons.system_update_alt,
                    title: '检查更新',
                    subtitle: hasNew
                        ? '发现新版本 ${latest.versionName}'
                        : '当前版本 ${AppInfo.versionName}',
                    onTap: () => _checkUpdate(context),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SettingGroup(
            children: [
              _SettingSwitchRow(
                icon: Icons.privacy_tip_outlined,
                title: '匿名统计与崩溃上报',
                subtitle: '默认关闭；开启后仅上报脱敏日志与匿名事件',
                value: _telemetryEnabled,
                onChanged: _toggleTelemetry,
              ),
              _SettingRow(
                icon: Icons.chat_bubble_outline,
                title: '反馈问题',
                subtitle: '遇到问题？告诉我们',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FeedbackPage(page: 'profile'),
                  ),
                ),
              ),
              _SettingRow(
                icon: Icons.info_outline,
                title: '项目介绍',
                subtitle: '个人自用，非官方',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ProjectIntroPage(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Material(
            color: Pal.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Pal.rule),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _confirmLogout(context),
              child: SizedBox(
                height: 44,
                child: Center(
                  child: Text(
                    '退出登录',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      color: Pal.accent,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 本学期概览卡：本周课时 / 本学期课程 / 加权均分 / 总学分。
/// 后两个数来自成绩接口，进页面时后台加载一次。
class _OverviewCard extends StatefulWidget {
  const _OverviewCard({
    required this.controller,
    required this.weekCount,
    required this.totalCourses,
    required this.weekNo,
  });

  final CampusController controller;
  final int weekCount;
  final int totalCourses;
  final int? weekNo;

  @override
  State<_OverviewCard> createState() => _OverviewCardState();
}

class _OverviewCardState extends State<_OverviewCard> {
  String _average = '—';
  String _credits = '—';
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final api = widget.controller.api;
      // 这页是 IndexedStack 常驻的，initState 可能早于登录完成；
      // 不先确保会话，fetchSemesterList 会直接抛，两个数字就一直空着。
      await widget.controller.ensureAuthenticated();
      final picked = await pickScores(
        api.scores,
        currentLabel: widget.controller.semesterLabel,
      );
      if (!mounted) return;
      if (picked == null) {
        setState(() => _failed = true);
        return;
      }
      final scores = picked.scores;
      if (!mounted) return;

      var weighted = 0.0;
      var creditSum = 0.0;
      var totalCredit = 0.0;
      for (final s in scores) {
        final credit = double.tryParse((s.credit ?? '').trim()) ?? 0;
        totalCredit += credit;
        final point = double.tryParse(s.score.trim());
        if (point == null) continue;
        weighted += point * credit;
        creditSum += credit;
      }
      setState(() {
        _average = creditSum > 0
            ? (weighted / creditSum).toStringAsFixed(2)
            : '—';
        _credits = totalCredit == 0
            ? '—'
            : totalCredit.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '')
                .replaceAll(RegExp(r'\.$'), '');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Pal.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Pal.rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '本学期',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: Pal.inkFaint,
                ),
              ),
              if (_failed) ...[
                const SizedBox(width: 8),
                Text(
                  '成绩没取到',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10.5,
                    color: Pal.accent,
                  ),
                ),
              ],
              const Spacer(),
              if (widget.weekNo != null)
                Text(
                  '第 ${widget.weekNo} 周',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10.5,
                    color: Pal.inkFaint,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Metric(value: '${widget.weekCount}', label: '本周课时', first: true),
              _Metric(value: '${widget.totalCourses}', label: '本学期课程'),
              _Metric(value: _average, label: '加权均分'),
              _Metric(value: _credits, label: '总学分'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label, this.first = false});

  final String value;
  final String label;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cell = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: displaySerif(size: 21, letterSpacing: 0.2)),
        const SizedBox(height: 3),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 9.5,
            color: Pal.inkFaint,
          ),
        ),
      ],
    );
    if (first) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.only(left: 0),
          child: cell,
        ),
      );
    }
    return Expanded(
      child: Container(
        padding: const EdgeInsets.only(left: 10),
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: Pal.ruleSoft)),
        ),
        child: cell,
      ),
    );
  }
}

class _SettingGroup extends StatelessWidget {
  const _SettingGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(const Divider(height: 1, color: Pal.ruleSoft, indent: 14, endIndent: 14));
      }
      items.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: Pal.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Pal.rule),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: items),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Pal.ink),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.inkFaint,
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            const Icon(Icons.chevron_right, size: 16, color: Pal.inkFaint),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        child: Row(
          children: [
            Icon(icon, size: 18, color: Pal.ink),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Pal.inkFaint,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}
