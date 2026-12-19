import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nongda_core/nongda_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_info.dart';
import 'remote_config.dart';
import 'telemetry.dart';
import '../features/profile/update_dialog.dart';

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 版本信息（字段与旧 /api/version 契约一致；更新数据来自 GitHub 的 latest.json）。
class VersionInfo {
  VersionInfo({
    required this.hasUpdate,
    required this.versionName,
    required this.versionCode,
    required this.mandatory,
    required this.minVersionCode,
    required this.apkUrl,
    required this.sha256,
    required this.size,
    required this.changelog,
    required this.publishedAt,
  });

  final bool hasUpdate;
  final String versionName;
  final int versionCode;
  final bool mandatory;
  final int minVersionCode;
  final String apkUrl;
  final String sha256;
  final int size;
  final List<String> changelog;
  final String publishedAt;

  /// 强制更新：mandatory=true 或当前版本 < minVersionCode。
  bool get forced =>
      hasUpdate && (mandatory || AppInfo.versionCode < minVersionCode);

  /// 发布信息里的 SHA-256 必须是 64 位十六进制，否则不允许下载/安装。
  bool get isValidSha256 => UpdateService.isValidSha256Hex(sha256);

  String get sizeText {
    if (size <= 0) return '';
    if (size >= 1024 * 1024) {
      return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(size / 1024).toStringAsFixed(0)} KB';
  }

  factory VersionInfo.fromJson(Map<String, dynamic> j) {
    // 兼容 {ok:true, data:{...}} 与扁平结构。
    final m = (j['data'] is Map) ? Map<String, dynamic>.from(j['data'] as Map) : j;
    final cl = m['changelog'];
    return VersionInfo(
      hasUpdate: m['hasUpdate'] == true,
      versionName: (m['versionName'] ?? AppInfo.versionName).toString(),
      versionCode: (m['versionCode'] as num?)?.toInt() ?? 0,
      mandatory: m['mandatory'] == true,
      minVersionCode: (m['minVersionCode'] as num?)?.toInt() ?? 0,
      apkUrl: (m['apkUrl'] ?? '').toString(),
      sha256: (m['sha256'] ?? '').toString().toLowerCase(),
      size: (m['size'] as num?)?.toInt() ?? 0,
      changelog: cl is List
          ? cl.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : const [],
      publishedAt: (m['publishedAt'] ?? '').toString(),
    );
  }
}

/// 系统后台下载（Android DownloadManager）任务快照。
class BackgroundDownloadStatus {
  const BackgroundDownloadStatus({
    required this.state,
    required this.bytesDownloaded,
    required this.totalBytes,
    required this.path,
    required this.versionCode,
    required this.versionName,
  });

  final String state; // pending / running / paused / successful / failed
  final int bytesDownloaded;
  final int totalBytes;
  final String path;
  final int versionCode;
  final String versionName;

  bool get running => state == 'running' || state == 'pending';
  bool get paused => state == 'paused';
  bool get successful => state == 'successful';
  bool get failed => state == 'failed';

  factory BackgroundDownloadStatus.fromMap(Map<String, dynamic> m) {
    return BackgroundDownloadStatus(
      state: (m['state'] ?? 'none').toString(),
      bytesDownloaded: (m['bytesDownloaded'] as num?)?.toInt() ?? 0,
      totalBytes: (m['totalBytes'] as num?)?.toInt() ?? 0,
      path: (m['path'] ?? '').toString(),
      versionCode: (m['versionCode'] as num?)?.toInt() ?? 0,
      versionName: (m['versionName'] ?? '').toString(),
    );
  }
}

class UpdateService {
  static const String baseUrl = 'https://fufubot.xyz/nongda';

  static const MethodChannel _downloadChannel =
      MethodChannel('nongda/download');

  /// 软件更新走 GitHub：版本信息与下载地址都取自仓库 main 分支的 latest.json
  /// （与下载节点 https://fufubot.xyz/dl/nongda/ 同一份数据）。
  /// 多镜像并发竞速：jsDelivr CDN、gh-proxy 反代、raw.githubusercontent、github.com raw。
  static const List<String> _latestUrls = [
    'https://cdn.jsdelivr.net/gh/Jokerer1/nongda-downloads@main/latest.json',
    'https://gh-proxy.com/https://raw.githubusercontent.com/Jokerer1/nongda-downloads/main/latest.json',
    'https://raw.githubusercontent.com/Jokerer1/nongda-downloads/main/latest.json',
    'https://github.com/Jokerer1/nongda-downloads/raw/main/latest.json',
  ];

