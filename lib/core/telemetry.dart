import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nongda_core/nongda_core.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'app_info.dart';
import 'log_redactor.dart';

/// 统计上报：内存队列，20 条 / 60s / paused / 到 200 条时批量 POST。
/// 网络失败静默写入 `telemetry_queue.jsonl`（上限 200）下次启动补发。
/// 上报自身失败绝不调用 [track]，避免递归产生 api_error。
class Telemetry {
  static const String baseUrl = 'https://fufubot.xyz/nongda';
  static const String enabledKey = 'telemetry_enabled';
  static const int _batchSize = 20;
  static const int _maxQueue = 200;

  static final List<Map<String, dynamic>> _queue = [];
  static Timer? _timer;
  static bool _flushing = false;
  static bool _started = false;
  static bool _enabled = false;
  static KeyValueStore? _store;
  static File? _queueFile;

  /// 当前是否开启匿名统计（默认关闭，需用户在设置中主动开启）。
  static bool get enabled => _enabled;

  /// 当前内存队列中待发送的事件数（供测试与状态排查使用）。
  static int get pendingCount => _queue.length;

  /// 设置是否允许匿名统计；关闭时会立即清空内存和本地队列。
  static Future<void> setEnabled(bool value, {KeyValueStore? store}) async {
    _enabled = value;
    final targetStore = store ?? _store;
    if (targetStore != null) {
      await targetStore.setString(enabledKey, value ? 'true' : 'false');
    }
    if (!value) {
      _queue.clear();
      await _rewriteQueueFile();
    }
  }

  /// 从本地存储读取开关状态（默认 false）。
  static Future<bool> loadEnabled(KeyValueStore store) async {
    _store = store;
    final raw = await store.getString(enabledKey);
    _enabled = raw == 'true';
    return _enabled;
  }

  static Future<void> init(KeyValueStore store) async {
    _store = store;
    await loadEnabled(store);
    if (_started) return;
    _started = true;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _queueFile = File('${dir.path}/telemetry_queue.jsonl');
      if (!_enabled) {
        _queue.clear();
        if (await _queueFile!.exists()) {
          await _queueFile!.delete();
        }
      } else if (await _queueFile!.exists()) {
        final lines = await _queueFile!.readAsLines();
        for (final line in lines) {
          if (line.trim().isEmpty) continue;
          try {
            final m = jsonDecode(line);
            if (m is Map) _queue.add(Map<String, dynamic>.from(m));
          } catch (_) {}
        }
        if (_queue.length > _maxQueue) {
          _queue.removeRange(0, _queue.length - _maxQueue);
        }
      }
    } catch (_) {}
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(flush());
    });
    // 上次启动遗留的队列，延迟补发（仅在用户开启统计时执行）。
    if (_enabled) {
      Timer(const Duration(seconds: 5), () {
        unawaited(flush());
      });
    }
  }

  static void resetForTest() {
    _timer?.cancel();
    _timer = null;
    _flushing = false;
    _started = false;
    _enabled = false;
    _store = null;
    _queueFile = null;
    _queue.clear();
  }

  static void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  static void track(
    String event, {
    String? page,
    bool? ok,
    int? ms,
    Map<String, dynamic>? props,
  }) {
    if (!_enabled) return;
    try {
      final item = <String, dynamic>{
        't': DateTime.now().millisecondsSinceEpoch,
        'e': event,
        if (page != null) 'page': page,
        if (ok != null) 'ok': ok,
        if (ms != null) 'ms': ms,
        if (props != null) 'props': props,
      };
      _queue.add(item);
      // 长时间离线时内存里也只留最近 200 条，避免无限增长。
      if (_queue.length > _maxQueue) {
        _queue.removeRange(0, _queue.length - _maxQueue);
      }
      if (_queue.length >= _batchSize) {
        unawaited(flush());
      }
    } catch (_) {
      // 统计失败不影响业务。
    }
  }

  /// 统一 api_error 打点（CampusController 等网关层调用）。消息截断 200 字。
  static void trackApiError(String api, Object error, {String? page}) {
    try {
      String code = '';
      if (error is CampusException) code = error.code ?? '';
      final msg = redactSensitiveText(
        error.toString().replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
      track(
        'api_error',
        page: page,
        ok: false,
        props: {
          'api': api,
          'code': code,
          'msg': msg.length > 200 ? msg.substring(0, 200) : msg,
        },
      );
    } catch (_) {}
  }

  static Map<String, dynamic> _batchPayload(List<Map<String, dynamic>> items) {
    return <String, dynamic>{
      'deviceId': AppInfo.deviceId,
      'sessionId': AppInfo.sessionId,
      'versionName': AppInfo.versionName,
      'versionCode': AppInfo.versionCode,
      'model': AppInfo.model,
      'os': AppInfo.os,
      'androidSdk': AppInfo.androidSdk,
      'items': items,
    };
  }

  static Future<void> flush() async {
    if (!_enabled) return;
    if (_flushing) return;
    if (_queue.isEmpty) return;
    _flushing = true;
    try {
      final n = _queue.length > _maxQueue ? _maxQueue : _queue.length;
      final batch = _queue.sublist(0, n);
      bool ok = false;
      try {
        final dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ));
        final resp = await dio.post(
          '$baseUrl/api/events',
          data: jsonEncode(_batchPayload(batch)),
          options: Options(
            contentType: 'application/json; charset=utf-8',
            responseType: ResponseType.json,
          ),
        );
        ok = resp.statusCode == 200 &&
            resp.data is Map &&
            (resp.data as Map)['ok'] == true;
      } catch (_) {
        ok = false;
      }
      if (ok) {
        _queue.removeRange(0, n);
        // 成功批次出队后重写本地队列文件，避免下次启动重发旧条目。
        await _rewriteQueueFile();
      } else {
        // 保留失败条目，并持久化到本地（上限 200，丢最旧的）。
        await _persist();
      }
    } catch (_) {
      // 吞掉所有异常。
    } finally {
      _flushing = false;
    }
  }

  static Future<void> _rewriteQueueFile() async {
    final file = _queueFile;
    if (file == null) return;
    try {
      if (_queue.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      final keep = _queue.length > _maxQueue
          ? _queue.sublist(_queue.length - _maxQueue)
          : _queue;
      await file.writeAsString(
        keep.map(jsonEncode).join('\n'),
        flush: true,
      );
    } catch (_) {}
  }

  static Future<void> _persist() async {
    final file = _queueFile;
    if (file == null) return;
    try {
      final merged = <Map<String, dynamic>>[];
      // 已有持久化内容 + 当前内存队列，去重后保留最近的 200 条。
      if (await file.exists()) {
        try {
          for (final line in await file.readAsLines()) {
            if (line.trim().isEmpty) continue;
            try {
              final m = jsonDecode(line);
              if (m is Map) merged.add(Map<String, dynamic>.from(m));
            } catch (_) {}
          }
        } catch (_) {}
      }
      final seen = <String>{};
      final combined = <Map<String, dynamic>>[];
      for (final item in [...merged, ..._queue]) {
        final key = '${item['t']}|${item['e']}|${jsonEncode(item['props'])}';
        if (!seen.add(key)) continue;
        combined.add(item);
      }
      final keep = combined.length > _maxQueue
          ? combined.sublist(combined.length - _maxQueue)
          : combined;
      await file.writeAsString(
        keep.map(jsonEncode).join('\n'),
        flush: true,
      );
    } catch (_) {}
  }
}
