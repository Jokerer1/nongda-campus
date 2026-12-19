import 'dart:convert';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

/// 一条待办。
///
/// 来源有三种：手动添加、作业截止、考试时间。
/// 自动生成的条目用 `source + sourceId` 做去重键，用户改过标题也认得出来。
class TodoItem {
  const TodoItem({
    required this.id,
    required this.title,
    required this.due,
    this.note = '',
    this.remindMinutes = 0,
    this.done = false,
    this.source = 'manual',
    this.sourceId = '',
    this.pinned = false,
    this.group = '',
  });

  final String id;
  final String title;
  final String note;
  final DateTime due;

  /// 提前多少分钟提醒；0 表示不提醒。
  final int remindMinutes;
  final bool done;
  final String source;
  final String sourceId;

  /// 置顶：排在同组最前（只影响排序，不改截止时间）。
  final bool pinned;

  /// 所属分组 id；空串表示未分组。
  final String group;

  bool get reminded => remindMinutes > 0;

  DateTime get remindAt => due.subtract(Duration(minutes: remindMinutes));

  TodoItem copyWith({
    String? title,
    String? note,
    DateTime? due,
    int? remindMinutes,
    bool? done,
    bool? pinned,
    String? group,
  }) {
    return TodoItem(
      id: id,
      title: title ?? this.title,
      note: note ?? this.note,
      due: due ?? this.due,
      remindMinutes: remindMinutes ?? this.remindMinutes,
      done: done ?? this.done,
      source: source,
      sourceId: sourceId,
      pinned: pinned ?? this.pinned,
      group: group ?? this.group,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'note': note,
        'due': due.toIso8601String(),
        'remindMinutes': remindMinutes,
        'done': done,
        'source': source,
        'sourceId': sourceId,
        'pinned': pinned,
        'group': group,
      };

  static TodoItem? fromJson(Map<String, dynamic> json) {
    final dueRaw = json['due']?.toString();
    final due = dueRaw == null ? null : DateTime.tryParse(dueRaw);
    if (due == null) return null;
    return TodoItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      due: due,
      remindMinutes: (json['remindMinutes'] as num?)?.toInt() ?? 0,
      done: json['done'] == true,
      source: json['source']?.toString() ?? 'manual',
      sourceId: json['sourceId']?.toString() ?? '',
      pinned: json['pinned'] == true,
      group: json['group']?.toString() ?? '',
    );
  }

  /// 距今还剩多久，口语化。
  String get remainingLabel {
    final now = DateTime.now();
    final diff = due.difference(now);
    if (diff.isNegative) return '已过期';
    if (diff.inDays >= 1) return '还剩 ${diff.inDays} 天';
    if (diff.inHours >= 1) return '还剩 ${diff.inHours} 小时';
    if (diff.inMinutes >= 1) return '还剩 ${diff.inMinutes} 分钟';
    return '马上到期';
  }

  bool get overdue => DateTime.now().isAfter(due) && !done;
}

/// 一个待办分组（纯本地，手动管理）。
class TodoGroup {
  const TodoGroup({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  static TodoGroup? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return TodoGroup(id: id, name: name);
  }
}

/// 提醒档位。值是"提前多少分钟"。
const todoRemindOptions = <int, String>{
  0: '不提醒',
  2880: '提前 2 天',
  1440: '提前 1 天',
  180: '提前 3 小时',
  60: '提前 1 小时',
  30: '提前 30 分钟',
};

/// 待办仓库：JSON 存在 [KeyValueStore] 里，读写都过一遍磁盘。
class TodoStore {
  TodoStore(this._store);

  static const _key = 'nongda.todo.items';
  static const _groupsKey = 'nongda.todo.groups';

  final KeyValueStore _store;
  List<TodoItem> _items = const [];
  List<TodoGroup> _groups = const [];

  List<TodoItem> get items => _items;
  List<TodoGroup> get groups => _groups;

