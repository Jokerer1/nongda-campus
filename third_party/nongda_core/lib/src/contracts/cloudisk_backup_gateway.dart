import '../models/cloudisk_backup_models.dart';
import 'campus_exception.dart';

/// 云端找不到任何可用的 农大校园 备份。
///
/// 是 [CampusException] 的子类，但它**不是**异常态 —— 课表调整等场景会把它
/// 当作「还没同步过」的正常分支来兜底（用空文档继续），因此调用方通常 catch
/// 它而不是让它冒到 HTTP 层。
class CloudiskBackupNotFoundException extends CampusException {
  CloudiskBackupNotFoundException(
    List<String> listedNames, {
    String? code,
    super.cause,
    super.stackTrace,
  })  : listedNames = List<String>.unmodifiable(listedNames),
        super(
          _buildMessage(listedNames),
          code: code ?? 'backup_not_found',
        );

  static String _buildMessage(List<String> listedNames) {
    final detail = listedNames.isEmpty
        ? '云盘根目录里当前没有任何文件。'
        : '云盘根目录里有 ${listedNames.length} 个文件，但没有一个匹配 '
            'nongda-backup-*.json 或 nongda-modern-*.json：'
            '${listedNames.take(10).join('、')}';
    return '云端没有找到 农大校园 备份。请先在手机 App 里打开「设置 → 数据 → '
        '数据同步」并等待一次同步完成。\n$detail';
  }

  /// 实际在云盘根目录里看到的文件名。
  ///
  /// 必须带出来 —— 否则只能猜是「没开同步」还是「文件名不匹配」。
  final List<String> listedNames;
}

/// 超星云盘备份文档：读最新 + 写回（双轨命名与三分支仲裁）。
///
/// 语义与 `nongda-browser/worker/src/school/hunau/backup.ts` 完全对齐：
///
/// - **读**：列根目录 → 按 SYNC-ALIGN 4.2 三分支仲裁（`modern` /
///   `legacy-only` / `merged`）→ 下载（合并分支下两份都下载后合并）。
/// - **写**：文件名按 `backup['format']` 决定轨道，兼容轨**固定 `b` 槽**；
///   上传后**必须先确认新文件出现在列表里**才做同轨收敛清理（只删本轨、只删
///   严格更旧的），否则可能把所有备份删光。
/// - **写回时必须完整保留 `settings` 与其它 `localData` 字段**，只改调用方
///   指定的那一个 —— 否则用户手机上的设置会被覆盖掉。
abstract interface class CloudiskBackupGateway {
  /// 仅查看云盘最新备份的仲裁元数据（不下载文件内容）。
  ///
  /// 用于前台恢复时的轻量更新检查与写入前的乐观冲突检测；云端没有任何备份时
  /// 返回 `null`。
  Future<CloudiskBackupArbitration?> peekLatestBackup();

  /// 拉取云端最新备份，按三分支仲裁决定用哪一轨（或合并两轨）。
  ///
  /// 云端没有任何备份时抛 [CloudiskBackupNotFoundException]（带可操作提示），
  /// 调用方需要「无备份也照常工作」时自行 catch。
  Future<LoadedCloudiskBackup> readLatestBackup();

  /// 把 [backup] 写回云盘根目录。
  ///
  /// [previousSlot] 保留在签名里（便于将来恢复 A/B 轮换），当前实现固定用 `b`。
  /// [timestamp] 可选，用于在同一次双轨同步中固定相同的时间戳。
  Future<WrittenCloudiskBackup> writeBackup(
    Map<String, dynamic> backup, {
    String? previousSlot,
    DateTime? timestamp,
  });
}
