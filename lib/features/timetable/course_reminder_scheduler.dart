import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:nongda_core/nongda_core.dart';

import '../../core/local_cache.dart';
import '../../core/schedule.dart';
import 'week_utils.dart';

/// 课程课前提醒的设置。
class CourseReminderSettings {
  const CourseReminderSettings({
    required this.enabled,
    required this.leadMinutes,
  });

  final bool enabled;
  final int leadMinutes;
}

/// 下一条即将到来的课程提醒（课表本地缓存计算，用于展示）。
class CourseReminderItem {
  const CourseReminderItem({
    required this.courseId,
    required this.title,
    required this.classroom,
    required this.startAt,
    required this.remindAt,
    required this.leadMinutes,
  });

  final String courseId;
  final String title;
  final String classroom;
  final DateTime startAt;
  final DateTime remindAt;
  final int leadMinutes;
}

/// 本地持久化的课程提醒事件（目前是「上课地点变化」）。
class CourseReminderAlert {
  const CourseReminderAlert({
    required this.id,
    required this.title,
    required this.body,
    required this.at,
    required this.read,
  });

  final String id;
  final String title;
  final String body;
  final DateTime at;
  final bool read;

  CourseReminderAlert copyWith({bool? read}) => CourseReminderAlert(
        id: id,
        title: title,
        body: body,
        at: at,
        read: read ?? this.read,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'at': at.toIso8601String(),
        'read': read,
      };

