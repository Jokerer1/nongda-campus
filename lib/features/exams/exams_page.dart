import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/todo_quick_add.dart';
import 'package:nongda/core/ui.dart';

/// 考试安排。数据来自超星任务列表 + 每条任务的详情页补充时间地点。
class ExamsPage extends StatefulWidget {
  const ExamsPage({super.key});

  @override
  State<ExamsPage> createState() => _ExamsPageState();
}

class _ExamsPageState extends State<ExamsPage> {
  static const _cacheKey = 'exams';

  List<ExamScheduleModel> _items = const [];
  bool _loading = true;
  Object? _error;
  bool _hasData = false;
  DateTime? _updatedAt;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final token = ++_loadToken;
    final cache = CampusScope.read(context).dataCache;

    // 进入页面先拿上次快照垫上，再请求最新数据。
    if (!_hasData) {
      final cached = await cache.read<List<ExamScheduleModel>>(
        _cacheKey,
        _decodeExams,
      );
      if (!mounted || token != _loadToken) return;
      if (cached != null) {
        setState(() {
          _items = cached.value;
          _updatedAt = cached.at;
          _hasData = true;
          _loading = false;
          _error = null;
        });
      }
    }

    if (!mounted || token != _loadToken) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await CampusScope.read(context).api.exams.fetchExams();
      if (!mounted || token != _loadToken) return;
      setState(() {
        _items = list;
        _updatedAt = DateTime.now();
        _hasData = true;
        _loading = false;
        _error = null;
      });
      unawaited(cache.write(_cacheKey, _encodeExams(list)));
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      if (_hasData) {
        setState(() => _loading = false);
        _showRefreshFailed(e);
      } else {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  void _showRefreshFailed(Object error) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text('刷新失败：${humanize(error)} 当前显示上次数据')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('考试安排'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && !_hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return AsyncErrorView(message: humanize(_error!), onRetry: _load);
    }
    final Widget content;
    if (_items.isEmpty) {
      content = const AsyncEmptyView(text: '暂无待考科目');
    } else {
      final hasHeader = _updatedAt != null;
      content = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: _items.length + (hasHeader ? 1 : 0),
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            if (hasHeader && index == 0) {
              return _UpdatedAt(at: _updatedAt!);
            }
            final exam = _items[hasHeader ? index - 1 : index];
            return _ExamCard(exam: exam);
          },
        ),
      );
    }
    if (_loading) {
      return Column(
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Expanded(child: content),
        ],
      );
    }
    return content;
  }
}

class _UpdatedAt extends StatelessWidget {
  const _UpdatedAt({required this.at});

  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final local = at.toLocal();
    final clock = '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
    return Align(
      alignment: Alignment.centerRight,
      child: Text(
        '更新于 $clock',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 考试列表的轻量快照：只保留卡片会显示的字段。
class _ExamSnapshot {
  const _ExamSnapshot({
    required this.id,
    required this.title,
    required this.courseName,
    required this.time,
    required this.endTime,
    required this.location,
    required this.status,
    required this.remarks,
  });

  factory _ExamSnapshot.fromModel(ExamScheduleModel exam) => _ExamSnapshot(
        id: exam.id,
        title: exam.title,
        courseName: exam.courseName,
        time: exam.time,
        endTime: exam.endTime,
        location: exam.location,
        status: exam.status,
        remarks: exam.remarks,
      );

  factory _ExamSnapshot.fromMap(Map<String, dynamic> map) => _ExamSnapshot(
        id: map['id']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        courseName: map['courseName']?.toString() ?? '',
        time: _parseDate(map['time']),
        endTime: _parseDate(map['endTime']),
        location: map['location']?.toString(),
        status: map['status']?.toString() ?? '',
        remarks: map['remarks']?.toString(),
      );

  final String id;
  final String title;
  final String courseName;
  final DateTime? time;
  final DateTime? endTime;
  final String? location;
  final String status;
  final String? remarks;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'courseName': courseName,
        'time': time?.toIso8601String(),
        'endTime': endTime?.toIso8601String(),
        'location': location,
        'status': status,
        'remarks': remarks,
      };

  ExamScheduleModel toModel() => ExamScheduleModel(
        id: id,
        title: title,
        courseName: courseName,
        time: time,
        endTime: endTime,
        location: location,
        status: status,
        remarks: remarks,
      );
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}

Object _encodeExams(List<ExamScheduleModel> exams) => [
      for (final exam in exams) _ExamSnapshot.fromModel(exam).toJson(),
    ];

List<ExamScheduleModel> _decodeExams(Object? json) {
  final raw = json as List<dynamic>;
  return [
    for (final item in raw)
      _ExamSnapshot.fromMap(Map<String, dynamic>.from(item as Map)).toModel(),
  ];
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.exam});

  final ExamScheduleModel exam;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = exam.time;
    final end = exam.endTime;
    final isSoon = time != null && time.difference(DateTime.now()).inDays <= 7;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSoon
              ? theme.colorScheme.primary.withValues(alpha: 0.35)
              : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  exam.courseName.isEmpty ? exam.title : exam.courseName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (time != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _countdown(time),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _Row(icon: Icons.event_outlined, text: _range(time, end)),
          if ((exam.location ?? '').isNotEmpty)
            _Row(icon: Icons.place_outlined, text: exam.location!),
          if (exam.status.isNotEmpty)
            _Row(icon: Icons.info_outline, text: exam.status),
          if ((exam.remarks ?? '').isNotEmpty)
            _Row(icon: Icons.notes_outlined, text: exam.remarks!),
          if (time != null && time.isAfter(DateTime.now())) ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => addCampusTodo(
                  context,
                  title:
                      '考试：${exam.courseName.isEmpty ? exam.title : exam.courseName}',
                  note: exam.location ?? '',
                  due: time,
                  source: 'exam',
                  sourceId: '${exam.id}-${exam.title}',
                  remindMinutes: 1440,
                ),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('一键待办'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _range(DateTime? start, DateTime? end) {
    if (start == null) return '时间待定';
    final head = '${start.month}月${start.day}日 '
        '${start.hour.toString().padLeft(2, '0')}:'
        '${start.minute.toString().padLeft(2, '0')}';
    if (end == null) return head;
    return '$head - ${end.hour.toString().padLeft(2, '0')}:'
        '${end.minute.toString().padLeft(2, '0')}';
  }

  static String _countdown(DateTime time) {
    final diff = time.difference(DateTime.now());
    if (diff.isNegative) return '已结束';
    if (diff.inDays >= 1) return '${diff.inDays} 天后';
    if (diff.inHours >= 1) return '${diff.inHours} 小时后';
    return '即将开始';
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.outline),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
