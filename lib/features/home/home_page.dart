import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/remote_config.dart';
import 'package:nongda/core/schedule.dart';
import 'package:nongda/core/telemetry.dart';
import 'package:nongda/core/todo_store.dart';
import 'package:nongda/core/update_service.dart';
import 'package:nongda/theme/app_theme.dart';

import '../electricity/electricity_page.dart';
import '../scores/scores_page.dart';
import '../library/seat_page.dart';
import '../timetable/timetable_page.dart';
import '../todo/todo_page.dart';
import '../wallet/card_page.dart';

part 'home_page_state.dart';
part 'home_widgets.dart';

/// 首页：一天要看很多次的那一屏。
///
/// 视觉走极简编辑风（白纸、细线、衬线标题、暗红重音），信息组织借用
/// 卡片流——余额格和快捷入口负责「一进来就知道钱够不够、下一节在哪」。
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.onOpenTimetable});

  /// 点首页底部的课表条时切到课表 tab（由 HomeShell 注入）。
  final VoidCallback? onOpenTimetable;

  @override
  State<HomePage> createState() => _HomePageState();
}