  factory CourseReminderAlert.fromJson(Map<String, dynamic> json) {
    return CourseReminderAlert(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      body: (json['body'] ?? '').toString(),
      at: DateTime.tryParse((json['at'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      read: json['read'] == true,
    );
  }
}

/// 原生侧通知/精确闹钟权限状态。
class CourseReminderStatus {
  const CourseReminderStatus({
    required this.notificationPermission,
    required this.exactAlarm,
  });

  final bool notificationPermission;
  final bool exactAlarm;
}

/// 一次同步的结果。
class CourseReminderSyncResult {
  const CourseReminderSyncResult({
    required this.enabled,
    required this.leadMinutes,
    required this.ruleCount,
    required this.upcoming,
    required this.alertsAdded,
    this.message,
  });

  final bool enabled;
  final int leadMinutes;

  /// 交给原生 AlarmManager 排期的课程规则数。
  final int ruleCount;

  /// 接下来最近的提醒（课表缓存计算，最多 8 条）。
  final List<CourseReminderItem> upcoming;

  /// 本次同步检测到的地点变化条数。
  final int alertsAdded;

  /// 无课表/缺开学日期等说明；正常为 null。
  final String? message;
}

/// 课程实况提醒：用本地课表缓存 + Android AlarmManager 做「课前 N 分钟通知 /
/// 地点变化提醒」。
///
/// - 原生通道 `nongda/course_alarm`，不引入新依赖（notification / 闹钟都在
///   MainActivity.kt 的 CourseAlarm 里用系统 API 实现）。
/// - 课表来源：`LocalCache.readTimetable()`（campus_controller 已落盘的缓存）。
/// - 地点变化：每次同步时对比上次教室快照，变了就本地通知 + 记入提醒事件；
///   检测时机为打开通知页 / 下拉刷新 / 切换提醒开关（没有后台轮询）。
class CourseReminderScheduler {
  CourseReminderScheduler({
    required KeyValueStore store,
    required LocalCache cache,
    MethodChannel? channel,
  })  : _store = store,
        _cache = cache,
        _channel = channel ?? const MethodChannel('nongda/course_alarm');

  static const List<int> leadOptions = [5, 10, 15, 30];
  static const int _defaultLead = 15;
  static const int _maxWeeks = 30;

  static const _kEnabled = 'nongda.courseReminder.enabled';
  static const _kLead = 'nongda.courseReminder.lead';
  static const _kClassrooms = 'nongda.courseReminder.classrooms';
  static const _kAlerts = 'nongda.courseReminder.alerts';
  static const _kLastSync = 'nongda.courseReminder.lastSync';

  final KeyValueStore _store;
  final LocalCache _cache;
  final MethodChannel _channel;

  Future<bool> isEnabled() async => (await _store.getString(_kEnabled)) == '1';

  Future<int> leadMinutes() async {
    final raw = int.tryParse(await _store.getString(_kLead) ?? '');
    return raw != null && leadOptions.contains(raw) ? raw : _defaultLead;
  }

  Future<CourseReminderSettings> readSettings() async {
    return CourseReminderSettings(
      enabled: await isEnabled(),
      leadMinutes: await leadMinutes(),
    );
  }

  Future<void> setEnabled(bool enabled, {TimetableFetchResult? timetable}) async {
    await _store.setString(_kEnabled, enabled ? '1' : '0');
    if (!enabled) {
      try {
        await _channel.invokeMethod<void>('sync', {
          'enabled': false,
          'leadMinutes': await leadMinutes(),
          'rules': <Map<String, dynamic>>[],
        });
      } on MissingPluginException {
        // 非 Android 平台没有原生通道。
      } on PlatformException {
        // 关闭提醒时原生失败也不阻塞 UI。
      }
      return;
    }
    try {
      await _channel.invokeMethod<bool>('requestPermission');
    } on MissingPluginException {
      // 忽略。
    } on PlatformException {
      // 忽略。
    }
    await sync(timetable: timetable);
  }

  Future<CourseReminderSettings> setLeadMinutes(int minutes) async {
    final lead = leadOptions.contains(minutes) ? minutes : _defaultLead;
    await _store.setString(_kLead, '$lead');
    if (await isEnabled()) {
      await sync();
    }
    return readSettings();
  }

  Future<CourseReminderStatus> status() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('status');
      if (raw is Map) {
        return CourseReminderStatus(
          notificationPermission: raw['permission'] == true,
          exactAlarm: raw['exactAlarm'] == true,
        );
      }
    } on MissingPluginException {
      // 忽略。
    } on PlatformException {
      // 忽略。
    }
    return const CourseReminderStatus(
      notificationPermission: false,
      exactAlarm: false,
    );
  }

  Future<bool> requestNotificationPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 用本地课表缓存对齐原生闹钟规则，并检测教室变化。
  ///
  /// 提醒关闭时只清空原生规则，不改动教室快照。
  Future<CourseReminderSyncResult> sync({
    TimetableFetchResult? timetable,
    bool addLocationAlerts = true,
  }) async {
    final enabled = await isEnabled();
    final lead = await leadMinutes();
    final tt = timetable ?? await _cache.readTimetable();

    if (!enabled) {
      await _invokeSync(false, lead, const []);
      return CourseReminderSyncResult(
        enabled: false,
        leadMinutes: lead,
        ruleCount: 0,
        upcoming: const [],
        alertsAdded: 0,
      );
    }

    if (tt == null || tt.courses.isEmpty) {
      await _invokeSync(false, lead, const []);
      return CourseReminderSyncResult(
        enabled: true,
        leadMinutes: lead,
        ruleCount: 0,
        upcoming: const [],
        alertsAdded: 0,
        message: '课表还没有同步，暂时无法生成课前提醒',
      );
    }
    final firstMonday = tt.firstWeekMonday;
    if (firstMonday == null) {
      await _invokeSync(false, lead, const []);
      return CourseReminderSyncResult(
        enabled: true,
        leadMinutes: lead,
        ruleCount: 0,
        upcoming: const [],
        alertsAdded: 0,
        message: '课表缺少开学日期，暂时无法生成课前提醒',
      );
    }

    final monday = DateTime(firstMonday.year, firstMonday.month, firstMonday.day);
    final maxWeek = tt.weeksFetched > 0
        ? tt.weeksFetched.clamp(1, _maxWeeks)
        : 20;
    final sorted = List<CourseModel>.from(tt.courses)
      ..sort((a, b) => a.id.compareTo(b.id));
    final rules = <Map<String, dynamic>>[];
    var index = 0;
    for (final c in sorted) {
      if (c.dayOfWeek < 1 || c.dayOfWeek > 7) continue;
      final weeks = <int>[
        for (var w = 1; w <= maxWeek; w++)
          if (weekMatches(c.weeks, w)) w,
      ];
      if (weeks.isEmpty) continue;
      index++;
      rules.add({
        'id': index,
        'title': c.name,
        'classroom': c.classroom,
        'dayOfWeek': c.dayOfWeek,
        'startMinute': minuteOfPeriod(c.startPeriod),
        'leadMinutes': lead,
        'firstMonday': monday.millisecondsSinceEpoch,
        'weeks': weeks,
      });
    }

    await _invokeSync(true, lead, rules);

    var alertsAdded = 0;
    if (addLocationAlerts) {
      alertsAdded = await _detectLocationChanges(tt, monday, maxWeek);
    }
    await _store.setString(_kLastSync, DateTime.now().toIso8601String());
    final upcoming = _upcomingFrom(tt, monday, maxWeek, lead, 8);

    return CourseReminderSyncResult(
      enabled: true,
      leadMinutes: lead,
      ruleCount: rules.length,
      upcoming: upcoming,
      alertsAdded: alertsAdded,
      message: rules.isEmpty ? '课表里没有可排期的课程' : null,
    );
  }

  Future<void> _invokeSync(
    bool enabled,
    int lead,
    List<Map<String, dynamic>> rules,
  ) async {
    try {
      await _channel.invokeMethod<void>('sync', {
        'enabled': enabled,
        'leadMinutes': lead,
        'rules': rules,
      });
    } on MissingPluginException {
      // 非 Android 平台（如测试环境）没有原生实现。
    } on PlatformException {
      // 原生排期失败由 UI 的权限/状态提示兜底，不让页面崩溃。
    }
  }

  /// 接下来最近的课程提醒（按开始时间升序），由本地课表缓存计算。
  Future<List<CourseReminderItem>> upcoming({int limit = 8}) async {
    final tt = await _cache.readTimetable();
    final lead = await leadMinutes();
    if (tt == null || tt.courses.isEmpty || tt.firstWeekMonday == null) {
      return const [];
    }
    final monday = DateTime(
      tt.firstWeekMonday!.year,
      tt.firstWeekMonday!.month,
      tt.firstWeekMonday!.day,
    );
    final maxWeek = tt.weeksFetched > 0
        ? tt.weeksFetched.clamp(1, _maxWeeks)
        : 20;
    return _upcomingFrom(tt, monday, maxWeek, lead, limit);
  }

  List<CourseReminderItem> _upcomingFrom(
    TimetableFetchResult tt,
    DateTime monday,
    int maxWeek,
    int lead,
    int limit,
  ) {
    final now = DateTime.now();
    final items = <CourseReminderItem>[];
    for (final c in tt.courses) {
      if (c.dayOfWeek < 1 || c.dayOfWeek > 7) continue;
      final startMin = minuteOfPeriod(c.startPeriod);
      for (var w = 1; w <= maxWeek; w++) {
        if (!weekMatches(c.weeks, w)) continue;
        final day = monday.add(Duration(days: (w - 1) * 7 + (c.dayOfWeek - 1)));
        final start = DateTime(
          day.year,
          day.month,
          day.day,
          startMin ~/ 60,
          startMin % 60,
        );
        if (!start.isAfter(now)) continue;
        if (start.difference(now) > const Duration(days: 21)) continue;
        items.add(CourseReminderItem(
          courseId: c.id,
          title: c.name,
          classroom: c.classroom,
          startAt: start,
          remindAt: start.subtract(Duration(minutes: lead)),
          leadMinutes: lead,
        ));
      }
    }
    items.sort((a, b) => a.startAt.compareTo(b.startAt));
    return items.take(limit).toList();
  }

  DateTime? _nextOccurrence(CourseModel c, DateTime monday, int maxWeek) {
    final now = DateTime.now();
    final startMin = minuteOfPeriod(c.startPeriod);
    for (var w = 1; w <= maxWeek; w++) {
      if (!weekMatches(c.weeks, w)) continue;
      final day = monday.add(Duration(days: (w - 1) * 7 + (c.dayOfWeek - 1)));
      final start = DateTime(
        day.year,
        day.month,
        day.day,
        startMin ~/ 60,
        startMin % 60,
      );
      if (start.isAfter(now)) return start;
    }
    return null;
  }

  Future<int> _detectLocationChanges(
    TimetableFetchResult tt,
    DateTime monday,
    int maxWeek,
  ) async {
    Map<String, String> old = {};
    final raw = await _store.getString(_kClassrooms);
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        old = map.map((k, v) => MapEntry(k, (v ?? '').toString()));
      } catch (_) {
        // 损坏的快照忽略，按首次同步处理。
      }
    }
    final current = <String, String>{
      for (final c in tt.courses) c.id: c.classroom,
    };
    final added = <CourseReminderAlert>[];
    if (old.isNotEmpty) {
      final now = DateTime.now();
      for (final c in tt.courses) {
        final before = old[c.id];
        if (before == null) continue;
        final beforeText = before.trim();
        final afterText = c.classroom.trim();
        if (beforeText == afterText) continue;
        final next = _nextOccurrence(c, monday, maxWeek);
        if (next == null) continue;
        if (next.difference(now) > const Duration(days: 7)) continue;
        final when =
            '${_weekdayNames[c.dayOfWeek - 1]} ${hhmm(minuteOfPeriod(c.startPeriod))}';
        added.add(CourseReminderAlert(
          id: 'loc_${c.id}_${now.millisecondsSinceEpoch}',
          title: '上课地点变化',
          body: '${c.name}（$when）教室：'
              '${beforeText.isEmpty ? '未填' : beforeText} → '
              '${afterText.isEmpty ? '未填' : afterText}',
          at: now,
          read: false,
        ));
      }
    }
    await _store.setString(_kClassrooms, jsonEncode(current));
    if (added.isEmpty) return 0;

