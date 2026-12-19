import 'dart:convert';

import 'package:nongda_core/nongda_core.dart';

/// 一条带写入时间的缓存。
class CacheEntry<T> {
  const CacheEntry(this.value, this.at);

  final T value;
  final DateTime at;

  bool isFresh(Duration ttl) => DateTime.now().difference(at) < ttl;
}

/// 通用落盘缓存：给各原生列表页做「先旧后新」用。
///
/// - 键按账号隔离（[user] 返回当前学号/用户名；退出登录时 [clear] 全清）；
/// - 值是 JSON（页面显示快照，不存密码 / token / 登录态）；
/// - 写失败静默：缓存不能影响主流程；
/// - 维护一个索引键，超过 [maxEntries] 条时淘汰最早写入的条目
///   （[KeyValueStore] 不支持列举键，所以索引要自己记）。
class CacheBox {
  CacheBox(this._store, {String Function()? user}) : _user = user;

  final KeyValueStore _store;
  final String Function()? _user;

  static const prefix = 'nongda.cache.v2.';
  static const _indexKey = 'nongda.cache.v2.index';
  static const maxEntries = 80;

  String get _tag {
    final u = _user?.call() ?? '';
    return u.isEmpty ? '' : '$u.';
  }

  /// 带账号前缀的完整存储键（测试/调试可见）。
  String fullKey(String key) => '$prefix$_tag$key';

  /// 读一条缓存；不存在或内容损坏返回 null。
  Future<CacheEntry<T>?> read<T>(
    String key,
    T Function(Object? json) decode,
  ) async {
    final raw = await _store.getString(fullKey(key));
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final at = DateTime.tryParse(map['at'] as String? ?? '');
      if (at == null) return null;
      return CacheEntry<T>(decode(map['data']), at);
    } catch (_) {
      return null;
    }
  }

  /// 写一条缓存（[data] 必须是 JSON 可编码的）。
  Future<void> write(String key, Object? data) async {
    try {
      final full = fullKey(key);
      await _store.setString(
        full,
        jsonEncode({'at': DateTime.now().toIso8601String(), 'data': data}),
      );
      await _remember(full);
    } catch (_) {
      // 缓存写失败不能影响主流程。
    }
  }

  /// 删一条缓存（提交 / 预约成功后让旧快照失效）。
  Future<void> remove(String key) async {
    try {
      final full = fullKey(key);
      await _store.remove(full);
      final index = await _readIndex();
      if (index.remove(full)) {
        await _store.setString(_indexKey, jsonEncode(index));
      }
    } catch (_) {}
  }

  /// 清空所有缓存（退出登录调用）。
  Future<void> clear() async {
    try {
      final index = await _readIndex();
      for (final k in index) {
        await _store.remove(k);
      }
      await _store.remove(_indexKey);
    } catch (_) {}
  }

  Future<void> _remember(String full) async {
    final index = await _readIndex();
    index.remove(full);
    index.add(full);
    while (index.length > maxEntries) {
      final oldest = index.removeAt(0);
      await _store.remove(oldest);
    }
    await _store.setString(_indexKey, jsonEncode(index));
  }

  Future<List<String>> _readIndex() async {
    final raw = await _store.getString(_indexKey);
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      return (jsonDecode(raw) as List<dynamic>).whereType<String>().toList();
    } catch (_) {
      return <String>[];
    }
  }
}
