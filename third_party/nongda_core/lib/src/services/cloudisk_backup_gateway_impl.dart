import 'dart:convert';

import '../contracts/campus_exception.dart';
import '../contracts/cloudisk_backup_gateway.dart';
import '../contracts/cloudisk_gateway.dart';
import '../contracts/host_ports.dart';
import '../models/cloudisk_backup_models.dart';
import 'cloudisk_backup_rules.dart';

/// [CloudiskBackupGateway] 的实现：组合 [CloudiskGateway] 完成双轨备份读写。
///
/// 设计取舍：**不自己发 HTTP**，只把 [CloudiskGateway] 的
/// `listRes` / `uploadJson` / `downloadBytes` / `deleteRes` 编排成备份语义。
/// 这样会话获取、401 重试、passport 跳转判定等全都留在云盘网关内部，
/// 不会出现第二套会话逻辑。
class CloudiskBackupGatewayImpl implements CloudiskBackupGateway {
  CloudiskBackupGatewayImpl({
    required CloudiskGateway cloudisk,
    CampusLogger? logger,
    int listPageSize = defaultListPageSize,
    int maxListPages = defaultMaxListPages,
  })  : _cloudisk = cloudisk,
        _logger = logger,
        _listPageSize = listPageSize,
        _maxListPages = maxListPages;

  /// 列目录时的单页大小（与 TS 侧 `LIST_PAGE_SIZE` 一致）。
  static const int defaultListPageSize = 60;

  /// 列目录最多翻几页（与 TS 侧 `MAX_LIST_PAGES` 一致）。
  static const int defaultMaxListPages = 5;

  final CloudiskGateway _cloudisk;
  final CampusLogger? _logger;
  final int _listPageSize;
  final int _maxListPages;

  @override
  Future<CloudiskBackupArbitration?> peekLatestBackup() async {
    final session = await _cloudisk.ensureSession();
    final entries = await _listAllBackupEntries(session.rootDirId);
    return CloudiskBackupRules.decide(
      CloudiskBackupRules.pickLatest(entries, CloudiskBackupTrack.modern),
      CloudiskBackupRules.pickLatest(entries, CloudiskBackupTrack.legacy),
    );
  }

  @override
  Future<LoadedCloudiskBackup> readLatestBackup() async {
    final session = await _cloudisk.ensureSession();
    final entries = await _listAllBackupEntries(session.rootDirId);

    final decision = CloudiskBackupRules.decide(
      CloudiskBackupRules.pickLatest(entries, CloudiskBackupTrack.modern),
      CloudiskBackupRules.pickLatest(entries, CloudiskBackupTrack.legacy),
    );
    if (decision == null) {
      final names = entries.map((e) => e.name).toList(growable: false);
      _logger?.call(
        CampusLogLevel.warning,
        'Cloudisk backup not found, listed ${names.length} file(s)',
      );
      throw CloudiskBackupNotFoundException(names);
    }

    final counts = CloudiskBackupRules.countByTrack(entries);
    final retained = CloudiskBackupRetained(
      keepCount: CloudiskBackupFormat.defaultKeepCount,
      modern: counts.modern,
      legacy: counts.legacy,
    );

    final modernEntry = decision.modern;
    final legacyEntry = decision.legacy;
    final Map<String, dynamic> backup;
    final List<String> sources;

    switch (decision.branch) {
      case CloudiskBackupBranch.modern:
        backup = await _downloadDocument(modernEntry!, session.puid);
        sources = <String>[modernEntry.name];
      case CloudiskBackupBranch.legacyOnly:
        backup = await _downloadDocument(legacyEntry!, session.puid);
        sources = <String>[legacyEntry.name];
      case CloudiskBackupBranch.merged:
        // 两轨都在且兼容轨更新（老设备改过基础设置）→ 都拉，智能合并
        final modern = await _downloadDocument(modernEntry!, session.puid);
        final legacy = await _downloadDocument(legacyEntry!, session.puid);
        backup = CloudiskBackupRules.merge(modern, legacy);
        sources = <String>[modernEntry.name, legacyEntry.name];
    }

    // entry/track/stamp 反映「实际采用的轨道」：合并分支以现代轨为主体
    // （合并结果 format 也是 modern），所以 stamp 取现代轨，与 entry.name 自洽；
    // 兼容轨那份更新的 stamp 单独放在 legacyStamp 里。
    final usesLegacy = decision.branch == CloudiskBackupBranch.legacyOnly;
    final effectiveEntry = usesLegacy ? legacyEntry! : modernEntry!;
    final track =
        usesLegacy ? CloudiskBackupTrack.legacy : CloudiskBackupTrack.modern;
    final stamp = usesLegacy ? decision.legacyStamp : decision.modernStamp;

    _logger?.call(
      CampusLogLevel.info,
      'Cloudisk backup loaded: branch=${decision.branch.wireName} '
          'file=${effectiveEntry.name} sources=${sources.join(",")} '
          'retained(modern=${retained.modern}, legacy=${retained.legacy})',
    );

    return LoadedCloudiskBackup(
      backup: backup,
      entry: effectiveEntry,
      track: track,
      branch: decision.branch,
      stamp: stamp,
      slot: CloudiskBackupRules.parseFileName(effectiveEntry.name)?.slot ?? 'b',
      modern: modernEntry,
      legacy: legacyEntry,
      sources: sources,
      retained: retained,
      modernStamp: modernEntry == null ? null : decision.modernStamp,
      legacyStamp: legacyEntry == null ? null : decision.legacyStamp,
    );
  }

