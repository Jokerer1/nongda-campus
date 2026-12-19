import 'package:meta/meta.dart';

/// 课表调整规则的一条记录。
///
/// 结构与手机端 `timetable_rule_model.dart` 及 `nongda-browser` 的
/// `TimetableRule` 对齐；`data` 保持原始 `Map`，由客户端各自解释
/// （调课 / 停课 / 自定义课程三种 `type` 的 `data` 形状不同）。
///
/// **server 不做业务解释**：它只负责把这组规则原样存进云端备份的
/// `localData.timetableRules`，好让手机 App 与网页端读到同一份数据。
@immutable
class TimetableRule {
  const TimetableRule({
    required this.id,
    required this.type,
    required this.description,
    required this.createdAt,
    required this.data,
    this.enabled = true,
  });

  /// 从 JSON 构造；结构不合法时抛 [FormatException]。
  ///
  /// 校验口径与 `nongda-browser` 的 `isTimetableRule` 一致：
  /// `id` / `type` / `description` / `createdAt` 必须是字符串，`data` 必须是对象。
  factory TimetableRule.fromJson(Map<String, dynamic> json) {
    String requireString(String key) {
      final value = json[key];
      if (value is! String) {
        throw FormatException('规则字段 "$key" 必须是字符串');
      }
      return value;
    }

    final id = requireString('id');
    if (id.trim().isEmpty) {
      throw const FormatException('规则字段 "id" 不能为空');
    }
    final type = requireString('type');
    if (!supportedTypes.contains(type)) {
      throw FormatException(
        '规则字段 "type" 必须是 ${supportedTypes.join(" / ")} 之一，实际是 $type',
      );
    }
    final data = json['data'];
    if (data is! Map) {
      throw const FormatException('规则字段 "data" 必须是对象');
    }
    final enabledValue = json['enabled'];

    return TimetableRule(
      id: id,
      type: type,
      description: requireString('description'),
      createdAt: requireString('createdAt'),
      data: data.map((k, v) => MapEntry<String, dynamic>('$k', v)),
      enabled: enabledValue is bool ? enabledValue : true,
    );
  }

  /// 支持的规则类型。
  static const Set<String> supportedTypes = <String>{
    'reschedule',
    'suspension',
    'customCourse',
  };

  /// 规则唯一 id。
  final String id;

  /// `reschedule`（调课）/ `suspension`（停课）/ `customCourse`（自定义课程）。
  final String type;

  /// 规则描述（展示用）。
  final String description;

  /// 创建时间（ISO 8601 字符串，原样透传）。
  final String createdAt;

  /// 规则数据，由客户端按 [type] 解释。
  final Map<String, dynamic> data;

  /// 是否启用。缺省 `true`（老数据没有这个字段）。
  final bool enabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'type': type,
        'description': description,
        'createdAt': createdAt,
        'data': data,
        'enabled': enabled,
      };
}

/// 写入课表调整规则的结果。
@immutable
class TimetableRulesSaveResult {
  const TimetableRulesSaveResult({
    required this.rulesCount,
    required this.fileName,
    required this.usedFallbackDocument,
    required this.pruned,
  });

  /// 本次写入的规则条数。
  final int rulesCount;

  /// 写回云盘的文件名。
  final String fileName;

  /// 云端原本没有备份、用空文档兜底了吗（首次使用调课的常见情况）。
  final bool usedFallbackDocument;

  /// 本次同轨收敛清理掉的旧备份文件名。
  final List<String> pruned;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'success': true,
        'rulesCount': rulesCount,
        'fileName': fileName,
        'usedFallbackDocument': usedFallbackDocument,
        'pruned': pruned,
      };
}
