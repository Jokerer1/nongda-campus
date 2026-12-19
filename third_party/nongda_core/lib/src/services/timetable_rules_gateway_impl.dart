import '../contracts/campus_exception.dart';
import '../contracts/cloudisk_backup_gateway.dart';
import '../contracts/cloudisk_gateway.dart';
import '../contracts/host_ports.dart';
import '../contracts/timetable_rules_gateway.dart';
import '../models/timetable_rule_models.dart';
import 'cloudisk_backup_rules.dart';

/// [TimetableRulesGateway] 的默认实现：**组合 [CloudiskBackupGateway]**。
///
/// 一条规则的生命周期只有三步：
///
/// 1. `readLatestBackup()` —— 走三分支仲裁拿到当前最新备份；
/// 2. `CloudiskBackupRules.withTimetableRules(...)` —— 只替换
///    `localData.timetableRules`，`settings` 与其它 `localData` 字段原样保留；
/// 3. `writeBackup(...)` —— 写回云盘（兼容轨固定 `b` 槽 + 同轨收敛保留 3 份）。
///
/// 唯一的分支是「云端还没有备份」：此时用空文档兜底继续，而不是让用户先去
/// 手机端同步一次 —— 这与 `nongda-browser` 的
/// `emptyBackupDocument()` 行为一致。
class TimetableRulesGatewayImpl implements TimetableRulesGateway {
  TimetableRulesGatewayImpl({
    required CloudiskBackupGateway backup,
    CloudiskGateway? cloudisk,
    CampusLogger? logger,
  })  : _backup = backup,
        _cloudisk = cloudisk,
        _logger = logger;

  final CloudiskBackupGateway _backup;

  /// 仅用于诊断时检查云盘会话是否可用（可选）。
  final CloudiskGateway? _cloudisk;
  final CampusLogger? _logger;

  @override
  Future<List<TimetableRule>> fetchRules() async {
    try {
      final loaded = await _backup.readLatestBackup();
      return _decodeRules(
        CloudiskBackupRules.readTimetableRules(loaded.backup),
        source: loaded.entry.name,
      );
    } on CloudiskBackupNotFoundException catch (error) {
      _logger?.call(
        CampusLogLevel.info,
        'Timetable rules: no cloud backup yet (${error.listedNames.length} '
        'file(s) listed), returning empty rule set',
      );
      return const <TimetableRule>[];
    }
  }

  @override
  Future<TimetableRulesSaveResult> saveRules(List<TimetableRule> rules) async {
    final payload = rules.map((rule) => rule.toJson()).toList(growable: false);

    var usedFallback = false;
    Map<String, dynamic> document;
    String? slot;
    try {
      final loaded = await _backup.readLatestBackup();
      document = loaded.backup;
      slot = loaded.slot;
    } on CloudiskBackupNotFoundException {
      // 首次使用调课时云端可能还没有备份 —— 用空文档兜底，而不是让用户
      // 先去手机端同步一次。
      _logger?.call(
        CampusLogLevel.info,
        'Timetable rules: no cloud backup, falling back to empty document',
      );
      document = CloudiskBackupRules.emptyDocument();
      usedFallback = true;
    }

    final updated = CloudiskBackupRules.withTimetableRules(document, payload);
    final written = await _backup.writeBackup(updated, previousSlot: slot);

    _logger?.call(
      CampusLogLevel.info,
      'Timetable rules saved: ${payload.length} rule(s) -> '
          '${written.filename} (fallback=$usedFallback)',
    );

    return TimetableRulesSaveResult(
      rulesCount: payload.length,
      fileName: written.filename,
      usedFallbackDocument: usedFallback,
      pruned: written.pruned,
    );
  }

  /// 把云端存下来的裸 JSON 解析成 [TimetableRule]。
  ///
  /// 单条解析失败**不**整体失败：`timetableRules` 里可能混进旧版本写的、
  /// 结构已经变了的数据，让一条脏数据把整个课表读崩没有意义 —— 跳过它并
  /// 记一条告警，其余规则照常返回。
  List<TimetableRule> _decodeRules(List<dynamic> raw, {required String source}) {
    final rules = <TimetableRule>[];
    var dropped = 0;
    for (final item in raw) {
      if (item is! Map) {
        dropped += 1;
        continue;
      }
      try {
        rules.add(
          TimetableRule.fromJson(
            item.map((k, v) => MapEntry<String, dynamic>('$k', v)),
          ),
        );
      } on FormatException {
        dropped += 1;
      }
    }
    if (dropped > 0) {
      _logger?.call(
        CampusLogLevel.warning,
        'Timetable rules: dropped $dropped of ${raw.length} malformed '
            'entries while parsing $source',
      );
    }
    return rules;
  }

  /// 云盘会话是否可用（`null` 表示未注入 `CloudiskGateway`，跳过检查）。
  ///
  /// 仅供 CLI 预检使用：让 `--offline` 之类的启动路径能提前发现
  /// 「云盘会话没拿到」而不用等到写规则时才失败。
  Future<bool> checkCloudiskSession() async {
    final cloudisk = _cloudisk;
    if (cloudisk == null) return true;
    try {
      await cloudisk.ensureSession();
      return true;
    } on CampusException catch (error) {
      _logger?.call(
        CampusLogLevel.warning,
        'Cloudisk session unavailable: ${error.message}',
      );
      return false;
    }
  }
}
