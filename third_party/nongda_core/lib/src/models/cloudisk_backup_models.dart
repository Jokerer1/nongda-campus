import 'package:meta/meta.dart';

/// 备份所属的轨道。
///
/// - `modern`：全量文档 `nongda-modern-{stamp}.json`；
/// - `legacy`：兼容文档 `nongda-backup-{a|b}-{stamp}.json`（手机端旧版本可读）。
///
/// 命名与 `nongda-browser/worker/src/school/hunau/cloudisk.ts` 的
/// `BackupTrack` 逐字对齐。
enum CloudiskBackupTrack {
  legacy('legacy'),
  modern('modern');

  const CloudiskBackupTrack(this.wireName);

  /// 序列化时用的字符串（与 TS 侧 `'legacy' | 'modern'` 一致）。
  final String wireName;
}

/// 备份文档的 `format` 字段取值。
class CloudiskBackupFormat {
  CloudiskBackupFormat._();

  /// 兼容轨（手机端旧版本）文档标记。
  static const String legacy = 'nongda-backup';

  /// 现代轨（全量）文档标记。
  static const String modern = 'nongda-modern';

  /// 备份文档版本号（当前只有 1）。
  static const int version = 1;

  /// 每轨各自收敛保留的份数（对齐原版 `CloudBackupManager.defaultKeepCount`）。
  static const int defaultKeepCount = 3;

  /// 兼容轨文件名前缀。
  static const String legacyFilePrefix = 'nongda-backup-';

  /// 现代轨文件名前缀。
  static const String modernFilePrefix = 'nongda-modern-';

  /// 是否为受支持的备份文档标记。
  static bool isSupported(Object? format) =>
      format == legacy || format == modern;
}

/// 云盘目录里的一个条目（已归一化出备份逻辑需要的字段）。
///
/// 对应 TS 侧 `CloudiskEntry`；`raw` 保留服务端原始字段，便于诊断。
@immutable
class CloudiskEntry {
  const CloudiskEntry({
    required this.raw,
    required this.name,
    required this.id,
    required this.encryptedId,
    required this.puid,
  });

  /// 从 `listRes` 的条目构造。缺字段时用空串兜底（与 TS 侧一致）。
  factory CloudiskEntry.fromRaw(Map<String, dynamic> raw) {
    String str(Object? value) => value == null ? '' : '$value';
    return CloudiskEntry(
      raw: raw,
      name: str(raw['name']),
      id: str(raw['id']),
      encryptedId: str(raw['encryptedId']),
      puid: str(raw['puid']),
    );
  }

  /// 服务端原始条目（字段原样透传）。
  final Map<String, dynamic> raw;
  final String name;

  /// 云盘资源 id。
  final String id;

  /// 云盘加密 id。
  final String encryptedId;
  final String puid;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'id': id,
        'encryptedId': encryptedId,
        'puid': puid,
      };
}

/// 备份文件名解析结果。
///
/// 现代轨没有槽位字母，沿用历史上的 `slot: 'b'`（手机端现代轨固定槽 b）。
@immutable
class CloudiskBackupFileInfo {
  const CloudiskBackupFileInfo({
    required this.slot,
    required this.stamp,
    required this.track,
  });

  final String slot;
  final String stamp;
  final CloudiskBackupTrack track;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'slot': slot,
        'stamp': stamp,
        'format': track.wireName,
      };
}

/// SYNC-ALIGN 4.2 三分支仲裁的走向。
enum CloudiskBackupBranch {
  /// 现代轨存在，且兼容轨不存在或现代轨更新 → 只拉现代轨。
  modern('modern'),

  /// 仅兼容轨存在（老用户升级）→ 拉兼容轨。
  legacyOnly('legacy-only'),

  /// 两轨都在且兼容轨更新 → 都拉再合并。
  merged('merged');

  const CloudiskBackupBranch(this.wireName);

  final String wireName;
}

/// 每条轨道当前在云端保留的份数。
@immutable
class CloudiskBackupRetained {
  const CloudiskBackupRetained({
    required this.keepCount,
    required this.modern,
    required this.legacy,
  });

