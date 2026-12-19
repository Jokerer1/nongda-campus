import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/schedule.dart';
import '../../theme/app_theme.dart';
import 'course_colors.dart';
import 'schedule_export.dart';
import 'week_utils.dart';

export 'week_utils.dart' show weekMatches;

part 'timetable_page_state.dart';
part 'timetable_widgets.dart';

const _sections = 12;
const _cellHeight = 58.0;
const _gutterWidth = 46.0;
const _dayNames = ['一', '二', '三', '四', '五', '六', '日'];

// 柠檬马卡龙配色（2026-12-15 用户选定的课表界面方案 C）。
const _ttPaper = Color(0xFFFFFAF3);
const _ttLine = Color(0xFFF3ECE0);
const _ttInk = Color(0xFF2A2721);
const _ttInkSoft = Color(0xFF6D6558);
const _ttMuted = Color(0xFFB0A89A);
const _ttToday = Color(0xFFC57A4A);
const _ttTodayBg = Color(0xFFFFF9F1);
const _ttPillBg = Color(0xFFFFE4CF);
const _ttPillInk = Color(0xFFB06334);

class TimetablePage extends StatefulWidget {
  const TimetablePage({super.key});

  @override
  State<TimetablePage> createState() => _TimetablePageState();
}
