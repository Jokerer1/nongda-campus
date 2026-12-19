/// 架构边界白名单（`tools/check_boundaries.dart` 与 `test/architecture_test.dart` 共用）。
///
/// key 格式：`<源 feature> -> <目标 feature>`，对应 `lib/features/<x>/` import `lib/features/<y>/`。
/// 每条现有违规都标注「待清理」，清理后请从本表删除；新增条目必须评审。
/// 计数口径：2026-12-19 基线扫描 lib/**/*.dart 的 import/export 命中行数（共 17 行）。
const Set<String> kCrossFeatureAllow = <String>{
  // ---- 各 feature → webapp 的 WebView 入口（5 对，5 行）----
  'bus -> webapp', // 待清理：campus_bus_h5_page.dart 复用 WebAppPage（1 行）
  'finpay -> webapp', // 待清理：finpay_page.dart 复用 WebAppPage（1 行）
  'sam -> webapp', // 待清理：sam_page.dart 复用 WebAppPage（1 行）
  'sports -> webapp', // 待清理：sports_page.dart 复用 WebAppPage（1 行）
  'wallet -> webapp', // 待清理：campus_card_web_page.dart 复用 WebAppPage（1 行）
  // ---- 首页/外壳 → 各 feature 页面（8 对，10 行）----
  'home -> electricity', // 待清理：home_page.dart 首页快捷入口（1 行）
  'home -> scores', // 待清理：home_page.dart 首页快捷入口（1 行）
  'home -> library', // 待清理：home_page.dart 首页快捷入口（1 行）
  'home -> timetable', // 待清理：home_page.dart / home_shell.dart 路由（2 行）
  'home -> todo', // 待清理：home_page.dart / home_shell.dart 路由（2 行）
  'home -> wallet', // 待清理：home_page.dart 首页快捷入口（1 行）
  'home -> profile', // 待清理：home_shell.dart 底部「我的」页（1 行）
  'home -> services', // 待清理：home_shell.dart 底部「服务」页（1 行）
  // ---- 其它（2 对，2 行）----
  'notices -> timetable', // 待清理：notices_page.dart 复用 course_reminder_scheduler（1 行）
  'profile -> timetable', // 待清理：profile_page.dart 跳转课表页（1 行）
};