  /// GitHub Release 附件下载直连会超时，失败后按序尝试反代镜像。
  static const List<String> _downloadMirrors = [
    'https://gh-proxy.com/',
  ];

  /// 自建下载别名（nginx `/nongda/download/` → `/opt/nongda/apk/`）：
  /// 实测 gh-proxy 反代不稳定（1–130 KB/s）、GitHub 直连会被 302 重定向卡住，
  /// 校园网下拉自建 VPS 0.4–1.9 MB/s 最稳。优先走自建，再直连，最后反代兜底。
  static String _siteDownloadUrl(VersionInfo info) {
    final url = info.apkUrl;
    if (!url.startsWith('https://github.com/')) return '';
    final name = url.split('/').last;
    if (!name.endsWith('.apk')) return '';
    return '$baseUrl/download/$name';
  }

  static const Duration _interval = Duration(hours: 12);
  static const String _kLastCheck = 'nongda.update.lastCheck';

  /// 合法的 SHA-256：严格 64 位十六进制，不允许空白、前缀或省略。
  static final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');

  /// 纯 Dart 校验哈希格式，测试与各使用点共用。
  static bool isValidSha256Hex(String value) =>
      _sha256HexPattern.hasMatch(value);

  /// 纯 Dart SHA-256（不依赖平台通道），用于安装包完整性校验。
  static String sha256HexFromBytes(List<int> bytes) {
    final h = _Sha256();
    h.add(bytes);
    return h.hexDigest();
  }

