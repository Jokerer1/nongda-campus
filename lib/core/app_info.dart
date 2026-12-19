import 'dart:math';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/services.dart';

/// 冷启动起点，main() 第一行写入；用于 app_open.coldMs 统计。
class AppStart {
  static DateTime startedAt = DateTime.now();
}

/// 应用/设备信息 + 统计身份缓存。
///
/// 原生 `nongda/app` 的 `appInfo` 只取一次；deviceId 首次启动生成 UUID v4
/// 并存入 [KeyValueStore]（复用 SecureKeyValueStore，不另造存储），
/// sessionId 每次冷启动重新生成。
class AppInfo {
  static const MethodChannel channel = MethodChannel('nongda/app');

  static String versionName = '1.7.37';
  static int versionCode = 84;
  static String model = '';
  static String manufacturer = '';
  static String os = '';
  static int androidSdk = 0;

  static String deviceId = '';
  static String sessionId = '';

  static bool _started = false;
  static Future<void>? _initFuture;

  static Future<void> init(KeyValueStore store) {
    return _initFuture ??= _doInit(store);
  }

  static Future<void> _doInit(KeyValueStore store) async {
    if (_started) return;
    _started = true;
    if (sessionId.isEmpty) sessionId = uuidV4();
    // 原生信息拿不到（测试/非 Android）时保留默认值。
    try {
      final map = await channel.invokeMapMethod<String, dynamic>('appInfo');
      if (map != null) {
        versionName = (map['versionName'] as String?) ?? versionName;
        versionCode = (map['versionCode'] as num?)?.toInt() ?? versionCode;
        model = (map['model'] as String?) ?? '';
        manufacturer = (map['manufacturer'] as String?) ?? '';
        os = (map['os'] as String?) ?? '';
        androidSdk = (map['androidSdk'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      // 忽略：走默认值。
    }
    // deviceId：本地持久化，首次生成。
    try {
      var id = await store.getString('nongda.deviceId');
      if (id == null || id.isEmpty) {
        id = uuidV4();
        await store.setString('nongda.deviceId', id);
      }
      deviceId = id;
    } catch (_) {
      if (deviceId.isEmpty) deviceId = uuidV4();
    }
    if (sessionId.isEmpty) sessionId = uuidV4();
  }

  /// 随机 UUID v4（Random.secure，不引 uuid 包）。
  static String uuidV4() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String h(int n) => n.toRadixString(16).padLeft(2, '0');
    final s = b.map(h).join();
    return '${s.substring(0, 8)}-${s.substring(8, 12)}-'
        '${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
  }
}
