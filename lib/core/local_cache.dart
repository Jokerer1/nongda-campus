import 'dart:convert';

import 'package:nongda_core/nongda_core.dart';

/// 把首页那一屏需要的数据落盘。
///
/// 冷启动时先读它把界面填满（不闪空），再在后台拉最新覆盖。
/// 复用 [KeyValueStore] 这一层，落在系统加密存储里——数据量很小
/// （课表约 5 KB、卡信息 200 字节），不值得再引一个依赖。
class LocalCache {
  LocalCache(this._store);

  final KeyValueStore _store;

  static const _kTimetable = 'nongda.cache.timetable';
  static const _kTimetableAt = 'nongda.cache.timetableAt';
  static const _kCard = 'nongda.cache.card';
  static const _kCardAt = 'nongda.cache.cardAt';
  static const _kDorm = 'nongda.cache.dorm';

  // ---------- 课表 ----------

  Future<void> saveTimetable(TimetableFetchResult r) async {
    try {
      final payload = <String, dynamic>{
        'courses': r.courses.map((e) => e.toJson()).toList(),
        'firstWeekMonday': r.firstWeekMonday?.toIso8601String(),
        'weeksFetched': r.weeksFetched,
      };
      await _store.setString(_kTimetable, jsonEncode(payload));
      await _store.setString(_kTimetableAt, DateTime.now().toIso8601String());
    } catch (_) {
      // 缓存写失败不能影响主流程。
    }
  }

  Future<TimetableFetchResult?> readTimetable() async {
    final raw = await _store.getString(_kTimetable);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final list = (map['courses'] as List<dynamic>)
          .map((e) => CourseModel.fromJson(e as Map<String, dynamic>))
          .toList();
      if (list.isEmpty) return null;
      final monday = map['firstWeekMonday'] as String?;
      return TimetableFetchResult(
        courses: list,
        firstWeekMonday: monday == null ? null : DateTime.tryParse(monday),
        weeksFetched: (map['weeksFetched'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<DateTime?> readTimetableAt() async {
    final raw = await _store.getString(_kTimetableAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  // ---------- 一卡通 ----------

  Future<void> saveCard(CampusCardInfo info) async {
    try {
      await _store.setString(_kCard, jsonEncode(info.toJson()));
      await _store.setString(_kCardAt, DateTime.now().toIso8601String());
    } catch (_) {}
  }

  Future<CampusCardInfo?> readCard() async {
    final raw = await _store.getString(_kCard);
    if (raw == null || raw.isEmpty) return null;
    try {
      return CampusCardInfo.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<DateTime?> readCardAt() async {
    final raw = await _store.getString(_kCardAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  // ---------- 电费 ----------

  Future<void> saveElectricity(int slot, String balance, String roomName) async {
    try {
      await _store.setString(
        'nongda.cache.elec.$slot',
        jsonEncode({'balance': balance, 'room': roomName}),
      );
    } catch (_) {}
  }

  Future<({String balance, String room})?> readElectricity(int slot) async {
    final raw = await _store.getString('nongda.cache.elec.$slot');
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final balance = map['balance'] as String?;
      final room = map['room'] as String?;
      if (balance == null || balance.isEmpty) return null;
      return (balance: balance, room: room ?? '');
    } catch (_) {
      return null;
    }
  }

  /// 退出登录时清掉本机缓存，避免下一个账号读到上一个账号的课表和余额。
  Future<void> clear() async {
    for (final key in [
      _kTimetable,
      _kTimetableAt,
      _kCard,
      _kCardAt,
      _kDorm,
      'nongda.cache.elec.0',
      'nongda.cache.elec.1',
    ]) {
      try {
        await _store.remove(key);
      } catch (_) {}
    }
  }

  // ---------- 宿舍 ----------

  Future<void> saveDorm(DormitoryInfo info) async {
    try {
      await _store.setString(_kDorm, jsonEncode(info.toJson()));
    } catch (_) {}
  }

  Future<DormitoryInfo?> readDorm() async {
    final raw = await _store.getString(_kDorm);
    if (raw == null || raw.isEmpty) return null;
    try {
      return DormitoryInfo.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
