import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/ui.dart';

/// 图书查询：超星 OPAC 书目检索，点条目可查看馆藏。
class BookSearchPage extends StatefulWidget {
  const BookSearchPage({super.key});

  static const String routeName = '/library/search';

  @override
  State<BookSearchPage> createState() => _BookSearchPageState();
}

class _BookSearchPageState extends State<BookSearchPage> {
  final TextEditingController _controller = TextEditingController();

  List<LibraryBook> _results = const [];
  int _totalCount = 0;
  bool _searching = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final keyword = _controller.text.trim();
    if (keyword.isEmpty || _searching) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
    });
    try {
      final result = await CampusScope.of(context)
          .api
          .libraryBooks
          .searchBooks(keyword: keyword);
      if (!mounted) return;
      setState(() {
        _results = result.books;
        _totalCount = result.totalCount;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanize(e);
        _results = const [];
        _searching = false;
      });
    }
  }

  void _openDetail(LibraryBook book) {
    final gateway = CampusScope.of(context).api.libraryBooks;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (sheetContext, scrollController) => _BookDetailSheet(
          book: book,
          scrollController: scrollController,
          load: () => gateway.fetchBookDetail(book),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('图书查询')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: const InputDecoration(
                      hintText: '输入书名关键词',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching ? null : _search,
                  child: const Text('搜索'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _buildBody(theme)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return AsyncErrorView(message: _error!, onRetry: _search);
    }
    if (!_searched) {
      return const AsyncEmptyView(text: '输入书名关键词开始检索');
    }
    if (_results.isEmpty) {
      return const AsyncEmptyView(text: '没搜到相关书目');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      itemCount: _results.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              '检索结果 · 共 ${_totalCount > 0 ? _totalCount : _results.length} 种',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final book = _results[index - 1];
        return _BookTile(book: book, onTap: () => _openDetail(book));
      },
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({required this.book, required this.onTap});

  final LibraryBook book;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = [
      if (book.author.isNotEmpty) book.author,
      if (book.publisher.isNotEmpty) book.publisher,
      if (book.publishYear.isNotEmpty) book.publishYear,
    ].join(' · ');
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                book.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (book.callNumber.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  '索书号 ${book.callNumber}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BookDetailSheet extends StatefulWidget {
  const _BookDetailSheet({
    required this.book,
    required this.load,
    required this.scrollController,
  });

  final LibraryBook book;
  final Future<LibraryBookDetail> Function() load;
  final ScrollController scrollController;

  @override
  State<_BookDetailSheet> createState() => _BookDetailSheetState();
}

class _BookDetailSheetState extends State<_BookDetailSheet> {
  LibraryBookDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.load();
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanize(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Text(
          widget.book.title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              children: [
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: _load, child: const Text('重试')),
              ],
            ),
          )
        else if (_detail != null)
          ..._buildDetail(theme, _detail!),
      ],
    );
  }

  List<Widget> _buildDetail(ThemeData theme, LibraryBookDetail d) {
    final info = <(String, String)>[
      if (d.author.isNotEmpty) ('作者', d.author),
      if (d.publishInfo.isNotEmpty) ('出版', d.publishInfo),
      if (d.callNumber.isNotEmpty) ('索书号', d.callNumber),
      if (d.isbn.isNotEmpty) ('ISBN', d.isbn),
      if (d.price.isNotEmpty) ('价格', d.price),
      if (d.subject.isNotEmpty) ('主题', d.subject),
    ];
    return [
      const SizedBox(height: 10),
      for (final (label, value) in info)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 56,
                child: Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ),
              Expanded(
                child: Text(value, style: theme.textTheme.bodySmall),
              ),
            ],
          ),
        ),
      if (d.summary.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text('简介', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(d.summary, style: theme.textTheme.bodySmall),
      ],
      const SizedBox(height: 14),
      Text(
        '馆藏 · ${d.holdings.length} 册',
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: 6),
      if (d.holdings.isEmpty)
        Text('暂无馆藏信息', style: theme.textTheme.bodySmall)
      else
        for (final h in d.holdings)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    if (h.location.isNotEmpty) h.location,
                    if (h.status.isNotEmpty) h.status,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                if (h.barcode.isNotEmpty)
                  Text(
                    '条码 ${h.barcode}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
              ],
            ),
          ),
    ];
  }
}