  /// 未完成的：置顶的排前面，其余按截止时间升序。
  List<TodoItem> get pending {
    final list = _items.where((e) => !e.done).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return a.due.compareTo(b.due);
      });
    return list;
  }

  List<TodoItem> get finished {
    final list = _items.where((e) => e.done).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.due.compareTo(a.due);
      });
    return list;
  }

  Future<void> load() async {
    final raw = await _store.getString(_key);
    if (raw == null || raw.isEmpty) {
      _items = const [];
    } else {
      try {
        final list = jsonDecode(raw);
        if (list is! List) {
          _items = const [];
        } else {
          _items = list
              .whereType<Map>()
              .map((e) => TodoItem.fromJson(Map<String, dynamic>.from(e)))
              .whereType<TodoItem>()
              .toList();
        }
      } catch (_) {
        _items = const [];
      }
    }
    final rawGroups = await _store.getString(_groupsKey);
    if (rawGroups == null || rawGroups.isEmpty) {
      _groups = const [];
    } else {
      try {
        final list = jsonDecode(rawGroups);
        _groups = list is List
            ? list
                .whereType<Map>()
                .map((e) => TodoGroup.fromJson(Map<String, dynamic>.from(e)))
                .whereType<TodoGroup>()
                .toList()
            : const [];
      } catch (_) {
        _groups = const [];
      }
    }
  }

  Future<void> _persist() async {
    final raw = jsonEncode(_items.map((e) => e.toJson()).toList());
    await _store.setString(_key, raw);
  }

  Future<void> _persistGroups() async {
    final raw = jsonEncode(_groups.map((e) => e.toJson()).toList());
    await _store.setString(_groupsKey, raw);
  }

  /// 新建分组；同名分组直接返回已有的。
  Future<TodoGroup> addGroup(String name) async {
    final trimmed = name.trim();
    final existing = _groups.where((g) => g.name == trimmed);
    if (existing.isNotEmpty) return existing.first;
    final group = TodoGroup(
      id: 'g${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
    );
    _groups = [..._groups, group];
    await _persistGroups();
    return group;
  }

  /// 删除分组，组内待办回到「未分组」，不删除条目。
  Future<void> removeGroup(String id) async {
    _groups = _groups.where((g) => g.id != id).toList();
    _items = _items
        .map((e) => e.group == id ? e.copyWith(group: '') : e)
        .toList();
    await _persistGroups();
    await _persist();
  }

  String groupName(String id) {
    if (id.isEmpty) return '未分组';
    for (final g in _groups) {
      if (g.id == id) return g.name;
    }
    return '未分组';
  }

  Future<void> add(TodoItem item) async {
    // 自动来源用 source+sourceId 去重，避免每次同步都塞一条重复的。
    if (item.source != 'manual' && item.sourceId.isNotEmpty) {
      final exists = _items.any(
        (e) => e.source == item.source && e.sourceId == item.sourceId,
      );
      if (exists) return;
    }
    _items = [..._items, item];
    await _persist();
  }

  Future<void> update(TodoItem item) async {
    _items = _items.map((e) => e.id == item.id ? item : e).toList();
    await _persist();
  }

  Future<void> remove(String id) async {
    _items = _items.where((e) => e.id != id).toList();
    await _persist();
  }

  Future<void> clearFinished() async {
    _items = _items.where((e) => !e.done).toList();
    await _persist();
  }
}

/// 生成一个够用的本地唯一 id（不用引入 uuid 包）。
String newTodoId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${DateTime.now().hashCode.abs()}';

/// 把「9月20日 周三 14:00」这类中文时间串尽量解析成 DateTime。
///
/// 学校的作业截止时间格式不统一，解析失败就退化成"今天 23:59"，
/// 至少不会丢条目。
DateTime? parseLooseDateTime(String raw, {DateTime? now}) {
  final base = now ?? DateTime.now();
  final text = raw.replaceAll('：', ':').trim();
  if (text.isEmpty) return null;

  final ymd = RegExp(r'(20\d{2})[-/年.](\d{1,2})[-/月.](\d{1,2})').firstMatch(text);
  final hm = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(text);

  int year = base.year;
  int month = base.month;
  int day = base.day;
  if (ymd != null) {
    year = int.parse(ymd.group(1)!);
    month = int.parse(ymd.group(2)!);
    day = int.parse(ymd.group(3)!);
  } else {
    final md = RegExp(r'(\d{1,2})[-/月](\d{1,2})').firstMatch(text);
    if (md != null) {
      month = int.parse(md.group(1)!);
      day = int.parse(md.group(2)!);
      if (month < base.month) year = base.year + 1;
    }
  }
  final hour = hm == null ? 23 : int.parse(hm.group(1)!);
  final minute = hm == null ? 59 : int.parse(hm.group(2)!);

  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return DateTime(year, month, day, hour.clamp(0, 23), minute.clamp(0, 59));
}

/// 时间显示成「12月10日 周四 14:00」。
String formatTodoDue(DateTime t) {
  const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '${t.month}月${t.day}日 周${weekdays[t.weekday - 1]} $hh:$mm';
}

/// 供 UI 复用的一组小图标。
IconData todoSourceIcon(String source) {
  return switch (source) {
    'homework' => Icons.assignment_outlined,
    'exam' => Icons.event_note_outlined,
    _ => Icons.check_circle_outline,
  };
}
