import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:nongda_core/nongda_core.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/schedule.dart';
import 'week_utils.dart';

const _shareChannel = MethodChannel('nongda/share');

/// 北京时间相对 UTC 的分钟偏移。课表时间按北京时间解释，手工换算成 UTC，
/// 不依赖设备时区，换到别的日历客户端也不会漂。
const _beijingOffsetMinutes = 8 * 60;

class IcsExportOutcome {
  const IcsExportOutcome({
    required this.fileName,
    required this.filePath,
    required this.courseCount,
    required this.eventCount,
    required this.shared,
  });

  final String fileName;
  final String filePath;
  final int courseCount;
  final int eventCount;

  /// 分享面板是否成功拉起；写文件本身成功时即使为 false 也已有可用文件。
  final bool shared;
}

/// 生成标准 VCALENDAR 文本（RFC 5545）。
///
/// 周次处理：按周展开，每门课每一周生成一个独立 VEVENT（单双周、指定周、
/// 多段周次都由 [weekMatches] 判定），不使用 RRULE/EXDATE，简单可靠且
/// 各家日历客户端都能正确导入。
///
/// - 起始日期用 [firstWeekMonday] 的第 1 周周一；第 w 周第 d 天（周一=1）。
/// - 节次起止时间复用 lib/core/schedule.dart 的学校作息表。
/// - 行结束 CRLF；文本转义 \\ ; , 和换行；每行按 75 字节折叠（续行前导空格）。
String buildTimetableIcs({
  required List<CourseModel> courses,
  required DateTime firstWeekMonday,
  required int totalWeeks,
  String calendarName = '农大校园课表',
  String? calendarKey,
  DateTime? now,
}) {
  final stamp = _formatUtc((now ?? DateTime.now()).toUtc());
  final weeks = totalWeeks <= 0 ? 20 : totalWeeks;
  final base = DateTime(firstWeekMonday.year, firstWeekMonday.month, firstWeekMonday.day);
  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Nongda Campus//Timetable//CN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${_escapeText(calendarName)}',
    'X-WR-TIMEZONE:Asia/Shanghai',
    'X-WR-KEY:${_escapeText(calendarKey ?? _defaultCalendarKey(base, weeks))}',
  ];

  for (final course in courses) {
    if (course.dayOfWeek < 1 || course.dayOfWeek > 7) continue;
    if (course.startPeriod < 1 || course.endPeriod < course.startPeriod) continue;
    final key = _courseKey(course);
    final startMin = minuteOfPeriod(course.startPeriod);
    final endMin = endMinuteOfPeriod(course.endPeriod);
    final description = <String>[
      if (course.teacher.trim().isNotEmpty) '教师：${course.teacher.trim()}',
      '周次：${course.weeks.trim().isEmpty ? '每周' : course.weeks.trim()}',
      '节次：第 ${course.startPeriod}-${course.endPeriod} 节',
    ].join('\n');

    for (var w = 1; w <= weeks; w++) {
      if (!weekMatches(course.weeks, w)) continue;
      final day = base.add(Duration(days: (w - 1) * 7 + (course.dayOfWeek - 1)));
      final midnightUtc = DateTime.utc(day.year, day.month, day.day);
      final startUtc = midnightUtc.add(Duration(minutes: startMin - _beijingOffsetMinutes));
      final endUtc = midnightUtc.add(Duration(minutes: endMin - _beijingOffsetMinutes));
      lines.addAll(<String>[
        'BEGIN:VEVENT',
        'UID:$key-w$w@nongda.timetable',
        'DTSTAMP:$stamp',
        'DTSTART:${_formatUtc(startUtc)}',
        'DTEND:${_formatUtc(endUtc)}',
        'SUMMARY:${_escapeText(course.name)}',
        'LOCATION:${_escapeText(course.classroom)}',
        'DESCRIPTION:${_escapeText(description)}',
        'END:VEVENT',
      ]);
    }
  }

  lines.add('END:VCALENDAR');
  return '${lines.map(_foldLine).join('\r\n')}\r\n';
}

/// 生成 ICS 并写入应用文档目录，随后拉起系统分享（mime=text/calendar）。
Future<IcsExportOutcome> exportTimetableIcs({
  required List<CourseModel> courses,
  required DateTime firstWeekMonday,
  required int totalWeeks,
  required String semesterName,
  String calendarName = '农大校园课表',
  DateTime? now,
}) async {
  final ics = buildTimetableIcs(
    courses: courses,
    firstWeekMonday: firstWeekMonday,
    totalWeeks: totalWeeks,
    calendarName: calendarName,
    now: now,
  );
  final dir = await getApplicationDocumentsDirectory();
  final semester = _safeFilePart(semesterName);
  final fileName = '课表_$semester.ics';
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(ics, flush: true, encoding: utf8);

  var shared = false;
  try {
    final ok = await _shareChannel.invokeMethod<bool>('shareFile', <String, dynamic>{
      'path': file.path,
      'mime': 'text/calendar',
      'subject': calendarName,
      'text': '课表日历（ICS），可在系统日历或 Outlook 等客户端中导入。',
    });
    shared = ok ?? false;
  } catch (_) {
    shared = false;
  }

  return IcsExportOutcome(
    fileName: fileName,
    filePath: file.path,
    courseCount: courses.length,
    eventCount: 'BEGIN:VEVENT'.allMatches(ics).length,
    shared: shared,
  );
}

String _safeFilePart(String input) {
  final cleaned = input
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (cleaned.isEmpty) return '当前学期';
  return cleaned.length > 40 ? cleaned.substring(0, 40).trim() : cleaned;
}

String _formatUtc(DateTime utc) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
      'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

String _escapeText(String input) {
  final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return normalized
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(',', '\\,')
      .replaceAll('\n', '\\n');
}

/// FNV-1a 32 位哈希，稳定且不依赖运行环境。
String _fnv1aHex(String input) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

String _courseKey(CourseModel course) {
  final raw = [
    course.id,
    course.name,
    course.teacher,
    course.classroom,
    course.dayOfWeek,
    course.startPeriod,
    course.endPeriod,
  ].join('|');
  return 'nongda-${_fnv1aHex(raw)}';
}

String _defaultCalendarKey(DateTime base, int weeks) {
  final raw = 'timetable|${base.year}-${base.month}-${base.day}|$weeks';
  return _fnv1aHex(raw);
}

/// RFC 5545 行折叠：首个物理行 ≤75 字节，续行前导空格且整行 ≤75 字节；
/// 只在 UTF-8 字符边界处折行。
String _foldLine(String line) {
  if (utf8.encode(line).length <= 75) return line;
  final out = StringBuffer();
  final current = StringBuffer();
  var currentBytes = 0;
  var first = true;

  void flush() {
    if (current.isEmpty) return;
    if (!first) out.write('\r\n ');
    out.write(current);
    current.clear();
    currentBytes = 0;
    first = false;
  }

  for (final rune in line.runes) {
    final ch = String.fromCharCode(rune);
    final len = utf8.encode(ch).length;
    final limit = first ? 75 : 74;
    if (currentBytes > 0 && currentBytes + len > limit) flush();
    current.write(ch);
    currentBytes += len;
  }
  flush();
  return out.toString();
}
