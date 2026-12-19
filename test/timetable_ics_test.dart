import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/schedule.dart';
import 'package:nongda/features/timetable/course_colors.dart';
import 'package:nongda/features/timetable/ics_export.dart';
import 'package:nongda/features/timetable/week_utils.dart';
import 'package:nongda_core/nongda_core.dart';

CourseModel _course({
  String id = 'c1',
  String name = '高等数学',
  String teacher = '张三',
  String classroom = '主楼A201',
  String weeks = '1-16(周)',
  int day = 1,
  int start = 1,
  int end = 2,
}) {
  return CourseModel(
    id: id,
    name: name,
    teacher: teacher,
    classroom: classroom,
    weeks: weeks,
    periods: '01-02',
    dayOfWeek: day,
    startPeriod: start,
    endPeriod: end,
  );
}

String _unfold(String ics) => ics.replaceAll('\r\n ', '');

String _two(int n) => n.toString().padLeft(2, '0');

/// 北京时间某天第 N 分钟 -> UTC iCalendar 时间戳。
String _utcStamp(int year, int month, int day, int minuteOfDay) {
  final t = DateTime.utc(year, month, day)
      .add(Duration(minutes: minuteOfDay - 8 * 60));
  return '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}'
      'T${_two(t.hour)}${_two(t.minute)}${_two(t.second)}Z';
}

/// 提取每个 UID 前缀对应的周次列表。
Map<String, List<int>> _weeksByCourse(String ics) {
  final out = <String, List<int>>{};
  final re = RegExp(r'UID:(nongda-[0-9a-f]{8})-w(\d+)@nongda\.timetable');
  for (final m in re.allMatches(_unfold(ics))) {
    out.putIfAbsent(m.group(1)!, () => <int>[]).add(int.parse(m.group(2)!));
  }
  return out;
}