  @override
  Future<WrittenCloudiskBackup> writeBackup(
    Map<String, dynamic> backup, {
    String? previousSlot,
    DateTime? timestamp,
  }) async {
    // previousSlot 保留在签名里（便于将来恢复 A/B 轮换），但当前固定用 b。
    final session = await _cloudisk.ensureSession();

    // 保留调用方声明的 format：调用方会先后写现代轨与兼容轨，若这里强行改成
    // nongda-backup，两份文件都会被识别成兼容轨，手机端与 server 的仲裁逻辑
    // 就错乱了。
    final requestedTrack = backup['format'] == CloudiskBackupFormat.modern
        ? CloudiskBackupTrack.modern
        : CloudiskBackupTrack.legacy;
    final now = timestamp ?? DateTime.now();

    // 先列一次目录：既要确认文件名不冲突，也为稍后的收敛清理省一次往返。
    // 列目录失败不阻塞写入 —— 备份写进去比清理更重要，清理可以下次再说。
    List<CloudiskEntry>? preListed;
    try {
      preListed = await _listAllBackupEntries(session.rootDirId);
    } on CampusException catch (error) {
      _logger?.call(
        CampusLogLevel.warning,
        'Cloudisk backup pre-list failed, writing with plain timestamp: '
            '${error.message}',
      );
    }

    // stamp 只精确到秒，同一秒内连写两次会撞名。撞名时后移时间戳，
    // 保证「文件名唯一 + stamp 单调递增」，否则收敛清理永远只看得到 1 份。
    final filename = preListed == null
        ? CloudiskBackupRules.buildFileName(requestedTrack, now)
        : CloudiskBackupRules.buildUniqueFileName(
            requestedTrack,
            now,
            preListed.map((e) => e.name).toSet(),
          );

    // 保留 settings / 其它 localData 字段，只覆盖 format/version/exportedAt。
    final document = Map<String, dynamic>.from(backup)
      ..['format'] = requestedTrack == CloudiskBackupTrack.modern
          ? CloudiskBackupFormat.modern
          : CloudiskBackupFormat.legacy
      ..['version'] = CloudiskBackupFormat.version
      ..['exportedAt'] = now.toUtc().toIso8601String();
    final bytes = utf8.encode(jsonEncode(document));

    final uploaded = await _cloudisk.uploadJson(
      folderId: session.rootDirId,
      filename: filename,
      bytes: bytes,
    );
    final resid = '${uploaded['resid'] ?? ''}';
    if (resid.isEmpty) {
      throw const CampusException('上传回执缺少 resid');
    }

    var pruneSkippedReason = <String>[];
    final pruned = <String>[];
    try {
      final entries = await _listAllBackupEntries(session.rootDirId);
      // ⚠️ 清理是**破坏性**操作，必须先确认刚上传的文件已经出现在列表里。
      // 如果列表里看不到它（索引延迟 / 服务端改了 id），就千万别删 ——
      // 否则可能把旧文件删了、新文件又不算数，结果一份备份都不剩。
      final newFileVisible = entries.any(
        (item) => item.id == resid || item.name == filename,
      );
      if (!newFileVisible) {
        _logger?.call(
          CampusLogLevel.warning,
          'Cloudisk backup prune skipped: uploaded file $filename (resid=$resid) '
              'is not visible in listing; refusing to delete anything',
        );
        pruneSkippedReason = <String>['new_file_not_visible'];
      } else {
        // 分轨挑选：只删本轨、且只删**严格更旧**的。跨轨删除会把另一条轨道的
        // 备份删光 —— 两轨仲裁就永远走不到合并分支了。
        final stale = CloudiskBackupRules.pickStale(
          entries,
          keepResid: resid,
          track: requestedTrack,
          keepCount: CloudiskBackupFormat.defaultKeepCount,
        );
        for (final item in stale) {
          try {
            await _cloudisk.deleteRes(
              resid: item.id,
              encryptedId: item.encryptedId,
              puid: session.puid,
            );
            pruned.add(item.name);
          } on CampusException catch (error) {
            // 单个删除失败不影响整体
            _logger?.call(
              CampusLogLevel.warning,
              'Cloudisk backup prune failed for ${item.name}: ${error.message}',
            );
          }
        }
      }
    } on CampusException catch (error) {
      pruneSkippedReason = <String>['list_failed: ${error.message}'];
      _logger?.call(
        CampusLogLevel.warning,
        'Cloudisk backup prune skipped: ${error.message}',
      );
    }

    _logger?.call(
      CampusLogLevel.info,
      'Cloudisk backup written: $filename (${bytes.length} bytes, '
          'track=${requestedTrack.wireName}, pruned=${pruned.length})',
    );

    return WrittenCloudiskBackup(
      filename: filename,
      resid: resid,
      encryptedId: '${uploaded['encryptedId'] ?? ''}',
      track: requestedTrack,
      pruned: pruned,
      pruneSkippedReason:
          pruneSkippedReason.isEmpty ? null : pruneSkippedReason.join('; '),
      bytes: bytes.length,
    );
  }

