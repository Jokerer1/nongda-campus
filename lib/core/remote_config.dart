import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/foundation.dart';

class NoticeItem {
  const NoticeItem({required this.id, required this.text});

  final String id;
  final String text;
}

/// `/api/version` 下发的公告、功能熔断与版本信息缓存。
class RemoteConfig extends ChangeNotifier {
  RemoteConfig._();

  static final RemoteConfig instance = RemoteConfig._();

  KeyValueStore? _store;

  String? versionName;
  int versionCode = 0;
  bool hasUpdate = false;
  bool mandatory = false;
  int minVersionCode = 0;
  List<String> changelog = const [];
  NoticeItem? notice;
  Set<String> disabledFeatures = const {};
  Set<String> _readNoticeIds = {};

  Future<void> init(KeyValueStore store) async {
    _store = store;
    try {
      final raw = await store.getString('nongda.notice.readIds');
      if (raw != null && raw.isNotEmpty) {
        _readNoticeIds = raw.split('\n').where((e) => e.isNotEmpty).toSet();
        notifyListeners();
      }
    } catch (_) {}
  }

  /// 用 /api/version 的原始 JSON 更新配置。字段缺失保持旧值。
  void applyVersion(Map<String, dynamic> json) {
    final name = json['versionName'];
    if (name is String && name.isNotEmpty) versionName = name;
    final vc = json['versionCode'];
    if (vc is num) versionCode = vc.toInt();
    hasUpdate = json['hasUpdate'] == true;
    mandatory = json['mandatory'] == true;
    final mvc = json['minVersionCode'];
    if (mvc is num) minVersionCode = mvc.toInt();
    final cl = json['changelog'];
    if (cl is List) {
      changelog = cl.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    final n = json['notice'];
    if (n is Map) {
      final id = (n['id'] ?? '').toString();
      final text = (n['text'] ?? '').toString();
      notice = id.isEmpty || text.isEmpty
          ? null
          : NoticeItem(id: id, text: text);
    } else if (json.containsKey('notice')) {
      notice = null;
    }
    final d = json['disabledFeatures'];
    if (d is List) {
      disabledFeatures = d.map((e) => e.toString()).toSet();
    }
    notifyListeners();
  }

  bool isDisabled(String key) => disabledFeatures.contains(key);

  bool isDisabledAny(Iterable<String> keys) =>
      keys.any(disabledFeatures.contains);

  /// 尚未读过的公告（首页顶部细线公告用）。
  NoticeItem? get visibleNotice {
    final n = notice;
    if (n == null) return null;
    if (_readNoticeIds.contains(n.id)) return null;
    return n;
  }

  Future<void> markNoticeRead(String id) async {
    if (!_readNoticeIds.add(id)) return;
    notifyListeners();
    try {
      await _store?.setString('nongda.notice.readIds', _readNoticeIds.join('\n'));
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest() {
    versionName = null;
    versionCode = 0;
    hasUpdate = false;
    mandatory = false;
    minVersionCode = 0;
    changelog = const [];
    notice = null;
    disabledFeatures = const {};
    _readNoticeIds = {};
  }
}