    final existing = await alerts();
    final merged = <CourseReminderAlert>[...added, ...existing];
    if (merged.length > 30) merged.removeRange(30, merged.length);
    await _store.setString(
      _kAlerts,
      jsonEncode(merged.map((e) => e.toJson()).toList()),
    );
    for (final alert in added) {
      final nid = 10000 + (alert.id.hashCode % 90000).abs();
      try {
        await _channel.invokeMethod<void>('notifyNow', {
          'id': nid,
          'title': alert.title,
          'body': alert.body,
        });
      } on MissingPluginException {
        // 忽略。
      } on PlatformException {
        // 忽略。
      }
    }
    return added.length;
  }

  Future<List<CourseReminderAlert>> alerts() async {
    final raw = await _store.getString(_kAlerts);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => CourseReminderAlert.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> markAlertRead(String id) async {
    final list = await alerts();
    final next = [
      for (final a in list) a.id == id ? a.copyWith(read: true) : a,
    ];
    await _store.setString(
      _kAlerts,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> markAllAlertsRead() async {
    final list = await alerts();
    if (list.isEmpty) return;
    await _store.setString(
      _kAlerts,
      jsonEncode(list.map((e) => e.copyWith(read: true).toJson()).toList()),
    );
  }

  Future<DateTime?> lastSyncAt() async {
    final raw = await _store.getString(_kLastSync);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  static const _weekdayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
}

/// 把提醒时间格式化成友好的相对描述（UI 共用）。
String courseReminderWhenText(DateTime time, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(time.year, time.month, time.day);
  final diffDays = day.difference(today).inDays;
  final dayText = switch (diffDays) {
    0 => '今天',
    1 => '明天',
    _ => '${time.month}月${time.day}日',
  };
  return '$dayText ${hhmm(time.hour * 60 + time.minute)}';
}