  /// 每条轨道最多保留的份数（原版 `defaultKeepCount`）。
  final int keepCount;
  final int modern;
  final int legacy;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'keepCount': keepCount,
        'modern': modern,
        'legacy': legacy,
      };
}

/// 三分支仲裁结果（纯函数 [CloudiskBackupArbitration.decide] 的产物）。
@immutable
class CloudiskBackupArbitration {
  const CloudiskBackupArbitration({
    required this.branch,
    required this.modern,
    required this.legacy,
    required this.modernStamp,
    required this.legacyStamp,
  });

  final CloudiskBackupBranch branch;
  final CloudiskEntry? modern;
  final CloudiskEntry? legacy;
  final String modernStamp;
  final String legacyStamp;

  /// 双轨中最新的时间戳（用于轻量对比远端是否有更新）。
  String get latestStamp =>
      modernStamp.compareTo(legacyStamp) >= 0 ? modernStamp : legacyStamp;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'branch': branch.wireName,
        'modern': modern?.name,
        'legacy': legacy?.name,
        'modernStamp': modernStamp,
        'legacyStamp': legacyStamp,
      };
}

/// 拉取仲裁后的一份可用备份。
@immutable
class LoadedCloudiskBackup {
  const LoadedCloudiskBackup({
    required this.backup,
    required this.entry,
    required this.track,
    required this.branch,
    required this.stamp,
    required this.slot,
    this.modern,
    this.legacy,
    required this.sources,
    required this.retained,
    required this.modernStamp,
    required this.legacyStamp,
  });

  /// 实际采用的备份文档（合并分支下是合并结果）。
  final Map<String, dynamic> backup;

  /// 实际采用的轨道对应的云端条目。
  final CloudiskEntry entry;

  /// 仲裁后实际采用的轨道。
  final CloudiskBackupTrack track;

  /// 仲裁走的分支。
  final CloudiskBackupBranch branch;

  /// 实际采用的备份的 stamp（与 [entry] 的文件名自洽）。
  final String stamp;

  /// 兼容字段：[entry] 的槽位（现代轨固定为 `b`）。
  final String slot;

  /// 现代轨最新备份（存在时给出，供调用方诊断/二次合并）。
  final CloudiskEntry? modern;

  /// 兼容轨最新备份（存在时给出）。
  final CloudiskEntry? legacy;

  /// 实际下载并参与合并的文件名（合并分支有两个）。
  final List<String> sources;

  /// 云端当前每条轨道各保留几份。
  final CloudiskBackupRetained retained;

  /// 现代轨最新 stamp，缺失轨为 `null`。
  final String? modernStamp;

  /// 兼容轨最新 stamp，缺失轨为 `null`。
  final String? legacyStamp;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fileName': entry.name,
        'slot': slot,
        'format': track.wireName,
        'branch': branch.wireName,
        'stamp': stamp,
        'sources': sources,
        'retained': retained.toJson(),
        'stamps': <String, Object?>{
          'modern': modernStamp,
          'legacy': legacyStamp,
        },
        'exportedAt': backup['exportedAt'],
      };
}

/// 写回备份的结果。
@immutable
class WrittenCloudiskBackup {
  const WrittenCloudiskBackup({
    required this.filename,
    required this.resid,
    required this.encryptedId,
    required this.track,
    required this.pruned,
    required this.pruneSkippedReason,
    required this.bytes,
  });

  /// 写入的文件名。
  final String filename;

  /// 服务端回执的 resid。
  final String resid;

  /// 服务端回执的 encryptedId（可能为空串）。
  final String encryptedId;

  /// 实际写入的轨道。
  final CloudiskBackupTrack track;

  /// 本次同轨收敛删掉的旧文件名（跨轨永不删）。
  final List<String> pruned;

  /// 收敛清理被跳过的原因（`null` 表示正常清理过）。
  ///
  /// 最典型的是 `new_file_not_visible`：上传成功但列表里看不到刚传的文件，
  /// 此时**绝不能删**，否则可能把仅存的备份全删光。
  final String? pruneSkippedReason;

  /// 写入的字节数。
  final int bytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fileName': filename,
        'resid': resid,
        'format': track.wireName,
        'pruned': pruned,
        'pruneSkippedReason': pruneSkippedReason,
        'bytes': bytes,
      };
}
