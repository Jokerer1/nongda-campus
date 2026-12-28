import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'app_info.dart';
import 'log_redactor.dart';

/// 崩溃上报 + 最近错误日志环形缓冲。
///
/// - 内存保留最近 100 行，同时落盘 `feedback_log.txt`（反馈页可附带）。
/// - 崩溃写 `crash_queue.jsonl`（每行一个 JSON，上限 20，按 message+stack 去重），
///   下次启动延迟 5s 或下次崩溃后 POST /api/crash，成功删除；网络错误静默吞掉。
class CrashReporter {
  static const String baseUrl = 'https://fufubot.xyz/nongda';
  static const int _logLimit = 100;
  static const int _queueLimit = 20;
  static const int _logFileLimit = 300;

  static final List<String> _logs = [];
  static final List<Map<String, dynamic>> _queue = [];
  static File? _logFile;
  static File? _queueFile;
  static bool _started = false;
  static bool _flushing = false;
  static bool _reportingEnabled = false;

  /// 是否允许自动上报崩溃日志到服务端（默认关闭，随设置开关同步）。
  static bool get reportingEnabled => _reportingEnabled;

  /// 当前内存队列中待上报的崩溃数（供测试与排查使用）。
  static int get pendingCrashCount => _queue.length;

  /// 开关崩溃自动上报；关闭时立即清空待上传崩溃队列（不影响本地反馈日志）。
  static Future<void> setReportingEnabled(bool value) async {
    _reportingEnabled = value;
    if (!value) {
      _queue.clear();
      final file = _queueFile;
      if (file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
  }

  static void resetForTest() {
    _logs.clear();
    _queue.clear();
    _logFile = null;
    _queueFile = null;
    _started = false;
    _flushing = false;
    _reportingEnabled = false;
  }

  static Future<void> init() async {
    if (_started) return;
    _started = true;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _logFile = File('${dir.path}/feedback_log.txt');
      _queueFile = File('${dir.path}/crash_queue.jsonl');
      if (await _logFile!.exists()) {
        try {
          final lines = await _logFile!.readAsLines();
          _logs.addAll(lines.where((e) => e.isNotEmpty));
          _trimLogs();
        } catch (_) {}
      }
      if (await _queueFile!.exists()) {
        try {
          for (final line in await _queueFile!.readAsLines()) {
            if (line.trim().isEmpty) continue;
            try {
              final m = jsonDecode(line);
              if (m is Map) _addToQueue(Map<String, dynamic>.from(m));
            } catch (_) {}
          }
        } catch (_) {}
      }
      if (_reportingEnabled) {
        Timer(const Duration(seconds: 5), () {
          unawaited(flushQueue());
        });
      }
    } catch (_) {}
  }

  static void _trimLogs() {
    if (_logs.length > _logLimit) {
      _logs.removeRange(0, _logs.length - _logLimit);
    }
  }

  /// 追加一条日志到内存环形缓冲 + 落盘（自动脱敏常见密码/Cookie/Token）。
  static void log(String line) {
    try {
      final ts = DateTime.now().toString().padLeft(19, '0').substring(0, 19);
      final entry = '[$ts] ${redactSensitiveText(line)}';
      _logs.add(entry);
      _trimLogs();
      final file = _logFile;
      if (file != null && _started) {
        unawaited(_writeLogFile(file));
      }
    } catch (_) {}
  }

  static Future<void> _writeLogFile(File file) async {
    try {
      // 文件保留稍多于内存的行数，避免每次全量重写过大。
      if (_logs.length >= _logFileLimit) {
        final keep = _logs.sublist(_logs.length - _logLimit);
        await file.writeAsString('${keep.join('\n')}\n', flush: true);
      } else {
        await file.writeAsString('${_logs.join('\n')}\n', flush: true);
      }
    } catch (_) {}
  }

  /// 最近 [maxLines] 行日志（反馈页用：最近 ~100 行）。
  static String recentLogs({int maxLines = 100}) {
    if (_logs.isEmpty) return '';
    final start = _logs.length > maxLines ? _logs.length - maxLines : 0;
    return _logs.sublist(start).join('\n');
  }

  static void _addToQueue(Map<String, dynamic> entry) {
    final msg = entry['message']?.toString() ?? '';
    final stack = entry['stack']?.toString() ?? '';
    final dup = _queue.any(
      (e) => e['message']?.toString() == msg && e['stack']?.toString() == stack,
    );
    if (dup) return;
    _queue.add(entry);
    if (_queue.length > _queueLimit) {
      _queue.removeRange(0, _queue.length - _queueLimit);
    }
  }

  /// 记录一次崩溃：写日志 + 入队 + 落盘 + 尝试上报。任何异常都吞掉。
  static void record(
    String message,
    String stack, {
    String context = '',
    String page = '',
  }) {
    try {
      final cleanMsg = redactSensitiveText(message);
      final cleanStack = redactSensitiveText(stack);
      final msg = cleanMsg.length > 500 ? cleanMsg.substring(0, 500) : cleanMsg;
      final st = cleanStack.length > 8000 ? cleanStack.substring(0, 8000) : cleanStack;
      log('ERROR [$context] $msg${st.isEmpty ? '' : '\n$st'}');
      if (!_reportingEnabled) return;
      final entry = <String, dynamic>{
        'clientId': AppInfo.uuidV4(),
        'deviceId': AppInfo.deviceId,
        'sessionId': AppInfo.sessionId,
        'versionName': AppInfo.versionName,
        'versionCode': AppInfo.versionCode,
        'message': msg,
        'stack': st,
        'context': context,
        'page': page,
        'model': AppInfo.model,
        'os': AppInfo.os,
        'androidSdk': AppInfo.androidSdk,
      };
      _addToQueue(entry);
      final file = _queueFile;
      if (file != null && _started) {
        unawaited(_writeQueueFile(file));
        Timer(const Duration(seconds: 2), () {
          unawaited(flushQueue());
        });
      }
    } catch (_) {}
  }

  static Future<void> _writeQueueFile(File file) async {
    try {
      final content = _queue.map(jsonEncode).join('\n');
      await file.writeAsString(content.isEmpty ? '' : '$content\n', flush: true);
    } catch (_) {}
  }

  /// 逐条上报本地队列；成功即从队列和文件删除。网络失败静默保留。
  static Future<void> flushQueue() async {
    if (!_reportingEnabled) return;
    if (_flushing) return;
    if (_queue.isEmpty) return;
    _flushing = true;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 8),
      ));
      final snapshot = List<Map<String, dynamic>>.from(_queue);
      final sentIds = <String>{};
      for (final entry in snapshot) {
        try {
          final resp = await dio.post(
            '$baseUrl/api/crash',
            data: jsonEncode(entry),
            options: Options(
              contentType: 'application/json; charset=utf-8',
              responseType: ResponseType.json,
            ),
          );
          final ok = resp.statusCode == 200 &&
              (resp.data is! Map || (resp.data as Map)['ok'] == true);
          if (ok) {
            sentIds.add(entry['clientId']?.toString() ?? '');
          } else {
            break;
          }
        } catch (_) {
          // 网络错误吞掉，保留队列下次再发。
          break;
        }
      }
      if (sentIds.isNotEmpty) {
        _queue.removeWhere((e) => sentIds.contains(e['clientId']?.toString()));
        final file = _queueFile;
        if (file != null) await _writeQueueFile(file);
      }
    } catch (_) {
    } finally {
      _flushing = false;
    }
  }
}