  /// 流式计算文件 SHA-256（小写 hex）；文件不存在 / 读取失败返回 ''。
  static Future<String> sha256OfFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return '';
      final h = _Sha256();
      await for (final chunk in file.openRead()) {
        h.add(chunk);
      }
      return h.hexDigest();
    } catch (_) {
      return '';
    }
  }

  /// 校验文件 SHA-256 是否等于 [expected]。
  /// [expected] 不是合法 64 位 hex 时一律返回 false（不跳过校验）。
  static Future<bool> verifyApkSha256(String path, String expected) async {
    if (!isValidSha256Hex(expected)) return false;
    final actual = await sha256OfFile(path);
    return actual.isNotEmpty && actual == expected.toLowerCase();
  }

  /// 调用原生校验待安装 APK 的签名证书是否与当前已安装应用一致。
  /// 任何异常 / 原生返回非 true 都按不一致处理，调用方不得继续安装。
  static Future<bool> verifyApkSigner(String path) async {
    try {
      final r = await AppInfo.channel
          .invokeMethod<bool>('verifyApkSigner', {'path': path});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static KeyValueStore? _store;
  static VersionInfo? latest;
  static bool _checking = false;

  static void init(KeyValueStore store) {
    _store = store;
  }

  static Future<DateTime?> _lastCheck() async {
    try {
      final ms = await _store?.getString(_kLastCheck);
      if (ms == null || ms.isEmpty) return null;
      final v = int.tryParse(ms);
      if (v == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(v);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveLastCheck() async {
    try {
      await _store?.setString(
        _kLastCheck,
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {}
  }

  static final _jsonOptions = Options(
    contentType: 'application/json; charset=utf-8',
    responseType: ResponseType.json,
  );

  static Future<void> _raceLatest(
    String url,
    Completer<Map<String, dynamic>?> done,
  ) async {
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
      ));
      final resp = await dio.get(url, options: _jsonOptions);
      var data = resp.data;
      if (data is String) data = jsonDecode(data);
      if (data is Map && !done.isCompleted) {
        done.complete(Map<String, dynamic>.from(data));
      }
    } catch (_) {}
  }

  /// 多镜像并发竞速，谁先给出合法 JSON 就用谁；全部失败返回 null。
  static Future<Map<String, dynamic>?> _fetchGithubLatest() async {
    final done = Completer<Map<String, dynamic>?>();
    var pending = _latestUrls.length;
    for (final url in _latestUrls) {
      unawaited(_raceLatest(url, done).whenComplete(() {
        pending--;
        if (pending == 0 && !done.isCompleted) done.complete(null);
      }));
    }
    return done.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => null,
    );
  }

  /// 把 GitHub latest.json 映射成 VersionInfo（测试用）。
  @visibleForTesting
  static VersionInfo versionInfoFromGithub(Map<String, dynamic> gh) =>
      VersionInfo.fromJson(_fromGithub(gh));

  /// 把 GitHub latest.json 映射成 VersionInfo 能读的扁平结构。
  static Map<String, dynamic> _fromGithub(Map<String, dynamic> gh) {
    final code = (gh['versionCode'] as num?)?.toInt() ?? 0;
    final download = (gh['downloadUrl'] ?? gh['latestUrl'] ?? '').toString();
    return <String, dynamic>{
      'hasUpdate': code > AppInfo.versionCode,
      'versionName': (gh['versionName'] ?? '').toString(),
      'versionCode': code,
      'mandatory': false,
      'minVersionCode': 0,
      'apkUrl': download,
      'sha256': (gh['sha256'] ?? '').toString().toLowerCase(),
      'size': (gh['size'] as num?)?.toInt() ?? 0,
      'changelog': gh['notes'] is List ? gh['notes'] : const <String>[],
      'publishedAt': (gh['publishedAt'] ?? '').toString(),
    };
  }

  /// 版本更新走 GitHub latest.json；公告与功能熔断仍尽力从站点 /api/version 拉取
  /// （拉不到不影响更新检查）。失败返回 null（静默），不抛异常。
  static Future<VersionInfo?> checkForUpdate({bool manual = false}) async {
    if (_checking) return latest;
    _checking = true;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ));
      final gh = await _fetchGithubLatest();
      if (gh == null) {
        if (manual) {
          Telemetry.track('action', page: 'update', ok: false,
              props: {'name': 'check_update_manual'});
        }
        return null;
      }
      final map = _fromGithub(gh);
      final info = VersionInfo.fromJson(map);
      latest = info;
      try {
        final resp = await dio.get(
          '$baseUrl/api/version',
          queryParameters: {'d': AppInfo.deviceId, 'v': AppInfo.versionCode},
          options: _jsonOptions,
        );
        var data = resp.data;
        if (data is String) data = jsonDecode(data);
        if (data is Map && data['ok'] == true) {
          RemoteConfig.instance.applyVersion(Map<String, dynamic>.from(data));
        }
      } catch (_) {}
      // 版本字段以 GitHub 为准（覆盖 /api/version 里可能存在的旧版本信息）。
      RemoteConfig.instance.applyVersion(map);
      await _saveLastCheck();
      if (manual) {
        Telemetry.track('action', page: 'update', ok: true,
            props: {'name': 'check_update_manual'});
      }
      return info;
    } catch (_) {
      if (manual) {
        Telemetry.track('action', page: 'update', ok: false,
            props: {'name': 'check_update_manual'});
      }
      return null;
    } finally {
      _checking = false;
    }
  }

  /// 启动后延迟调用：12 小时内最多一次；有新版本按需弹窗（强制/普通）。
  static Future<void> maybeAutoCheckOnLaunch(BuildContext context) async {
    try {
      final last = await _lastCheck();
      if (last != null && DateTime.now().difference(last) < _interval) {
        return;
      }
      final info = await checkForUpdate(manual: false);
      if (info == null || !info.hasUpdate) return;
      if (!context.mounted) return;
      await showUpdateDialog(context, info);
    } catch (_) {}
  }

  /// 分片下载阈值：小于 6MiB 直接走单连接（建连开销划不来）。
  static const int _parallelThreshold = 6 * 1024 * 1024;

  /// 并行分片的目标大小（2MiB）与分片数下限（4 片）。
  static const int _parallelChunkTarget = 2 * 1024 * 1024;
  static const int _minParallelParts = 4;

  /// 并行 worker 数：实测 gh-proxy 下 8 并发 + 2MiB 分片最快（22MiB 6.6s ≈ 3.2MB/s）；
  /// 再往上（12/16）反而变慢或被限速，封顶 8。
  static const int _parallelWorkers = 8;

  static const Duration _progressInterval = Duration(milliseconds: 100);

  /// 计算分片区间（闭区间 `(start, end)`，字节偏移）。
  /// 小文件（< 6MiB）返回单片；大文件至少 4 片、每片约 2MiB，首尾完整覆盖 `[0, size)`。
  @visibleForTesting
  static List<(int, int)> planRanges(int size) {
    if (size <= 0) return const <(int, int)>[];
    if (size < _parallelThreshold) return <(int, int)>[(0, size - 1)];
    var count = (size + _parallelChunkTarget - 1) ~/ _parallelChunkTarget;
    if (count < _minParallelParts) count = _minParallelParts;
    final base = size ~/ count;
    final ranges = <(int, int)>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      final end = i == count - 1 ? size - 1 : start + base - 1;
      ranges.add((start, end));
      start = end + 1;
    }
    return ranges;
  }

  /// 并行分片的候选顺序：反代镜像优先，GitHub 直连兜底。
  static List<String> _parallelCandidates(VersionInfo info) {
    final direct = info.apkUrl;
    if (!direct.startsWith('https://github.com/')) return <String>[direct];
    return <String>[
      if (_siteDownloadUrl(info).isNotEmpty) _siteDownloadUrl(info),
      direct,
      for (final m in _downloadMirrors) '$m$direct',
    ];
  }

  /// 从 `Content-Range: bytes start-end/total` 里取 total；解析不出返回 0。
  static int _contentRangeTotal(String? header) {
    if (header == null) return 0;
    final i = header.lastIndexOf('/');
    if (i < 0) return 0;
    return int.tryParse(header.substring(i + 1).trim()) ?? 0;
  }

  /// 没带 size 时探一次总长度：HEAD 的 Content-Length，失败再试 Range 0-0。
  static Future<int> _probeSize(VersionInfo info) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      for (final url in _parallelCandidates(info)) {
        try {
          final req = await client
              .headUrl(Uri.parse(url))
              .timeout(const Duration(seconds: 10));
          final resp = await req.close().timeout(const Duration(seconds: 10));
          final len = resp.contentLength;
          await resp.drain<void>().catchError((_) {});
          if (len > 0) return len;
        } catch (_) {}
        try {
          final req = await client
              .getUrl(Uri.parse(url))
              .timeout(const Duration(seconds: 10));
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
          final resp = await req.close().timeout(const Duration(seconds: 10));
          final total = _contentRangeTotal(
              resp.headers.value(HttpHeaders.contentRangeHeader));
          final sub = resp.listen((_) {});
          await sub.cancel();
          if (total > 0) return total;
        } catch (_) {}
      }
    } finally {
      client.close(force: true);
    }
    return 0;
  }

  /// 下载单个分片：按候选顺序逐个试，非 206 / 长度不符都算失败。
  static Future<void> _downloadFragment(
    HttpClient client,
    List<String> urls,
    File part,
    int start,
    int end,
    bool Function() cancelled,
    void Function(int delta) onBytes,
  ) async {
    final expected = end - start + 1;
    Object? lastError;
    for (final url in urls) {
      if (cancelled()) throw UpdateException('分片下载已取消');
      IOSink? sink;
      try {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        final resp = await req.close().timeout(const Duration(seconds: 20));
        if (resp.statusCode != HttpStatus.partialContent) {
          // 200 表示服务端不支持 Range / 反代忽略了 Range，放弃并行。
          final sub = resp.listen((_) {});
          await sub.cancel();
          throw StateError('HTTP ${resp.statusCode} (expect 206)');
        }
        final cr = resp.headers.value(HttpHeaders.contentRangeHeader);
        if (cr != null) {
          final m = RegExp(r'bytes\s+(\d+)-(\d+)/').firstMatch(cr);
          if (m != null &&
              (int.parse(m.group(1)!) != start || int.parse(m.group(2)!) != end)) {
            final sub = resp.listen((_) {});
            await sub.cancel();
            throw StateError('Content-Range mismatch: $cr');
          }
        }
        try {
          if (part.existsSync()) await part.delete();
        } catch (_) {}
        sink = part.openWrite();
        var got = 0;
        await for (final chunk
            in resp.timeout(const Duration(seconds: 30))) {
          if (cancelled()) throw StateError('cancelled');
          got += chunk.length;
          if (got > expected) {
            throw StateError('分片超长: got=$got expected=$expected');
          }
          sink.add(chunk);
          onBytes(chunk.length);
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (got != expected) {
          throw StateError('分片长度不符: got=$got expected=$expected');
        }
        return;
      } catch (e) {
        lastError = e;
        try {
          await sink?.close();
        } catch (_) {}
        try {
          if (part.existsSync()) await part.delete();
        } catch (_) {}
        if (cancelled()) break;
      }
    }
    throw UpdateException('分片下载失败: $lastError');
  }

  /// 8 并发分片下载。任何分片失败（全部候选都失败 / 非 206 / 长度不符）
  /// 抛异常，由调用方回退到 Dio 串行下载；失败时会清理所有 part 文件。
  static Future<void> _parallelDownload(
    VersionInfo info,
    int size,
    File dest,
    void Function(int received, int total) onProgress,
  ) async {
    final dir = dest.parent;
    final ranges = planRanges(size);
    final urls = _parallelCandidates(info);
    final parts = <File>[];
    final queue = <(int index, int start, int end)>[];
    for (var i = 0; i < ranges.length; i++) {
      queue.add((i, ranges[i].$1, ranges[i].$2));
      parts.add(File('${dir.path}/nongda_update.apk.part.$i'));
    }
    for (final p in parts) {
      try {
        if (p.existsSync()) await p.delete();
      } catch (_) {}
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    var received = 0;
    var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
    var failed = false;
    Object? firstError;

    void onBytes(int delta) {
      if (failed) return;
      received += delta;
      if (received > size) received = size;
      final now = DateTime.now();
      if (now.difference(lastEmit) >= _progressInterval && received < size) {
        lastEmit = now;
        onProgress(received, size);
      }
    }

    Future<void> worker() async {
      while (!failed && queue.isNotEmpty) {
        final item = queue.removeAt(0);
        try {
          await _downloadFragment(
            client,
            urls,
            parts[item.$1],
            item.$2,
            item.$3,
            () => failed,
            onBytes,
          );
        } catch (e) {
          if (!failed) {
            failed = true;
            firstError = e;
          }
          return;
        }
      }
    }

    try {
      await Future.wait<void>([
        for (var i = 0; i < _parallelWorkers && i < parts.length; i++)
          worker(),
      ]);
      if (failed) throw firstError ?? UpdateException('分片下载失败');
      for (var i = 0; i < parts.length; i++) {
        final expected = ranges[i].$2 - ranges[i].$1 + 1;
        final actual = parts[i].existsSync() ? await parts[i].length() : -1;
        if (actual != expected) {
          throw UpdateException('分片长度不符: $actual != $expected');
        }
      }
      final tmp = File('${dir.path}/nongda_update.apk.part');
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      final out = tmp.openWrite();
      try {
        for (final p in parts) {
          await out.addStream(p.openRead());
        }
        await out.flush();
      } finally {
        await out.close();
      }
      if (dest.existsSync()) {
        try {
          await dest.delete();
        } catch (_) {}
      }
      await tmp.rename(dest.path);
      onProgress(size, size);
    } finally {
      client.close(force: true);
      for (final p in parts) {
        try {
          if (p.existsSync()) await p.delete();
        } catch (_) {}
      }
      final tmp = File('${dir.path}/nongda_update.apk.part');
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
    }
  }

  /// 流式下载到临时目录 `nongda_update.apk`（FileProvider cache-path 已覆盖）。
  /// 先尝试 4 并发分片加速（>= 6MiB），不可行时回退到 Dio 串行候选下载。
  static Future<File> downloadApk(
    VersionInfo info, {
    required void Function(int received, int total) onProgress,
  }) async {
    if (!isValidSha256Hex(info.sha256)) {
      throw UpdateException('安装包缺少有效的 SHA-256 校验值，无法下载');
    }
    if (info.apkUrl.isEmpty) throw UpdateException('安装包地址无效');
    final dir = await getTemporaryDirectory();
    final tmp = File('${dir.path}/nongda_update.apk.part');
    final dest = File('${dir.path}/nongda_update.apk');
    if (dest.existsSync()) {
      try {
        await dest.delete();
      } catch (_) {}
    }

    // 1) 并行分片下载（仅 >= 6MiB；size 缺失时探一次 Content-Length）。
    var size = info.size;
    if (size <= 0) size = await _probeSize(info);
    var checksumFailed = false;
    if (size >= _parallelThreshold) {
      try {
        await _parallelDownload(info, size, dest, onProgress);
        if (await verifyApkSha256(dest.path, info.sha256)) {
          return dest;
        }
        checksumFailed = true;
        try {
          if (dest.existsSync()) await dest.delete();
        } catch (_) {}
        // 校验不过不返回，继续走下面的串行候选。
      } catch (_) {
        try {
          if (dest.existsSync()) await dest.delete();
        } catch (_) {}
        // 继续走下面的 Dio 串行候选兜底。
      }
    }

    // 2) 串行单连接兜底（小文件直接走这里）。
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(minutes: 30),
    ));
    final candidates = _downloadCandidates(info);
    for (final url in candidates) {
      try {
        await dio.download(
          url,
          tmp.path,
          onReceiveProgress: (received, total) {
            onProgress(received, total > 0 ? total : info.size);
          },
          options: Options(receiveTimeout: const Duration(minutes: 30)),
        );
        if (!await verifyApkSha256(tmp.path, info.sha256)) {
          checksumFailed = true;
          try {
            if (tmp.existsSync()) await tmp.delete();
          } catch (_) {}
          continue;
        }
        if (dest.existsSync()) {
          try {
            await dest.delete();
          } catch (_) {}
        }
        await tmp.rename(dest.path);
        return dest;
      } catch (_) {
        try {
          if (tmp.existsSync()) await tmp.delete();
        } catch (_) {}
      }
    }
    throw UpdateException(
      checksumFailed ? '安装包校验失败，请重试' : '下载失败，请检查网络后重试',
    );
  }

  static List<String> _downloadCandidates(VersionInfo info) => <String>[
        if (_siteDownloadUrl(info).isNotEmpty) _siteDownloadUrl(info),
        info.apkUrl,
        if (info.apkUrl.startsWith('https://github.com/'))
          for (final m in _downloadMirrors) '$m${info.apkUrl}',
      ];

  /// 启动系统级后台下载（Android DownloadManager）。成功返回 true；
  /// 非 Android / 原生不可用时返回 false，调用方回退 [downloadApk]。
  static Future<bool> startBackgroundDownload(VersionInfo info) async {
    if (!isValidSha256Hex(info.sha256)) return false;
    if (info.apkUrl.isEmpty) return false;
    try {
      final id = await _downloadChannel.invokeMethod<int>('enqueue', {
        'urls': _downloadCandidates(info),
        'fileName': 'nongda_update_${info.versionCode}.apk',
        'versionCode': info.versionCode,
        'versionName': info.versionName,
        'sha256': info.sha256,
        'size': info.size,
      });
      return (id ?? 0) > 0;
    } catch (_) {
      return false;
    }
  }

  /// 查询后台下载任务；没有任务 / 原生不可用返回 null。
  static Future<BackgroundDownloadStatus?> backgroundStatus() async {
    try {
      final m = await _downloadChannel.invokeMapMethod<String, dynamic>('status');
      if (m == null) return null;
      final st = BackgroundDownloadStatus.fromMap(m);
      if (st.state == 'none' || st.state.isEmpty) return null;
      return st;
    } catch (_) {
      return null;
    }
  }

  /// 取消后台下载任务并删除半成品。
  static Future<void> cancelBackgroundDownload() async {
    try {
      await _downloadChannel.invokeMethod('cancel');
    } catch (_) {}
  }

  /// 调起系统安装。返回 true 表示需要用户先授予「安装未知应用」。
  static Future<bool> installApk(String path) async {
    try {
      final r = await AppInfo.channel
          .invokeMapMethod<String, dynamic>('installApk', {'path': path});
      return r?['needPermission'] == true;
    } catch (_) {
      throw UpdateException('无法打开系统安装界面');
    }
  }
}

