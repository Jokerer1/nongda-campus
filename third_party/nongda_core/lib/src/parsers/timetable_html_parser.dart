import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../contracts/campus_exception.dart';
import '../contracts/host_ports.dart';
import '../models/course_model.dart';

/// Pure-Dart parser for legacy HTML timetable pages.
class TimetableHtmlParser {
  TimetableHtmlParser._();

  /// Labels used by the legacy 教务系统 timetable cell markup:
  ///
  /// ```html
  /// <div class="kbcontent" id="c-0001-1">
  ///   <font title="教师">王建国</font><br>
  ///   <font title="周次(节次)">1-16(周)[01-02节]</font><br>
  ///   <font title="教室">十教 305</font>
  /// </div>
  /// ```
  ///
  /// Note the teacher label is **教师**, not 老师 -- the page has never emitted
  /// 老师, so a fixture (or a parser change) using 老师 silently yields an empty
  /// teacher on every course.
  static const String teacherLabel = '教师';
  static const String weekPeriodLabel = '周次(节次)';
  static const String classroomLabel = '教室';

  /// Parses an HTML timetable document into a list of [CourseModel]s.
  static List<CourseModel> parseTimetable(
    String htmlContent, {
    CampusLogger? logger,
  }) {
    try {
      final document = html_parser.parse(htmlContent);
      final courses = <CourseModel>[];

      logger?.call(
        CampusLogLevel.debug,
        'HTML content length: ${htmlContent.length}',
      );

      var table = document.querySelector('table#timetable');
      if (table == null) {
        logger?.call(
          CampusLogLevel.warning,
          'Table #timetable not found, trying alternative selectors...',
        );
        table = document.querySelector('table') ??
            document.querySelector('.kbtable') ??
            document.querySelector('[class*="timetable"]');
        if (table == null) {
          throw const UpstreamChangedException('未找到课表表格');
        }
      }

      final rows = table.querySelectorAll('tr');
      for (var rowIndex = 1; rowIndex < rows.length; rowIndex++) {
        final cells = rows[rowIndex].querySelectorAll('td');
        // The first cell of every row is the period label (第1-2节), not a day.
        // Skipping it is what makes Monday map to 1 instead of 2 -- an off-by-one
        // here shifts the entire timetable one weekday forward.
        for (var dayIndex = 1; dayIndex < cells.length; dayIndex++) {
          final dayOfWeek = dayIndex;
          final hiddenDivs = cells[dayIndex].querySelectorAll('div.kbcontent');

          for (final div in hiddenDivs) {
            final courseId = div.id;
            if (courseId.isEmpty) continue;

            final idParts = courseId.split('-');
            if (idParts.length < 3) continue;

            final slot = int.tryParse(idParts.last);
            if (slot == null) continue;

            final courseBlocks = div.innerHtml.split(RegExp(r'-{5,}<br>'));
            for (var blockIndex = 0;
                blockIndex < courseBlocks.length;
                blockIndex++) {
              final blockHtml = courseBlocks[blockIndex].trim();
              if (blockHtml.isEmpty || blockHtml == '&nbsp;') continue;

              final blockId = courseBlocks.length > 1
                  ? '${courseId}_block${blockIndex + 1}'
                  : courseId;

              final tempDiv = dom.Element.html('<div>$blockHtml</div>');
              final courseName = _extractCourseName(tempDiv);
              if (courseName.isEmpty || courseName == '\u00a0') continue;

              final teacher = _extractFontText(tempDiv, teacherLabel);
              final weekPeriodText =
                  _extractFontText(tempDiv, weekPeriodLabel);
              final (weeks, periods) = _parseWeeksAndPeriods(weekPeriodText);
              final classroom = _extractFontText(tempDiv, classroomLabel);
              final (startPeriod, endPeriod) =
                  _calculatePeriods(slot, periods);

              courses.add(CourseModel(
                id: blockId,
                name: courseName,
                teacher: teacher,
                classroom: classroom,
                weeks: weeks,
                periods: periods,
                dayOfWeek: dayOfWeek,
                startPeriod: startPeriod,
                endPeriod: endPeriod,
              ));
            }
          }
        }
      }

      return courses;
    } catch (e, st) {
      if (e is CampusException) rethrow;
      throw UpstreamChangedException('课表 HTML 解析失败: $e', null, e, st);
    }
  }

  /// 取课程名：单元格首行的**文本**。
  ///
  /// 旧页面的单元格结构是「课程名先出现，元数据跟在后面」：
  /// ```html
  /// <div id="course1-1-1" class="kbcontent">
  ///   高等数学<br/>
  ///   <font title="教师">张教授</font>
  ///   <font title="周次(节次)">1-16(周)[01-02节]</font>
  ///   <font title="教室">十教N101</font>
  /// </div>
  /// ```
  /// 所以课程名 = 第一个 `<br>` 之前的文本。走 DOM 文本而不是切 `innerHtml`，
  /// 否则课程名会带着 `<font ...>` 标签一起返回。
  static String _extractCourseName(dom.Element div) {
    final buffer = StringBuffer();
    for (final node in div.nodes) {
      if (node is dom.Element) {
        if (node.localName == 'br') break;
        buffer.write(node.text);
      } else if (node is dom.Text) {
        buffer.write(node.text);
      }
    }

    final fromNodes = buffer.toString().trim();
    if (fromNodes.isNotEmpty) return fromNodes;

    // 单元格只写了一行（没有 `<br>`）时退回整段文本。
    return div.text.trim();
  }

  static String _extractFontText(dom.Element div, String title) {
    for (final font in div.querySelectorAll('font')) {
      if (font.attributes['title'] == title) {
        return font.text.trim();
      }
    }
    return '';
  }

  /// 解析 `<font title="周次(节次)">` 的文本，返回 `(周次, 节次)`。
  ///
  /// 页面可能写成 `1-12(周),14-16(周)[01-02节]` —— 周次有多段时，每一段都带
  /// 自己的 `(周)` 后缀。这里必须把**所有**段拼回去，只取第一个匹配会静默丢掉
  /// `14-16` 周，导致后半学期的课在课表上凭空消失。
  static (String, String) _parseWeeksAndPeriods(String text) {
    // `[\d\-]+(?:,[\d\-]+)*` -- a trailing comma must NOT be swallowed, or
    // `1-12(周),14-16(周)` yields "1-12," which re-serializes as "1-12,,14-16".
    final weekMatches =
        RegExp(r'([\d\-]+(?:,[\d\-]+)*)\(周\)').allMatches(text);
    final weekParts = weekMatches
        .map((m) => m.group(1))
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toList();

    final periodMatch =
        RegExp(r'\[(\d+(?:-\d+)?(?:-\d+)*(?:-\d+)*)节\]').firstMatch(text);

    final weeks = weekParts.isEmpty ? '' : '${weekParts.join(',')}(周)';
    final periods = periodMatch != null ? periodMatch.group(1)! : '';
    return (weeks, periods);
  }

  static (int, int) _calculatePeriods(int slot, String periods) {
    if (periods.isNotEmpty) {
      final parts = periods.split('-');
      if (parts.length >= 2) {
        final start = int.tryParse(parts.first) ?? 1;
        final end = int.tryParse(parts.last) ?? 2;
        return (start, end);
      }
    }
    final start = (slot - 1) * 2 + 1;
    return (start, start + 1);
  }
}
