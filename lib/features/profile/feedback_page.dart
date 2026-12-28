import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/app_info.dart';
import '../../core/feedback_service.dart';
import '../../core/telemetry.dart';
import '../../theme/app_theme.dart';

/// 反馈问题：单页表单 + 我的反馈列表。无网络时保留表单内容。
class FeedbackPage extends StatefulWidget {
  const FeedbackPage({super.key, this.page = 'profile'});

  /// 进入来源页面 key（如 profile），随反馈自动附带。
  final String page;

  @override
  State<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<FeedbackPage> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  final _contact = TextEditingController();

  final List<Uint8List> _images = [];
  bool _attachLogs = true;
  bool _attachIdentity = false;
  bool _submitting = false;
  bool _picking = false;
  bool _contactLoaded = false;

  List<FeedbackItem> _items = const [];
  bool _mineLoading = false;
  String? _mineError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_contactLoaded) return;
    _contactLoaded = true;
    _restoreContact();
    unawaited(_loadMine());
  }

  Future<void> _restoreContact() async {
    try {
      final store = CampusScope.of(context).store;
      final saved = await store.getString('nongda.feedback.contact');
      if (saved != null && saved.isNotEmpty && _contact.text.isEmpty && mounted) {
        _contact.text = saved;
        final savedTitle = await store.getString('nongda.feedback.title');
        if (savedTitle != null && _title.text.isEmpty) _title.text = savedTitle;
      }
    } catch (_) {}
  }

  Future<void> _loadMine() async {
    if (_mineLoading) return;
    setState(() {
      _mineLoading = true;
      _mineError = null;
    });
    try {
      final list = await FeedbackService.fetchMine();
      if (!mounted) return;
      setState(() {
        _items = list;
        _mineLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _mineLoading = false;
        _mineError = '反馈记录加载失败，下拉重试';
      });
    }
  }

  Future<void> _pickImage() async {
    if (_images.length >= 2 || _picking) return;
    setState(() => _picking = true);
    try {
      final b64 = await AppInfo.channel.invokeMethod<String>('pickImage');
      if (!mounted) return;
      if (b64 == null || b64.isEmpty) {
        setState(() => _picking = false);
        return;
      }
      final bytes = base64Decode(b64);
      if (bytes.length > 1024 * 1024) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('图片过大（超过 1MB），请换一张')),
          );
        }
      } else {
        setState(() => _images.add(bytes));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('选择图片失败')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final desc = _desc.text.trim();
    if (desc.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写问题描述')),
      );
      return;
    }
    final controller = CampusScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final title = _title.text.trim().isEmpty
        ? (desc.length > 20 ? desc.substring(0, 20) : desc)
        : _title.text.trim();
    final contact = _contact.text.trim();
    setState(() => _submitting = true);
    try {
      final receipt = await FeedbackService.submit(
        title: title,
        description: desc,
        contact: contact,
        studentId: _attachIdentity ? controller.username : '',
        name: _attachIdentity ? controller.realName : '',
        page: widget.page,
        images: _images,
        attachLogs: _attachLogs,
        attachIdentity: _attachIdentity,
      );
      if (!mounted) return;
      Telemetry.track('action', page: 'feedback', ok: true,
          props: {'name': 'feedback_submit', 'images': _images.length});
      // 记住联系方式（只存本地）。
      try {
        await controller.store.setString('nongda.feedback.contact', contact);
        await controller.store.setString('nongda.feedback.title', _title.text.trim());
      } catch (_) {}
      _title.clear();
      _desc.clear();
      if (mounted) {
        setState(() {
          _images.clear();
          _submitting = false;
        });
      }
      messenger.showSnackBar(
        SnackBar(content: Text('已提交，回执 $receipt')),
      );
      await _loadMine();
    } catch (e) {
      if (!mounted) return;
      Telemetry.track('action', page: 'feedback', ok: false,
          props: {'name': 'feedback_submit'});
      setState(() => _submitting = false);
      messenger.showSnackBar(
        SnackBar(content: Text(e is FeedbackException ? e.message : '提交失败，请检查网络后重试')),
      );
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _contact.dispose();
    super.dispose();
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 14, color: Pal.inkFaint),
        filled: true,
        fillColor: Pal.panel,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: Pal.rule),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: Pal.accent),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Pal.paper,
      appBar: AppBar(
        backgroundColor: Pal.paper,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: Pal.ink,
        title: Text(
          '反馈问题',
          style: displaySerif(size: 20, color: Pal.ink),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadMine,
        color: Pal.accent,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const Text('标题（选填）',
                style: TextStyle(fontSize: 12, color: Pal.inkSoft)),
            const SizedBox(height: 6),
            TextField(
              controller: _title,
              maxLength: 40,
              style: const TextStyle(fontSize: 14, color: Pal.ink),
              decoration: _dec('一句话概括，默认取描述前 20 字').copyWith(counterText: ''),
            ),
            const SizedBox(height: 14),
            const Text('问题描述（必填）',
                style: TextStyle(fontSize: 12, color: Pal.inkSoft)),
            const SizedBox(height: 6),
            TextField(
              controller: _desc,
              maxLines: 6,
              minLines: 4,
              maxLength: 1000,
              style: const TextStyle(fontSize: 14, height: 1.5, color: Pal.ink),
              decoration: _dec('遇到了什么问题？在哪个页面？提示了什么？').copyWith(counterText: ''),
            ),
            const SizedBox(height: 14),
            const Text('联系方式（选填）',
                style: TextStyle(fontSize: 12, color: Pal.inkSoft)),
            const SizedBox(height: 6),
            TextField(
              controller: _contact,
              style: const TextStyle(fontSize: 14, color: Pal.ink),
              decoration: _dec('QQ / 微信 / 邮箱，方便我们回复你'),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _images.length >= 2 || _picking ? null : _pickImage,
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: Text(_picking ? '选择中…' : '附加截图（${_images.length}/2）'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Pal.accent,
                    side: const BorderSide(color: Pal.rule),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ],
            ),
            if (_images.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < _images.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.memory(
                              _images[i],
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: GestureDetector(
                              onTap: () => setState(() => _images.removeAt(i)),
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                color: Pal.accent,
                                child: const Icon(Icons.close,
                                    size: 14, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            CheckboxListTile(
              value: _attachIdentity,
              onChanged: (v) => setState(() => _attachIdentity = v ?? false),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: Pal.accent,
              title: const Text(
                '附带学号与姓名（默认关闭，仅用于账号定位）',
                style: TextStyle(fontSize: 12),
              ),
            ),
            CheckboxListTile(
              value: _attachLogs,
              onChanged: (v) => setState(() => _attachLogs = v ?? true),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: Pal.accent,
              title: const Text(
                '附带最近错误日志',
                style: TextStyle(fontSize: 14, color: Pal.ink),
              ),
              subtitle: const Text(
                '不含密码与登录凭据，仅帮助定位问题',
                style: TextStyle(fontSize: 12, color: Pal.inkFaint),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: _submitting ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: Pal.accent,
                foregroundColor: Pal.paper,
                disabledBackgroundColor: Pal.rule,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: Text(_submitting ? '提交中…' : '提交'),
            ),
            const SizedBox(height: 26),
            const Row(
              children: [
                Text('我的反馈',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Pal.ink,
                    )),
              ],
            ),
            const SizedBox(height: 4),
            const Divider(height: 1, color: Pal.rule),
            if (_mineLoading && _items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Pal.accent,
                    ),
                  ),
                ),
              )
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    _mineError ?? '暂无反馈记录',
                    style: const TextStyle(fontSize: 13, color: Pal.inkFaint),
                  ),
                ),
              )
            else
              for (final item in _items) _FeedbackTile(item: item),
          ],
        ),
      ),
    );
  }
}

class _FeedbackTile extends StatelessWidget {
  const _FeedbackTile({required this.item});

  final FeedbackItem item;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Pal.ruleSoft)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.receiptNo,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Pal.ink,
                  ),
                ),
              ),
              Text(
                item.statusText,
                style: const TextStyle(fontSize: 12, color: Pal.accent),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            item.createdAt,
            style: const TextStyle(fontSize: 12, color: Pal.inkFaint),
          ),
          if (item.reply.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '回复：${item.reply}',
              style: const TextStyle(
                fontSize: 13,
                height: 1.5,
                color: Pal.inkSoft,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
