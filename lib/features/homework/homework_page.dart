import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/core/todo_quick_add.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';
import 'homework_detail.dart';

/// 作业 / 任务列表。超星把它叫「作业」，数据来自课程任务接口。
class HomeworkPage extends StatefulWidget {
  const HomeworkPage({super.key});

  @override
  State<HomeworkPage> createState() => _HomeworkPageState();
}

class _HomeworkPageState extends State<HomeworkPage> {
  static const _cacheKey = 'homework';

  List<HomeworkModel> _items = const [];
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
      final cached = await cache.read<List<HomeworkModel>>(
        _cacheKey,
        _decodeHomework,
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
      final controller = CampusScope.read(context);
      final list = await controller.api.homework.fetchHomeworkList(
        studentId: controller.username,
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _items = list;
        _updatedAt = DateTime.now();
        _hasData = true;
        _loading = false;
        _error = null;
      });
      unawaited(cache.write(_cacheKey, _encodeHomework(list)));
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
        title: const Text('作业'),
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
      content = const AsyncEmptyView(
        text: '没有待完成的作业',
        icon: Icons.assignment_turned_in_outlined,
      );
    } else {
      final pending = _items.where(_isPending).toList();
      final others = _items.where((e) => !_isPending(e)).toList();
      content = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (_updatedAt != null) _UpdatedAt(at: _updatedAt!),
            if (pending.isNotEmpty) ...[
              _SectionLabel(text: '待完成 · ${pending.length}'),
              for (final item in pending) _HomeworkCard(item: item),
            ],
            if (others.isNotEmpty) ...[
              _SectionLabel(text: '已完成 · ${others.length}'),
              for (final item in others) _HomeworkCard(item: item),
            ],
          ],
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

  static bool _isPending(HomeworkModel item) =>
      item.status == HomeworkStatus.pending;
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

/// 作业列表的轻量快照：只保留卡片与详情会显示的字段。
class _HomeworkSnapshot {
  const _HomeworkSnapshot({
    required this.id,
    required this.courseName,
    required this.title,
    required this.endTime,
    required this.status,
    required this.remarks,
    required this.isManual,
  });

  factory _HomeworkSnapshot.fromModel(HomeworkModel item) => _HomeworkSnapshot(
        id: item.id,
        courseName: item.courseName,
        title: item.title,
        endTime: item.endTime,
        status: item.status,
        remarks: item.remarks,
        isManual: item.isManual,
      );

  factory _HomeworkSnapshot.fromMap(Map<String, dynamic> map) => _HomeworkSnapshot(
        id: map['id']?.toString() ?? '',
        courseName: map['courseName']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        endTime: _parseDate(map['endTime']),
        status: _parseHomeworkStatus(map['status']),
        remarks: map['remarks']?.toString() ?? '',
        isManual: map['isManual'] == true,
      );

  final String id;
  final String courseName;
  final String title;
  final DateTime? endTime;
  final HomeworkStatus status;
  final String remarks;
  final bool isManual;

  Map<String, dynamic> toJson() => {
        'id': id,
        'courseName': courseName,
        'title': title,
        'endTime': endTime?.toIso8601String(),
        'status': status.name,
        'remarks': remarks,
        'isManual': isManual,
      };

  HomeworkModel toModel() => HomeworkModel(
        id: id,
        courseName: courseName,
        title: title,
        endTime: endTime,
        status: status,
        studentId: '',
        remarks: remarks,
        isManual: isManual,
      );
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}

HomeworkStatus _parseHomeworkStatus(Object? value) {
  if (value is int) {
    if (value >= 0 && value < HomeworkStatus.values.length) {
      return HomeworkStatus.values[value];
    }
    return HomeworkStatus.pending;
  }
  final name = value?.toString();
  for (final status in HomeworkStatus.values) {
    if (status.name == name) return status;
  }
  return HomeworkStatus.pending;
}

Object _encodeHomework(List<HomeworkModel> items) => [
      for (final item in items) _HomeworkSnapshot.fromModel(item).toJson(),
    ];

List<HomeworkModel> _decodeHomework(Object? json) {
  final raw = json as List<dynamic>;
  return [
    for (final item in raw)
      _HomeworkSnapshot.fromMap(Map<String, dynamic>.from(item as Map)).toModel(),
  ];
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _HomeworkCard extends StatelessWidget {
  const _HomeworkCard({required this.item});

  final HomeworkModel item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = item.status == HomeworkStatus.pending;
    final end = item.endTime;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showHomeworkDetail(context, item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
            child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: pending ? null : theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 14,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  item.courseName,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (end != null)
                Text(
                  '截止 ${end.month}/${end.day} ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _deadlineColor(theme, end, pending),
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (item.remarks.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.remarks,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
          if (pending && end != null) ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => addCampusTodo(
                  context,
                  title: '交作业：${item.title}',
                  note: item.courseName,
                  due: end,
                  source: 'homework',
                  sourceId: item.id.isEmpty ? item.title : item.id,
                  remindMinutes: 1440,
                ),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('一键待办'),
              ),
            ),
          ],
            ],
          ),
        ),
      ),
      ),
    );
  }

  static Color? _deadlineColor(ThemeData theme, DateTime end, bool pending) {
    if (!pending) return theme.colorScheme.outline;
    final left = end.difference(DateTime.now());
    if (left.isNegative) return theme.colorScheme.error;
    if (left.inDays <= 1) return theme.colorScheme.error;
    return theme.colorScheme.primary;
  }
}
