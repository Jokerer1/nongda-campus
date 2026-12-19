import '../models/timetable_rule_models.dart';

/// 课表调整规则（调课 / 停课 / 自定义课程）的读写。
///
/// **完全基于 [CloudiskBackupGateway] 组合实现**，不引入任何本地存储：
/// 规则落在云端备份文档的 `localData.timetableRules` 里，与手机 App、
/// `nongda-browser` 共用同一份数据。
///
/// 上游 `timetable_storage.dart` 属于端侧离线缓存（SharedPreferences），
/// 是"设备本地状态"而非"账号级数据"，因此**不迁入 server 契约** ——
/// server 只需要读写那份以账号为中心的云端备份。
///
/// 为什么不放在本地 JSON：手机端与网页端都以云盘备份为唯一真相源，
/// 再加一份本地文件会立刻出现三方漂移，而仲裁逻辑（SYNC-ALIGN 4.2）
/// 只认得两条轨道。
abstract interface class TimetableRulesGateway {
  /// 读取当前的课表调整规则；云端没有备份时返回空列表。
  Future<List<TimetableRule>> fetchRules();

  /// 整组覆盖写回课表调整规则。
  ///
  /// 读取最新云盘备份 → 替换 `localData.timetableRules` 字段 → 写回云盘；
  /// 无备份则用空文档兜底（调课不能因为「还没同步过」就直接失败）。
  Future<TimetableRulesSaveResult> saveRules(List<TimetableRule> rules);
}
