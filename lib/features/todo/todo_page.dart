import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/todo_board.dart';
import 'package:nongda/core/todo_store.dart';
import 'package:nongda/theme/app_theme.dart';
import 'todo_sync_page.dart';
import 'time_wheel_sheet.dart';

part 'todo_page_state.dart';
part 'todo_widgets.dart';

/// 固定的「已完成」分组：永远存在，不可删除、不可重命名，不是可移动目标。
const String _doneGroup = '__done__';

/// 待办：手动添加 + 作业/考试自动汇入，支持多级提醒。
class TodoPage extends StatefulWidget {
  const TodoPage({super.key});

  @override
  State<TodoPage> createState() => _TodoPageState();
}
