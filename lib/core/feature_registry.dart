import 'package:flutter/material.dart';
import 'package:nongda/features/classroom/classroom_page.dart';
import 'package:nongda/features/bus/campus_bus_h5_page.dart';
import 'package:nongda/features/dormitory/dormitory_page.dart';
import 'package:nongda/features/dormitory/hot_water_page.dart';
import 'package:nongda/features/electricity/electricity_page.dart';
import 'package:nongda/features/exams/exams_page.dart';
import 'package:nongda/features/finpay/finpay_page.dart';
import 'package:nongda/features/homework/homework_page.dart';
import 'package:nongda/features/library/library_page.dart';
import 'package:nongda/features/notices/notices_page.dart';
import 'package:nongda/features/questionnaire/questionnaire_page.dart';
import 'package:nongda/features/repair/repair_page.dart';
import 'package:nongda/features/sports/sports_page.dart';
import 'package:nongda/features/todo/todo_page.dart';
import 'package:nongda/features/transactions/transactions_page.dart';
import 'package:nongda/features/wallet/card_page.dart';
import 'package:nongda/features/webapp/webapp_page.dart';

/// 功能入口分组。
enum FeatureGroup { study, life }

/// 功能入口表的单条登记项（不可变）。
@immutable
class FeatureEntry {
  const FeatureEntry({
    required this.icon,
    required this.title,
    required this.builder,
    required this.key,
    this.aliases = const <String>[],
    required this.group,
  });

  /// 入口图标。
  final IconData icon;

  /// 中文展示文案。
  final String title;

  /// 点击后构造的目标页面。
  final Widget Function() builder;

  /// 统计/熔断用的 page key（与接口契约/disabledFeatures 对齐）。
  final String key;

  /// 熔断兼容用的别名。
  final List<String> aliases;

  /// 所属分组：学习 / 生活。
  final FeatureGroup group;
}

/// 功能入口注册表：所有入口集中登记于此。
class FeatureRegistry {
  FeatureRegistry._();

  /// 学习分组入口（渲染顺序即原 services_page.dart 顺序）。
  static final List<FeatureEntry> study = List<FeatureEntry>.unmodifiable(
    <FeatureEntry>[
      const FeatureEntry(
        icon: Icons.checklist_outlined,
        title: '待办',
        builder: TodoPage.new,
        key: 'todo',
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.event_note_outlined,
        title: '考试安排',
        builder: ExamsPage.new,
        key: 'exams',
        aliases: ['exam', 'exam_arrange'],
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.assignment_outlined,
        title: '作业',
        builder: HomeworkPage.new,
        key: 'homework',
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.notifications_none_rounded,
        title: '通知',
        builder: NoticesPage.new,
        key: 'notices',
        aliases: ['notice'],
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.quiz_outlined,
        title: '问卷',
        builder: QuestionnairePage.new,
        key: 'questionnaire',
        aliases: ['wenjuan'],
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.meeting_room_outlined,
        title: '空教室',
        builder: ClassroomPage.new,
        key: 'classroom',
        group: FeatureGroup.study,
      ),
      const FeatureEntry(
        icon: Icons.local_library_outlined,
        title: '图书馆',
        builder: LibraryPage.new,
        key: 'library',
        aliases: ['seat', 'library_seat'],
        group: FeatureGroup.study,
      ),
      FeatureEntry(
        icon: Icons.school_outlined,
        title: '学工系统',
        // 站点参数统一在 site_registry.dart 的 SiteConfig('xuegong') 维护。
        builder: () => WebAppPage.site('xuegong'),
        key: 'xuegong',
        aliases: ['xgxt', 'student_affairs'],
        group: FeatureGroup.study,
      ),
      FeatureEntry(
        icon: Icons.rate_review_outlined,
        title: '教学评价',
        // 站点参数/CSS 统一在 site_registry.dart 的 SiteConfig('jxpj') 维护。
        builder: () => WebAppPage.site('jxpj'),
        key: 'jxpj',
        aliases: ['teaching_eval', 'evaluation'],
        group: FeatureGroup.study,
      ),
    ],
  );

  /// 生活分组入口（渲染顺序即原 services_page.dart 顺序）。
  static final List<FeatureEntry> life = List<FeatureEntry>.unmodifiable(
    <FeatureEntry>[
      FeatureEntry(
        icon: Icons.badge_outlined,
        title: '校园卡',
        builder: () => const CardPage(),
        key: 'wallet',
        aliases: ['card'],
        group: FeatureGroup.life,
      ),
      const FeatureEntry(
        icon: Icons.receipt_long_outlined,
        title: '我的账单',
        builder: TransactionsPage.new,
        key: 'transactions',
        aliases: ['bill', 'bills'],
        group: FeatureGroup.life,
      ),
      const FeatureEntry(
        icon: Icons.bolt_outlined,
        title: '电费',
        builder: ElectricityPage.new,
        key: 'electricity',
        group: FeatureGroup.life,
      ),
      const FeatureEntry(
        icon: Icons.hotel_outlined,
        title: '宿舍',
        builder: DormitoryPage.new,
        key: 'dormitory',
        aliases: ['dorm'],
        group: FeatureGroup.life,
      ),
      const FeatureEntry(
        icon: Icons.shower_outlined,
        title: '宿舍热水',
        builder: HotWaterPage.new,
        key: 'hot_water',
        aliases: ['hot_water', 'shower', 'boiler'],
        group: FeatureGroup.life,
      ),
      const FeatureEntry(
        icon: Icons.build_outlined,
        title: '报修',
        builder: RepairPage.new,
        key: 'repair',
        group: FeatureGroup.life,
      ),
      // 智慧湘农的「缴费平台 → 学生网费」不是 SAM：实测是 fin-serv1.hunau.edu.cn
      // 的「缴费大厅」移动端，用超星 OAuth 换来的 JWT 打开 /mobile/#/middle_page，
      // 每次进页面现换一个 token（FinPayPage），不再写死。
      FeatureEntry(
        icon: Icons.wifi_outlined,
        title: '校园网充值',
        builder: () => const FinPayPage(),
        key: 'sam',
        aliases: ['finpay', 'network_recharge'],
        group: FeatureGroup.life,
      ),
      FeatureEntry(
        icon: Icons.sports_basketball_outlined,
        title: '体育馆预约',
        builder: () => const SportsPage(),
        key: 'tiyu',
        aliases: ['gym', 'stadium'],
        group: FeatureGroup.life,
      ),
      FeatureEntry(
        icon: Icons.map_outlined,
        title: '宝宝巴士',
        builder: () => const CampusBusH5Page(),
        key: 'campus_bus',
        aliases: ['bus', 'campus_map', '实时公交', '公交', '校园地图'],
        group: FeatureGroup.life,
      ),
    ],
  );

  /// 全量入口（学习 + 生活）。
  static final List<FeatureEntry> all =
      List<FeatureEntry>.unmodifiable(<FeatureEntry>[...study, ...life]);
}

