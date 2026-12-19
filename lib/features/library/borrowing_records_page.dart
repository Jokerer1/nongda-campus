import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../theme/app_theme.dart';

/// 当前借阅记录（超星 OPAC `lendStatus.action`），支持续借。
class BorrowingRecordsPage extends StatefulWidget {
  const BorrowingRecordsPage({super.key});

  @override
  State<BorrowingRecordsPage> createState() => _BorrowingRecordsPageState();
}

class _BorrowingRecordsPageState extends State<BorrowingRecordsPage> {
  LibraryBorrowStatus? _status;
  bool _loading = true;
  String? _error;
  int? _renewingIndex;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = _status == null;
      _error = null;
    });
    try {
      final api = CampusScope.of(context).api;
      final status = await api.libraryBooks.getBorrowingRecords();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = humanize(e);
      });
    }
  }

  Future<void> _renew(int index) async {
    final status = _status;
    if (status == null || index < 0 || index >= status.records.length) return;
    final record = status.records[index];
    if (!record.canRenew || _renewingIndex != null) return;
    setState(() => _renewingIndex = index);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final api = CampusScope.of(context).api;
      final result = await api.libraryBooks.renewBook(
        sn: status.sn,
        token: status.token,
        renewParam: record.renewParam,
      );
      if (!mounted) return;
      if (result.success) {
        final updated = record.copyWith(
          dueDate: result.dueDate,
          renewDate: result.renewDate,
          renewCount: result.renewTimes,
          renewMsg: result.message,
        );
        final records = List<LibraryBorrowRecord>.of(status.records);
        records[index] = updated;
        setState(() {
          _status = LibraryBorrowStatus(
            totalCount: status.totalCount,
            statusTitle: status.statusTitle,
            sn: status.sn,
            token: status.token,
            records: records,
          );
          _renewingIndex = null;
        });
      } else {
        setState(() => _renewingIndex = null);
      }
      if (result.message.isNotEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(result.message)));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _renewingIndex = null);
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('借阅记录'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('正在获取借阅记录...', style: TextStyle(fontSize: 12.5)),
                ],
              ),
            )
          : _status == null && _error != null
              ? _ErrorState(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _buildBody(theme),
                ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    final status = _status;
    if (status == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [SizedBox(height: 120), _EmptyState()],
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _error!,
              style: TextStyle(color: Pal.accent, fontSize: 12.5),
            ),
          ),
        if (status.records.isEmpty) ...[
          const SizedBox(height: 60),
          _EmptyState(
            text: status.statusTitle.isNotEmpty
                ? status.statusTitle
                : '目前借书${status.totalCount}本',
          ),
        ] else
          for (var i = 0; i < status.records.length; i++) ...[
            _BorrowCard(
              record: status.records[i],
              renewing: _renewingIndex == i,
              onRenew: _renewingIndex == null ? () => _renew(i) : null,
            ),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

class _BorrowCard extends StatelessWidget {
  const _BorrowCard({
    required this.record,
    required this.renewing,
    required this.onRenew,
  });

  final LibraryBorrowRecord record;
  final bool renewing;
  final VoidCallback? onRenew;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Pal.paperAlt,
        border: Border.all(color: Pal.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(record.title, style: theme.textTheme.titleSmall),
          if (record.author.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(record.author, style: theme.textTheme.bodySmall),
          ],
          if (record.location.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(record.location, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (record.callNumber.isNotEmpty) _tag('索书号 ${record.callNumber}'),
              if (record.barcode.isNotEmpty) _tag('条码 ${record.barcode}'),
              if (record.renewCount.isNotEmpty) _tag('续借 ${record.renewCount} 次'),
            ],
          ),
          const SizedBox(height: 8),
          if (record.borrowDate.isNotEmpty)
            _row(theme, '借阅', record.borrowDate),
          if (record.dueDate.isNotEmpty) _row(theme, '应还', record.dueDate),
          if (record.renewDate.isNotEmpty) _row(theme, '续借', record.renewDate),
          if (record.renewMsg.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              record.renewMsg,
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.accent),
            ),
          ],
          if (record.canRenew) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: renewing ? null : onRenew,
                child: renewing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('续借'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Pal.paper,
          border: Border.all(color: Pal.rule),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          text,
          style: const TextStyle(fontSize: 11, color: Pal.inkSoft, height: 1.3),
        ),
      );

  Widget _row(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 38,
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Icon(Icons.menu_book_outlined, size: 40, color: Pal.inkFaint),
        const SizedBox(height: 10),
        Text(
          text ?? '目前没有借阅中的图书',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 80),
      children: [
        Icon(Icons.error_outline_rounded, size: 36, color: Pal.accent),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 14),
        Center(
          child: OutlinedButton(onPressed: onRetry, child: const Text('重试')),
        ),
      ],
    );
  }
}