/// 纯 Dart SHA-256（FIPS 180-4），不依赖平台通道，供更新包完整性校验使用。
class _Sha256 {
  static const List<int> _k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  int _h0 = 0x6a09e667;
  int _h1 = 0xbb67ae85;
  int _h2 = 0x3c6ef372;
  int _h3 = 0xa54ff53a;
  int _h4 = 0x510e527f;
  int _h5 = 0x9b05688c;
  int _h6 = 0x1f83d9ab;
  int _h7 = 0x5be0cd19;

  final Uint32List _w = Uint32List(64);
  final List<int> _block = List<int>.filled(64, 0);
  int _blockLen = 0;
  int _totalBytes = 0;

  static int _rotr(int x, int n) =>
      ((x >>> n) | (x << (32 - n))) & 0xffffffff;

  void add(List<int> data) {
    _totalBytes += data.length;
    var offset = 0;
    if (_blockLen > 0) {
      final take = 64 - _blockLen;
      final n = data.length < take ? data.length : take;
      for (var i = 0; i < n; i++) {
        _block[_blockLen + i] = data[i] & 0xff;
      }
      _blockLen += n;
      offset += n;
      if (_blockLen == 64) {
        _compress(_block);
        _blockLen = 0;
      }
    }
    while (data.length - offset >= 64) {
      for (var i = 0; i < 64; i++) {
        _block[i] = data[offset + i] & 0xff;
      }
      _compress(_block);
      offset += 64;
    }
    while (offset < data.length) {
      _block[_blockLen++] = data[offset++] & 0xff;
    }
  }