void main() {
  group('weekMatches', () {
    test('区间与多段', () {
      expect(weekMatches('1-16(周)', 1), isTrue);
      expect(weekMatches('1-16(周)', 16), isTrue);
      expect(weekMatches('1-16(周)', 0), isFalse);
      expect(weekMatches('1-16(周)', 17), isFalse);
      expect(weekMatches('1-8,10-16(周)', 8), isTrue);
      expect(weekMatches('1-8,10-16(周)', 9), isFalse);
      expect(weekMatches('1-8，10-16（周）', 10), isTrue);
    });

    test('单双周与指定周', () {
      expect(weekMatches('3-15单周', 3), isTrue);
      expect(weekMatches('3-15单周', 4), isFalse);
      expect(weekMatches('3-15单周', 15), isTrue);
      expect(weekMatches('2-10双周', 2), isTrue);
      expect(weekMatches('2-10双周', 3), isFalse);
      expect(weekMatches('2,4,6(周)', 4), isTrue);
      expect(weekMatches('2,4,6(周)', 5), isFalse);
      expect(weekMatches('1-16周(单)', 1), isTrue);
      expect(weekMatches('1-16周(单)', 2), isFalse);
      expect(weekMatches('', 7), isTrue);
    });
  });

  group('buildTimetableIcs', () {
    test('头部、换行、每周展开、UID 与北京时间换算', () {
      final ics = buildTimetableIcs(
        courses: [_course()],
        firstWeekMonday: DateTime(2026, 9, 7),
        totalWeeks: 16,
        calendarName: '农大校园课表 · 2026秋',
        calendarKey: 'key-1',
        now: DateTime.utc(2026, 9, 1, 12, 34, 56),
      );

      expect(ics.startsWith('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n'
          'PRODID:-//Nongda Campus//Timetable//CN\r\n'), isTrue);
      expect(ics.endsWith('END:VCALENDAR\r\n'), isTrue);
      expect(ics.contains('X-WR-CALNAME:农大校园课表 · 2026秋\r\n'), isTrue);
      expect(ics.contains('X-WR-TIMEZONE:Asia/Shanghai\r\n'), isTrue);
      expect(ics.contains('X-WR-KEY:key-1\r\n'), isTrue);
      expect(ics.contains('DTSTAMP:20260901T123456Z\r\n'), isTrue);
      expect('BEGIN:VEVENT'.allMatches(ics).length, 16);
      expect('END:VEVENT'.allMatches(ics).length, 16);

      // 第 1 周周一第 1-2 节；第 16 周周一 = 2026-12-21。
      expect(
        ics.contains(
          'DTSTART:${_utcStamp(2026, 9, 7, minuteOfPeriod(1))}\r\n'
          'DTEND:${_utcStamp(2026, 9, 7, endMinuteOfPeriod(2))}\r\n',
        ),
        isTrue,
      );
      expect(
        ics.contains('DTSTART:${_utcStamp(2026, 12, 21, minuteOfPeriod(1))}'),
        isTrue,
      );

      // 除 CRLF 外没有裸 \n / \r。
      final stripped = ics.replaceAll('\r\n', '');
      expect(stripped.contains('\n'), isFalse);
      expect(stripped.contains('\r'), isFalse);

      final byCourse = _weeksByCourse(ics);
      expect(byCourse.length, 1);
      expect(byCourse.values.single, List<int>.generate(16, (i) => i + 1));
    });

    test('单双周、指定周按周展开', () {
      final ics = buildTimetableIcs(
        courses: [
          _course(id: 'odd', name: '奇数周课', weeks: '3-9单周'),
          _course(id: 'even', name: '偶数周课', weeks: '2-8双周'),
          _course(id: 'pick', name: '指定周课', weeks: '1,4,12(周)', day: 3),
        ],
        firstWeekMonday: DateTime(2026, 9, 7),
        totalWeeks: 12,
        now: DateTime.utc(2026, 9, 1),
      );

      expect('BEGIN:VEVENT'.allMatches(ics).length, 4 + 4 + 3);
      final groups = _weeksByCourse(ics).values.map((list) {
        list.sort();
        return list.join(',');
      }).toSet();
      expect(groups, {'3,5,7,9', '2,4,6,8', '1,4,12'});
    });

    test('文本转义：逗号、分号、反斜杠、换行', () {
      final ics = buildTimetableIcs(
        courses: [
          _course(
            name: '测试,课程;A\\B\n二行',
            classroom: '主楼A,201;东侧',
          ),
        ],
        firstWeekMonday: DateTime(2026, 9, 7),
        totalWeeks: 2,
        now: DateTime.utc(2026, 9, 1),
      );
      final text = _unfold(ics);
      expect(text.contains('SUMMARY:测试\\,课程\\;A\\\\B\\n二行\r\n'), isTrue);
      expect(text.contains('LOCATION:主楼A\\,201\\;东侧\r\n'), isTrue);
      expect(text.contains('DESCRIPTION:教师：张三\\n周次：1-16(周)\\n节次：第 1-2 节\r\n'), isTrue);
    });

    test('长行按 75 字节折叠且不切断 UTF-8', () {
      final longName = '课' * 80;
      final ics = buildTimetableIcs(
        courses: [_course(name: longName)],
        firstWeekMonday: DateTime(2026, 9, 7),
        totalWeeks: 1,
        now: DateTime.utc(2026, 9, 1),
      );
      for (final line in ics.split('\r\n')) {
        expect(utf8.encode(line).length <= 75, isTrue,
            reason: '物理行超过 75 字节: ${utf8.encode(line).length}');
      }
      expect(ics.contains('\r\n '), isTrue);
      expect(_unfold(ics).contains('SUMMARY:$longName\r\n'), isTrue);
    });
  });

  group('course colors', () {
    test('自定义色生效，未选色回退到默认马卡龙色', () {
      final c = _course();
      final dai = swatchById('dai')!;
      final custom = courseTone(c, 'dai', Brightness.light);
      expect(custom.bg, dai.bg);
      expect(custom.fg, dai.fg);
      expect(custom.bar, dai.bar);

      final fallback = courseTone(c, null, Brightness.light);
      final def = macaronToneFor(c.name);
      expect(fallback.bg, def.bg);
      expect(fallback.fg, def.fg);
      expect(fallback.bar, def.bar);

      // 未知色号等同于未选色。
      final unknown = courseTone(c, 'not-a-color', Brightness.light);
      expect(unknown.bg, def.bg);
    });

    test('CourseColorStore 读写与脏数据过滤', () async {
      final store = InMemoryKeyValueStore();
      final colors = CourseColorStore(store);
      await colors.save({'c1': 'dai', 'c2': 'zhe'});
      expect(await colors.load(), {'c1': 'dai', 'c2': 'zhe'});

      await store.setString(CourseColorStore.storageKey, '{"c1":"nope","c2":"zhe"}');
      expect(await colors.load(), {'c2': 'zhe'});

      await store.setString(CourseColorStore.storageKey, 'not-json');
      expect(await colors.load(), isEmpty);
    });
  });
}
