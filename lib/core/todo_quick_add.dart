import 'package:flutter/material.dart';
import 'package:nongda/app.dart';

/// 把一条校园事项一键加入待办。
///
/// [source] + [sourceId] 与自动同步使用的去重键保持一致：如果待办里已经
/// 有同来源同 id 的条目（无论是自动汇入还是之前手点加的），直接提示「已在
/// 待办中」，不重复添加。添加成功后立即排原生提醒并让首页待办摘要刷新。
Future<bool> addCampusTodo(
  BuildContext context, {
  required String title,
  required DateTime due,
  String note = '',
  required String source,
  required String sourceId,
  int remindMinutes = 0,
}) async {
  final board = CampusScope.of(context).todoBoard;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (board.findBySource(source, sourceId) != null) {
    messenger?.showSnackBar(
      SnackBar(content: Text('已在待办中：$title')),
    );
    return false;
  }
  // 门面内部：按原去重键 add → 排原生提醒 → bumpTodoRevision。
  final added = await board.addReminder(
    title: title,
    note: note,
    dueAt: due,
    remindMinutes: remindMinutes,
    source: source,
    sourceId: sourceId,
  );
  if (added == null) {
    // 检查后被并发写入同来源同 id：按去重语义提示，不重复添加。
    messenger?.showSnackBar(
      SnackBar(content: Text('已在待办中：$title')),
    );
    return false;
  }
  messenger?.showSnackBar(
    SnackBar(content: Text('已加入待办：$title')),
  );
  return true;
}
