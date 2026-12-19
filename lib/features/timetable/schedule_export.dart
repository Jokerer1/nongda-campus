import 'dart:io';

import 'package:nongda_core/nongda_core.dart';
import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

/// 导出的结果，用来在界面上给反馈。
class ExportOutcome {
  const ExportOutcome({required this.fileName, required this.courseCount, required this.empty});

  final String fileName;
  final int courseCount;
  final bool empty;
}

const _sections = 12;
const _weekNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/// 把课表导成 xlsx 并拉起系统分享面板。
///
/// [courses] 为空时也照样导出——只有表头和说明，文件名带「空」，
/// 这样用户能分清「真没课」和「导出失败」。
Future<ExportOutcome> exportSchedule({
  required List<CourseModel> courses,
  required String studentName,
  required String semesterName,
  required int currentWeek,
  required int totalWeeks,
}) async {
  final excel = Excel.createExcel();
  final gridName = '课表';
  final listName = '课程清单';
  final noteName = '说明';

  final headStyle = CellStyle(
    backgroundColorHex: ExcelColor.fromHexString('#1A5742'),
    fontColorHex: ExcelColor.fromHexString('#FEF9ED'),
    bold: true,
    fontSize: 12,
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
  );
  final weekStyle = CellStyle(
    backgroundColorHex: ExcelColor.fromHexString('#DDE9E0'),
    bold: true,
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
  );
  final bodyStyle = CellStyle(
    fontSize: 10,
    verticalAlign: VerticalAlign.Center,
    textWrapping: TextWrapping.WrapText,
    horizontalAlign: HorizontalAlign.Center,
  );
  final nameStyle = CellStyle(
    fontSize: 10,
    bold: true,
    textWrapping: TextWrapping.WrapText,
    horizontalAlign: HorizontalAlign.Center,
    verticalAlign: VerticalAlign.Center,
  );

  // ---------- Sheet1 课表网格 ----------
  final grid = excel[gridName];
  excel.setDefaultSheet(gridName);

  final title = courses.isEmpty
      ? '$studentName · $semesterName · 本学期课表数据为空'
      : '$studentName · $semesterName · 第 $currentWeek / $totalWeeks 周';
  grid.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
      TextCellValue(title);
  grid.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).cellStyle = CellStyle(
        backgroundColorHex: ExcelColor.fromHexString('#1A5742'),
        fontColorHex: ExcelColor.fromHexString('#FEF9ED'),
        bold: true,
        fontSize: 13,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
      );
  grid.merge(
    CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
    CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 0),
  );

  grid.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value =
      TextCellValue('节次');
  grid.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).cellStyle = headStyle;
  for (var d = 0; d < 7; d++) {
    final c = grid.cell(CellIndex.indexByColumnRow(columnIndex: d + 1, rowIndex: 1));
    c.value = TextCellValue(_weekNames[d]);
    c.cellStyle = headStyle;
  }

  // 先按 (星期, 起始节) 建索引，便于合并跨节课程。
  final byCell = <String, List<CourseModel>>{};
  for (final c in courses) {
    if (c.dayOfWeek < 1 || c.dayOfWeek > 7) continue;
    byCell.putIfAbsent('${c.dayOfWeek}-${c.startPeriod}', () => []).add(c);
  }

  for (var period = 1; period <= _sections; period++) {
    final row = period + 1;
    final label = grid.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row));
    label.value = TextCellValue('第$period节');
    label.cellStyle = weekStyle;

    for (var day = 1; day <= 7; day++) {
      final cell = grid.cell(CellIndex.indexByColumnRow(columnIndex: day, rowIndex: row));
      final hits = byCell['$day-$period'];
      if (hits == null || hits.isEmpty) {
        cell.cellStyle = bodyStyle;
        continue;
      }
      final lines = <String>[];
      for (final c in hits) {
        if (c.name.isNotEmpty) lines.add(c.name);
        final meta = <String>[
          if (c.classroom.isNotEmpty) c.classroom,
          if (c.weeks.isNotEmpty) c.weeks,
        ].join(' · ');
        if (meta.isNotEmpty) lines.add(meta);
      }
      cell.value = TextCellValue(lines.join('\n'));
      cell.cellStyle = hits.first.name.isEmpty ? bodyStyle : nameStyle;

      final span = hits
          .map((c) => c.endPeriod - c.startPeriod)
          .fold<int>(0, (a, b) => a > b ? a : b);
      if (span > 0 && period + span <= _sections) {
        grid.merge(
          CellIndex.indexByColumnRow(columnIndex: day, rowIndex: row),
          CellIndex.indexByColumnRow(columnIndex: day, rowIndex: row + span),
        );
      }
    }
  }

  grid.setColumnWidth(0, 9);
  for (var d = 1; d <= 7; d++) {
    grid.setColumnWidth(d, 20);
  }

  // ---------- Sheet2 课程清单 ----------
  final list = excel[listName];
  const headers = ['课程名', '教师', '教室', '星期', '节次', '周次'];
  for (var i = 0; i < headers.length; i++) {
    final c = list.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0));
    c.value = TextCellValue(headers[i]);
    c.cellStyle = headStyle;
  }
  final sorted = [...courses]
    ..sort((a, b) {
      final d = a.dayOfWeek.compareTo(b.dayOfWeek);
      return d != 0 ? d : a.startPeriod.compareTo(b.startPeriod);
    });
  for (var i = 0; i < sorted.length; i++) {
    final c = sorted[i];
    final row = i + 1;
    final values = <String>[
      c.name,
      c.teacher,
      c.classroom,
      c.dayOfWeek >= 1 && c.dayOfWeek <= 7 ? _weekNames[c.dayOfWeek - 1] : '',
      c.startPeriod == c.endPeriod
          ? '第${c.startPeriod}节'
          : '第${c.startPeriod}-${c.endPeriod}节',
      c.weeks,
    ];
    for (var k = 0; k < values.length; k++) {
      final cell = list.cell(CellIndex.indexByColumnRow(columnIndex: k, rowIndex: row));
      cell.value = TextCellValue(values[k]);
      cell.cellStyle = bodyStyle;
    }
  }
  for (var i = 0; i < headers.length; i++) {
    list.setColumnWidth(i, i == 0 ? 28 : 16);
  }

  // ---------- Sheet3 说明 ----------
  final note = excel[noteName];
  final now = DateTime.now();
  final notes = <String>[
    '导出时间：${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}',
    '数据来源：湖南农业大学移动教务（实时拉取，非本地缓存）',
    '学期：$semesterName　当前第 $currentWeek / $totalWeeks 周',
    courses.isEmpty ? '本次导出时课表数据为空。' : '共 ${courses.length} 门课程。',
    '网格按全学期并集生成：同一格可能出现多门课，换行分隔。',
  ];
  for (var i = 0; i < notes.length; i++) {
    final c = note.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: i));
    c.value = TextCellValue(notes[i]);
  }
  note.setColumnWidth(0, 70);

  final bytes = excel.encode();
  if (bytes == null) {
    throw const CampusException('生成表格失败');
  }

  final dir = await getTemporaryDirectory();
  final semester = semesterName.isEmpty ? '课表' : semesterName;
  final suffix = courses.isEmpty ? '_空' : '';
  final safeName = studentName.isEmpty ? '' : '_$studentName';
  final fileName = '课表_$semester$safeName$suffix.xlsx';
  final file = File('${dir.path}/$fileName');
  await file.writeAsBytes(bytes, flush: true);

  // 拉起系统分享面板。走自己的 MethodChannel，不依赖第三方插件，
  // 免得插件版本和宿主 Kotlin 打架。
  await _shareFile(
    file.path,
    fileName,
    courses.isEmpty ? '$semester 课表（无课程）' : '$semester 课表，共 ${courses.length} 门课',
  );

  return ExportOutcome(
    fileName: fileName,
    courseCount: courses.length,
    empty: courses.isEmpty,
  );
}

String two(int v) => v < 10 ? '0$v' : '$v';

const _shareChannel = MethodChannel('nongda/share');

Future<void> _shareFile(String path, String fileName, String text) async {
  try {
    await _shareChannel.invokeMethod<bool>('shareFile', <String, dynamic>{
      'path': path,
      'mime': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'subject': fileName,
      'text': text,
    });
  } catch (_) {
    // 分享面板拉不起来不算导出失败：文件已经在缓存里，界面会提示文件名。
  }
}