  /// 翻页取全根目录条目（与 TS 侧 `listBackupEntries` 一致）。
  Future<List<CloudiskEntry>> _listAllBackupEntries(String folderId) async {
    final all = <CloudiskEntry>[];
    for (var page = 1; page <= _maxListPages; page++) {
      final result = await _cloudisk.listRes(
        parentId: folderId,
        page: page,
        size: _listPageSize,
      );
      all.addAll(result.entries.map(CloudiskEntry.fromRaw));
      if (result.entries.length >= result.totalCount ||
          result.entries.length < _listPageSize) {
        break;
      }
    }
    return all;
  }

  /// 下载并解析一份备份文件。
  Future<Map<String, dynamic>> _downloadDocument(
    CloudiskEntry entry,
    String puid,
  ) async {
    final session = await _cloudisk.ensureSession();
    final bytes = await _cloudisk.downloadBytes(
      resid: entry.id,
      encryptedId: entry.encryptedId,
      puid: entry.puid.isNotEmpty ? entry.puid : puid,
      folderId: session.rootDirId,
    );

    final Object? parsed;
    try {
      parsed = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (error) {
      throw CampusException(
        '云端备份 ${entry.name} 不是合法 JSON，已中止（不会覆盖它）',
        cause: error,
      );
    }
    if (parsed is! Map) {
      throw CampusException('云端备份 ${entry.name} 结构异常，已中止');
    }
    final backup = parsed.map((k, v) => MapEntry<String, dynamic>('$k', v));
    if (!CloudiskBackupFormat.isSupported(backup['format'])) {
      throw CampusException(
        '云端文件 ${entry.name} 的 format 是 ${backup['format']}，'
        '不是支持的备份格式（${CloudiskBackupFormat.legacy} 或 '
        '${CloudiskBackupFormat.modern}）',
      );
    }

    _logger?.call(
      CampusLogLevel.info,
      'Cloudisk backup downloaded: ${entry.name} (${bytes.length} bytes, '
          'localDataKeys=${(backup['localData'] is Map) ? (backup['localData'] as Map).keys.join(',') : ''})',
    );
    return backup;
  }
}