  void _compress(List<int> block) {
    final w = _w;
    for (var i = 0; i < 16; i++) {
      final j = i * 4;
      w[i] = ((block[j] << 24) |
              (block[j + 1] << 16) |
              (block[j + 2] << 8) |
              block[j + 3]) &
          0xffffffff;
    }
    for (var i = 16; i < 64; i++) {
      final w15 = w[i - 15];
      final w2 = w[i - 2];
      final s0 = _rotr(w15, 7) ^ _rotr(w15, 18) ^ (w15 >>> 3);
      final s1 = _rotr(w2, 17) ^ _rotr(w2, 19) ^ (w2 >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h0, b = _h1, c = _h2, d = _h3;
    var e = _h4, f = _h5, g = _h6, h = _h7;
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    _h0 = (_h0 + a) & 0xffffffff;
    _h1 = (_h1 + b) & 0xffffffff;
    _h2 = (_h2 + c) & 0xffffffff;
    _h3 = (_h3 + d) & 0xffffffff;
    _h4 = (_h4 + e) & 0xffffffff;
    _h5 = (_h5 + f) & 0xffffffff;
    _h6 = (_h6 + g) & 0xffffffff;
    _h7 = (_h7 + h) & 0xffffffff;
  }

  String hexDigest() {
    final bitLen = _totalBytes * 8;
    final padLen = _blockLen < 56 ? 56 - _blockLen : 120 - _blockLen;
    final pad = List<int>.filled(padLen, 0);
    pad[0] = 0x80;
    final lenBytes = List<int>.filled(8, 0);
    final hi = (bitLen ~/ 0x100000000) & 0xffffffff;
    final lo = bitLen & 0xffffffff;
    lenBytes[0] = (hi >>> 24) & 0xff;
    lenBytes[1] = (hi >>> 16) & 0xff;
    lenBytes[2] = (hi >>> 8) & 0xff;
    lenBytes[3] = hi & 0xff;
    lenBytes[4] = (lo >>> 24) & 0xff;
    lenBytes[5] = (lo >>> 16) & 0xff;
    lenBytes[6] = (lo >>> 8) & 0xff;
    lenBytes[7] = lo & 0xff;
    add(pad);
    add(lenBytes);
    final out = StringBuffer();
    for (final h in <int>[_h0, _h1, _h2, _h3, _h4, _h5, _h6, _h7]) {
      out.write(h.toRadixString(16).padLeft(8, '0'));
    }
    return out.toString();
  }
}
