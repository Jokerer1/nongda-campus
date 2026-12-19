import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../contracts/host_ports.dart';

/// 落盘版 [KeyValueStore]，供 CLI / 桌面端长驻进程持久化会话状态。
///
/// **安全边界（硬约束）**：本类只承载 **[CampusSessionManager] 的 Cookie Jar
/// 与其它非敏感会话状态**。学号 / 密码属于凭据，必须由 [CredentialStore]
/// 从启动参数、环境变量或系统 Keyring 获取，**不得写入本文件**。
///
/// 写入策略：
/// - 先写同目录临时文件再 `rename`，避免进程被 kill 时留下半截 JSON；
/// - POSIX 下权限固定 `600`，目录 `700`；
/// - 文件格式为 `{"v": 1, "entries": {...}}`，为后续结构升级留版本位。
class FileKeyValueStore implements KeyValueStore {
  FileKeyValueStore({
    required this.file,
    this.flushDebounce = const Duration(milliseconds: 250),
  });

  /// 默认位置：`~/.nongda/session.json`。
  factory FileKeyValueStore.defaultLocation({String? home}) {
    final base = home ?? _homeDirectory();
    return FileKeyValueStore(file: File('$base/.nongda/session.json'));
  }

  static const int formatVersion = 1;

  /// 用于检测"被误写入凭据"的键名黑名单。
  static const List<String> forbiddenKeyPrefixes = <String>[
    'credential',
    'password',
    'passwd',
    'username',
    'account',
  ];

  final File file;

  /// 合并短时间内的连续写入，减少磁盘抖动；设为 [Duration.zero] 表示同步写。
  final Duration flushDebounce;

  final Map<String, String> _entries = <String, String>{};
  bool _loaded = false;
  Future<void>? _loadFuture;
  Future<void>? _flushFuture;
  Timer? _flushTimer;
  bool _pendingFlush = false;

  @override
  Future<String?> getString(String key) async {
    await _ensureLoaded();
    return _entries[key];
  }

  @override
  Future<void> setString(String key, String value) async {
    _assertKeyAllowed(key);
    await _ensureLoaded();
    _entries[key] = value;
    await _scheduleFlush();
  }

  @override
  Future<void> remove(String key) async {
    await _ensureLoaded();
    if (_entries.remove(key) != null) {
      await _scheduleFlush();
    }
  }

  /// 立即把内存状态刷盘（进程退出前调用，避免防抖窗口内丢数据）。
  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_entries.isEmpty && !await file.exists()) return;
    await _writeAtomically();
  }

  /// 清空文件与内存状态（登出 / 重置会话时使用）。
  Future<void> clear() async {
    _entries.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    final running = _loadFuture;
    if (running != null) return running;
    final future = _load();
    _loadFuture = future;
    return future;
  }

  Future<void> _load() async {
    try {
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final entries = decoded['entries'];
            if (entries is Map) {
              entries.forEach((key, value) {
                if (key is String && value is String) {
                  _entries[key] = value;
                }
              });
            }
          }
        }
      }
    } on FormatException {
      // 文件被截断或非本类写出：丢弃旧内容重新开始，避免启动即崩。
      _entries.clear();
    } finally {
      _loaded = true;
    }
  }

  Future<void> _scheduleFlush() {
    if (flushDebounce == Duration.zero) {
      return _writeAtomically();
    }
    _pendingFlush = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(flushDebounce, () {
      _pendingFlush = false;
      _flushFuture = _writeAtomically();
    });
    return _flushFuture ?? Future<void>.value();
  }

  Future<void> _writeAtomically() async {
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
      await _chmod(parent.path, '700');
    }

    final tmp = File('${file.path}.tmp');
    final payload = jsonEncode(<String, Object?>{
      'v': formatVersion,
      'entries': _entries,
    });

    await tmp.writeAsString(payload, flush: true);
    await _chmod(tmp.path, '600');
    await tmp.rename(file.path);
    await _chmod(file.path, '600');
  }

  Future<void> _chmod(String path, String mode) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', <String>[mode, path]);
    } on ProcessException {
      // 权限收紧是尽力而为：某些容器/文件系统不支持 chmod，
      // 此时不应让会话持久化整体失败。
    }
  }

  void _assertKeyAllowed(String key) {
    final lowered = key.toLowerCase();
    for (final prefix in forbiddenKeyPrefixes) {
      if (lowered.contains(prefix)) {
        throw ArgumentError.value(
          key,
          'key',
          'FileKeyValueStore 禁止持久化凭据类键（命中 "$prefix"）；'
              '请改用 CredentialStore 从启动参数/环境变量/Keyring 提供。',
        );
      }
    }
  }

  /// 是否有待刷盘的数据（测试用）。
  bool get hasPendingFlush => _pendingFlush;

  static String _homeDirectory() {
    final fromEnv = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    return Directory.current.path;
  }
}
