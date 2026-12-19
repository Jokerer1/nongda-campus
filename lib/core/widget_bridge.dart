import 'dart:convert';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 把「下一节课」和两个余额推给桌面小组件。
///
/// 小组件是原生 RemoteViews，读不到 Dart 状态，所以每次数据刷新后
/// 主动把一份精简 JSON 通过 MethodChannel 递过去。
class WidgetBridge {
  const WidgetBridge._();

  static const _channel = MethodChannel('nongda/widget');

  static Future<void> sync({
    required TimetableFetchResult? timetable,
    required double? cardBalance,
    required double? electricityBalance,
    double? airconBalance,
  }) async {
    if (kIsWeb) return;
    final now = DateTime.now();
    final week = timetable == null ? 0 : _weekNumber(timetable.firstWeekMonday);
    final todays = _todayCourses(timetable);
    final majors =
        todays.map((c) => c.endPeriod - c.startPeriod + 1).fold<int>(0, (a, b) => a + b);

    final payload = <String, String>{
      'today': todays.isEmpty ? '没课' : '$majors 节',
      'nextName': '还没有课表数据',
      'nextMeta': '打开一次 App 就会同步',
      'week': week == 0 ? '课表' : '第 $week 周',
      'weekMeta': timetable == null ? '未同步' : '共 ${timetable.courses.length} 门课',
      'elecLabel': '电费',
      'elecMeta': electricityBalance == null ? '未绑定电表' : '照明',
      'card': cardBalance == null ? '—' : '¥${cardBalance.toStringAsFixed(2)}',
      'electricity':
          electricityBalance == null ? '—' : electricityBalance.toStringAsFixed(2),
      'aircon': airconBalance == null ? '—' : airconBalance.toStringAsFixed(2),
    };

    final next = _nextCourse(timetable);
    if (next != null) {
      payload['nextName'] = next.$1;
      payload['nextMeta'] = next.$2;
    } else if (timetable != null) {
      payload['nextName'] = '今天没有课了';
      payload['nextMeta'] = '${now.month}月${now.day}日 · 第 $week 周';
    }

    try {
      await _channel.invokeMethod<bool>('update', {
        'payload': jsonEncode(payload),
      });
    } on MissingPluginException {
      // 非 Android 或没有注册，静默跳过。
    } on PlatformException {
      // 小组件没添加也不该影响主流程。
    }
  }

  /// 今天要上的课（按节次排序）。
  static List<CourseModel> _todayCourses(TimetableFetchResult? result) {
    if (result == null) return const [];
    final week = _weekNumber(result.firstWeekMonday);
    final weekday = DateTime.now().weekday;
    return result.courses
        .where((c) => c.dayOfWeek == weekday && _matchesWeek(c.weeks, week))
        .toList()
      ..sort((a, b) => a.startPeriod.compareTo(b.startPeriod));
  }

  /// 返回（课程名，时间/地点）——今天的下一节，没有就 null。
  static (String, String)? _nextCourse(TimetableFetchResult? result) {
    if (result == null) return null;
    final todays = _todayCourses(result);
    final currentPeriod = _periodNow();
    for (final c in todays) {
      if (c.endPeriod >= currentPeriod) {
        final place = c.classroom.isEmpty ? '' : ' · ${c.classroom}';
        return (c.name, '第 ${c.periods} 节$place');
      }
    }
    return null;
  }

  static bool _matchesWeek(String weeks, int week) {
    if (weeks.isEmpty) return true;
    final cleaned = weeks.replaceAll(RegExp(r'[（(].*?[)）]'), '');
    for (final part in cleaned.split(',')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      if (t.contains('-')) {
        final seg = t.split('-');
        final a = int.tryParse(seg[0].replaceAll(RegExp(r'\D'), ''));
        final b = int.tryParse(seg[1].replaceAll(RegExp(r'\D'), ''));
        if (a != null && b != null && week >= a && week <= b) return true;
      } else {
        final n = int.tryParse(t.replaceAll(RegExp(r'\D'), ''));
        if (n != null && n == week) return true;
      }
    }
    return false;
  }

  static int _weekNumber(DateTime? firstMonday) {
    if (firstMonday == null) return 1;
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(firstMonday.year, firstMonday.month, firstMonday.day))
        .inDays;
    return (days ~/ 7) + 1;
  }

  /// 粗略把当前时间折算成第几节（上午 8:00 起，每 45 分钟一节 + 课间）。
  static int _periodNow() {
    final now = DateTime.now();
    final minutes = now.hour * 60 + now.minute;
    const starts = [
      8 * 60, 8 * 60 + 55, 10 * 60 + 5, 11 * 60, 14 * 60, 14 * 60 + 55,
      16 * 60 + 5, 17 * 60, 19 * 60, 19 * 60 + 55, 20 * 60 + 50, 21 * 60 + 40,
    ];
    var period = 1;
    for (var i = 0; i < starts.length; i++) {
      if (minutes >= starts[i]) period = i + 1;
    }
    return period;
  }
}
