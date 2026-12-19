import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_info.dart';
import '../../core/telemetry.dart';
import '../../core/update_service.dart';
import '../../theme/app_theme.dart';

/// 更新弹窗。mandatory 时禁返回键、无「稍后」。
Future<void> showUpdateDialog(
  BuildContext context,
  VersionInfo info, {
  bool? forced,
}) {
  final must = forced ?? info.forced;
  Telemetry.track('action', page: 'update', props: {'name': 'update_dialog'});
  return showDialog<void>(
    context: context,
    barrierDismissible: !must,
    builder: (_) => _UpdateDialog(info: info, mandatory: must),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info, required this.mandatory});

  final VersionInfo info;
  final bool mandatory;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  /// 前台 Dio 下载中（兜底通道）。
  bool _foreground = false;

  /// 系统后台下载进行中（可退出 App，下载继续）。
  bool _background = false;

  /// 正在校验 sha256 / 调起安装。
  bool _installing = false;

  double? _progress;
  int _received = 0;
  int _total = 0;
  String? _error;
  String? _notice;
  Timer? _poll;

  bool get _busy => _foreground || _background || _installing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncBackground());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

  void _applyStatus(BackgroundDownloadStatus st) {
    _received = st.bytesDownloaded;
    _total = st.totalBytes > 0 ? st.totalBytes : widget.info.size;
    _progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0).toDouble() : null;
  }

  /// 打开弹窗时接续已有后台任务：进行中 → 接上轮询；已完成 → 直接校验安装。
  Future<void> _syncBackground() async {
    final st = await UpdateService.backgroundStatus();
    if (!mounted) return;
    if (st == null || st.versionCode != widget.info.versionCode) return;
    if (st.running || st.paused) {
      setState(() {
        _background = true;
        _error = null;
        _applyStatus(st);
      });
      _startPolling();
      return;
    }
    if (st.successful) {
      setState(() {
        _applyStatus(st);
        _background = false;
        _notice = '下载完成，点「立即更新」开始安装。';
      });
      return;
    }
    if (st.failed) {
      setState(() {
        _error = '上次后台下载失败，请重试';
      });
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _pollBackground());
  }

  Future<void> _pollBackground() async {
    if (!_background) return;
    final st = await UpdateService.backgroundStatus();
    if (!mounted || !_background) return;
    if (st == null || st.versionCode != widget.info.versionCode) {
      _poll?.cancel();
      setState(() {
        _background = false;
        _error = '后台下载任务已丢失，请重试';
      });
      return;
    }
    if (st.running || st.paused) {
      setState(() => _applyStatus(st));
      return;
    }
    _poll?.cancel();
    if (st.successful) {
      // 后台下载完成后不自动跳系统安装页，等用户点「立即更新」再安装。
      setState(() {
        _applyStatus(st);
        _background = false;
        _notice = '下载完成，点「立即更新」开始安装。';
      });
    } else {
      setState(() {
        _background = false;
        _error = '后台下载失败，请检查网络后重试';
      });
    }
  }

  /// 后台下载完成后的统一收尾：校验 sha256 → 校验签名 → 调起系统安装。
  Future<void> _installBackground(BackgroundDownloadStatus st) async {
    final info = widget.info;
    if (!info.isValidSha256) {
      if (!mounted) return;
      setState(() {
        _background = false;
        _installing = false;
        _notice = null;
        _error = '安装包缺少有效的 SHA-256 校验值，无法安装';
      });
      return;
    }
    final path = st.path;
    if (path.isEmpty || !File(path).existsSync()) {
      if (!mounted) return;
      setState(() {
        _background = false;
        _error = '安装包文件丢失，请重试';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _background = false;
      _installing = true;
      _error = null;
      _notice = '正在校验安装包…';
    });
    final ok = await UpdateService.verifyApkSha256(path, info.sha256);
    if (!mounted) return;
    if (!ok) {
      try {
        await File(path).delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _installing = false;
        _notice = null;
        _error = '安装包校验失败，请重试';
      });
      return;
    }
    setState(() => _notice = '正在校验安装包签名…');
    final signerOk = await UpdateService.verifyApkSigner(path);
    if (!mounted) return;
    if (!signerOk) {
      try {
        final f = File(path);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _installing = false;
        _notice = null;
        _error = '安装包签名与当前应用不一致，已取消安装';
      });
      return;
    }
    Telemetry.track('action', page: 'update', ok: true,
        props: {'name': 'update_download_ok'});
    Telemetry.track('action', page: 'update', props: {'name': 'update_install_start'});
    try {
      final needPermission = await UpdateService.installApk(path);
      if (!mounted) return;
      setState(() {
        _installing = false;
        _notice = needPermission
            ? '已打开「安装未知应用」权限设置，授权后请回来再点「立即更新」。'
            : '已打开系统安装界面，请按提示完成安装。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _notice = null;
        _error = '无法打开系统安装界面';
      });
    }
  }

  Future<void> _cancelBackground() async {
    _poll?.cancel();
    await UpdateService.cancelBackgroundDownload();
    if (!mounted) return;
    setState(() {
      _background = false;
      _progress = null;
      _received = 0;
      _total = 0;
      _error = null;
      _notice = '已取消下载';
    });
  }

  Future<void> _start() async {
    if (_busy) return;
    if (!widget.info.isValidSha256) {
      setState(() {
        _error = '安装包缺少有效的 SHA-256 校验值，无法更新';
        _notice = null;
      });
      return;
    }
    if (widget.info.apkUrl.isEmpty) {
      setState(() {
        _error = '安装包地址无效';
        _notice = null;
      });
      return;
    }
    setState(() {
      _error = null;
      _notice = null;
    });
    Telemetry.track('action', page: 'update', props: {'name': 'update_click'});
    Telemetry.track('update_download', page: 'update', props: {
      'versionName': widget.info.versionName,
      'versionCode': widget.info.versionCode,
      'apkUrl': widget.info.apkUrl,
    });
    unawaited(Telemetry.flush());

    // 1) 已有同版本后台任务：进行中接上轮询，已完成直接校验安装（不重复下载）。
    final existing = await UpdateService.backgroundStatus();
    if (!mounted) return;
    if (existing != null && existing.versionCode == widget.info.versionCode) {
      if (existing.successful) {
        await _installBackground(existing);
        return;
      }
      if (existing.running || existing.paused) {
        setState(() {
          _background = true;
          _applyStatus(existing);
        });
        _startPolling();
        return;
      }
    }

    // 2) 默认走加速的前台并行下载（4 线程分片；退后台可能被系统暂停）。
    //    不再启动 DownloadManager 单连接后台任务；失败时照旧在弹窗里显示错误。
    await _foregroundDownload();
  }

  Future<void> _foregroundDownload() async {
    setState(() {
      _foreground = true;
      _error = null;
      _notice = null;
      _progress = 0;
      _received = 0;
      _total = widget.info.size;
    });
    try {
      final path = await _prepareApk();
      if (!mounted) return;
      setState(() => _notice = '正在校验安装包签名…');
      final signerOk = await UpdateService.verifyApkSigner(path);
      if (!mounted) return;
      if (!signerOk) {
        try {
          final f = File(path);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          _foreground = false;
          _notice = null;
          _error = '安装包签名与当前应用不一致，已取消安装';
        });
        return;
      }
      Telemetry.track('action', page: 'update', ok: true,
          props: {'name': 'update_download_ok'});
      Telemetry.track('action', page: 'update', props: {'name': 'update_install_start'});
      final needPermission = await UpdateService.installApk(path);
      if (!mounted) return;
      setState(() {
        _foreground = false;
        if (needPermission) {
          _notice = '已打开「安装未知应用」权限设置，授权后请回来再点「立即更新」。';
        } else {
          _notice = '已打开系统安装界面，请按提示完成安装。';
        }
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _foreground = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _foreground = false;
        _error = '更新失败，请重试';
      });
    }
  }

  /// 下载并校验 sha256；上次已下载且校验通过的包直接复用。
  Future<String> _prepareApk() async {
    final info = widget.info;
    if (!info.isValidSha256) {
      throw UpdateException('安装包缺少有效的 SHA-256 校验值，无法更新');
    }
    if (info.apkUrl.isEmpty) {
      throw UpdateException('安装包地址无效');
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/nongda_update.apk');
    if (file.existsSync()) {
      final sizeOk = info.size <= 0 || file.lengthSync() == info.size;
      if (sizeOk &&
          await UpdateService.verifyApkSha256(file.path, info.sha256)) {
        return file.path;
      }
      try {
        await file.delete();
      } catch (_) {}
    }
    final downloaded = await UpdateService.downloadApk(
      info,
      onProgress: (received, total) {
        if (!mounted) return;
        setState(() {
          _received = received;
          _total = total > 0 ? total : info.size;
          _progress = _total > 0 ? (received / _total).clamp(0.0, 1.0) : null;
        });
      },
    );
    if (!await UpdateService.verifyApkSha256(downloaded.path, info.sha256)) {
      try {
        if (downloaded.existsSync()) await downloaded.delete();
      } catch (_) {}
      throw UpdateException('安装包校验失败，请重试');
    }
    return downloaded.path;
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final percent = _progress == null ? null : (_progress! * 100).clamp(0, 100).toInt();
    return PopScope(
      canPop: !widget.mandatory,
      child: AlertDialog(
        backgroundColor: Pal.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: Pal.rule),
        ),
        titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
        contentPadding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '发现新版本 ${info.versionName}',
              style: displaySerif(size: 22, color: Pal.ink),
            ),
            const SizedBox(height: 6),
            Text(
              '当前版本 ${AppInfo.versionName}',
              style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.5,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (info.changelog.isNotEmpty)
                  for (final line in info.changelog)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 7, right: 8),
                            child: SizedBox(
                              width: 4,
                              height: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Pal.accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              line,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.5,
                                color: Pal.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                if (info.sizeText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '安装包 ${info.sizeText}',
                    style: const TextStyle(fontSize: 12, color: Pal.inkSoft),
                  ),
                ],
                if (widget.mandatory) ...[
                  const SizedBox(height: 8),
                  const Text(
                    '此版本为必要更新，请完成更新后继续使用。',
                    style: TextStyle(fontSize: 12, color: Pal.accent),
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: 16),
                  if (_progress != null)
                    LinearProgressIndicator(
                      value: _progress,
                      minHeight: 3,
                      backgroundColor: Pal.ruleSoft,
                      valueColor: const AlwaysStoppedAnimation<Color>(Pal.accent),
                    )
                  else
                    const LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: Pal.ruleSoft,
                      valueColor: AlwaysStoppedAnimation<Color>(Pal.accent),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    '${percent ?? 0}% · ${_mb(_received)} MB / ${_mb(_total)} MB',
                    style: const TextStyle(fontSize: 12, color: Pal.inkSoft),
                  ),
                  if (_background) ...[
                    const SizedBox(height: 4),
                    const Text(
                      '后台下载中：可退出或划掉应用，下载会继续；完成后回到这里点「立即更新」安装。',
                      style: TextStyle(fontSize: 12, height: 1.4, color: Pal.inkSoft),
                    ),
                  ],
                  if (_foreground) ...[
                    const SizedBox(height: 4),
                    const Text(
                      '正在加速下载（4 线程分片）',
                      style: TextStyle(fontSize: 12, height: 1.4, color: Pal.inkSoft),
                    ),
                  ],
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _notice!,
                    style: const TextStyle(fontSize: 12, height: 1.4, color: Pal.inkSoft),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: const TextStyle(fontSize: 12, height: 1.4, color: Pal.accent),
                  ),
                ],
              ],
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        actions: [
          if (!widget.mandatory)
            TextButton(
              onPressed: _foreground
                  ? null
                  : () {
                      Telemetry.track('action', page: 'update',
                          props: {'name': 'update_later'});
                      Navigator.of(context).pop();
                    },
              style: TextButton.styleFrom(foregroundColor: Pal.inkSoft),
              child: const Text('稍后'),
            ),
          if (_background)
            TextButton(
              onPressed: _cancelBackground,
              style: TextButton.styleFrom(foregroundColor: Pal.accent),
              child: const Text('取消下载'),
            ),
          TextButton(
            onPressed: _busy ? null : _start,
            style: TextButton.styleFrom(
              backgroundColor: Pal.accent,
              foregroundColor: Pal.paper,
              disabledBackgroundColor: Pal.rule,
            ),
            child: Text(_busy ? '更新中…' : '立即更新'),
          ),
        ],
      ),
    );
  }
}
