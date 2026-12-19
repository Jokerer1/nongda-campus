import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/theme/app_theme.dart';

import '../timetable/course_reminder_scheduler.dart';

part 'notices_page_state.dart';
part 'notices_widgets.dart';

/// 通知中心：超星消息中心（学习通通知）+ 课程实况（本地课表生成的课前提醒 /
/// 上课地点变化提醒）合并展示，支持 全部 / 未读 / 课程提醒 筛选与未读标记。
///
/// 红点与已读是两件事：点进详情才算已读，也可以只把红点清掉。
///
/// 版式：分组纸卡（参照 iOS 通知中心的分组逻辑）——顶部衬线大标题 + 全部已读，
/// 日期 / 未读数一行，下面是 全部 / 未读 / 课程提醒 胶囊筛选；列表按「今天 /
/// 昨天 / 更早」分段，段内按来源叠卡，多条来源露出一层叠纸边。
class NoticesPage extends StatefulWidget {
  const NoticesPage({super.key});

  @override
  State<NoticesPage> createState() => _NoticesPageState();
}

enum _NoticeFilter { all, unread, course }
