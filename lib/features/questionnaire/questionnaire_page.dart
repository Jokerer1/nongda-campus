import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../theme/app_theme.dart';

/// 问卷：列表 + 答题 + 提交。
///
/// 列表为编辑风「纸面目录」：三段 Tab（带条数）+ 下拉刷新；
/// 「全部」按 待填写 / 已提交 / 已截止 分组，待填项暗红竖线 + 状态框，
/// 已截止项独立成组并降为淡墨。
class QuestionnairePage extends StatefulWidget {
  const QuestionnairePage({super.key});

  @override
  State<QuestionnairePage> createState() => _QuestionnairePageState();
}

class _QuestionnairePageState extends State<QuestionnairePage> {
  List<QuestionnaireItem> _items = const [];
  bool _loading = true;
  bool _refreshing = false;
  Object? _error;

  /// 「先旧后新」缓存键：列表原始字段快照，状态字段可重算。
  static const _cacheKey = 'questionnaire.list';

  bool _started = false;
  bool _hasCache = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  /// 先用本地快照立刻铺满界面，随后再由 [_load] 网络刷新。
  Future<void> _restoreCache() async {
    final cache = CampusScope.of(context).dataCache;
    final entry = await cache.read<Map<String, dynamic>>(
      _cacheKey,
      (json) => Map<String, dynamic>.from(json as Map),
    );
    if (entry == null || !mounted) return;
    final rawItems = entry.value['items'];
    final items = <QuestionnaireItem>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is Map) {
          items.add(QuestionnaireItem.fromJson(Map<String, dynamic>.from(e)));
        }
      }
    }
    setState(() {
      _items = items;
      _loading = false;
      _error = null;
      _hasCache = true;
    });
  }

  void _writeSnapshot() {
    if (!mounted) return;
    final cache = CampusScope.of(context).dataCache;
    _hasCache = true;
    unawaited(cache.write(_cacheKey, {
      'items': [for (final q in _items) q.toJson()],
    }));
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted) return;
    if (refresh) {
      if (_refreshing) return;
      setState(() => _refreshing = true);
    } else if (!_hasCache) {
      await _restoreCache();
      if (!mounted) return;
      setState(() {
        _loading = !_hasCache && _items.isEmpty;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    try {
      final list = await CampusScope.of(context).api.questionnaire.fetchList();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
        _refreshing = false;
        _error = null;
      });
      _writeSnapshot();
    } catch (e) {
      if (!mounted) return;
      final showingCache = _hasCache || _items.isNotEmpty;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (!showingCache) _error = e;
      });
      if (showingCache) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(e)}')),
        );
      }
    }
  }

  Future<void> _reload() => _items.isEmpty ? _load() : _load(refresh: true);

  @override
  Widget build(BuildContext context) {
    final pending = _items
        .where((q) => !q.isSubmitted && !q.isExpired)
        .toList(growable: false);
    final submitted =
        _items.where((q) => q.isSubmitted).toList(growable: false);
    final expired = _items
        .where((q) => !q.isSubmitted && q.isExpired)
        .toList(growable: false);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('问卷'),
          actions: [
            IconButton(
              tooltip: '刷新',
              onPressed: _loading || _refreshing ? null : _reload,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: '全部 ${_items.length}'),
              Tab(text: '待填写 ${pending.length}'),
              Tab(text: '已提交 ${submitted.length}'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _items.isEmpty
                ? _CenterError(message: humanize(_error!), onRetry: _load)
                : RefreshIndicator(
                    onRefresh: () => _load(refresh: true),
                    child: TabBarView(
                      children: [
                        _buildAll(context, pending, submitted, expired),
                        _buildList(context, pending, '暂无待填写的问卷'),
                        _buildList(context, submitted, '暂无已提交的问卷'),
                      ],
                    ),
                  ),
      ),
    );
  }

  /// 「全部」：按 待填写 / 已提交 / 已截止 分组。
  Widget _buildAll(
    BuildContext context,
    List<QuestionnaireItem> pending,
    List<QuestionnaireItem> submitted,
    List<QuestionnaireItem> expired,
  ) {
    if (pending.isEmpty && submitted.isEmpty && expired.isEmpty) {
      return _buildEmpty(context, '现在没有要填的问卷');
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
      children: [
        if (pending.isNotEmpty) ...[
          _SectionHead(label: '待填写', count: pending.length),
          ..._buildRows(context, pending),
        ],
        if (submitted.isNotEmpty) ...[
          _SectionHead(label: '已提交', count: submitted.length),
          ..._buildRows(context, submitted),
        ],
        if (expired.isNotEmpty) ...[
          _SectionHead(label: '已截止', count: expired.length),
          ..._buildRows(context, expired),
        ],
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    List<QuestionnaireItem> list,
    String empty,
  ) {
    if (list.isEmpty) return _buildEmpty(context, empty);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
      children: _buildRows(context, list),
    );
  }

  /// 空态也保持可滚动，这样 TabBarView 里同样能下拉刷新。
  Widget _buildEmpty(BuildContext context, String text) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: constraints.maxHeight,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.assignment_outlined,
                    size: 40, color: Pal.rule),
                const SizedBox(height: 12),
                Text(text, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 6),
                Text(
                  '下拉可刷新',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: Pal.inkFaint),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildRows(
    BuildContext context,
    List<QuestionnaireItem> list,
  ) {
    final rows = <Widget>[];
    for (var i = 0; i < list.length; i++) {
      rows.add(_buildTile(context, list[i]));
      if (i != list.length - 1) {
        rows.add(const Divider(height: 1, indent: 14, color: Pal.ruleSoft));
      }
    }
    return rows;
  }

  Widget _buildTile(BuildContext context, QuestionnaireItem q) {
    final theme = Theme.of(context);
    final submitted = q.isSubmitted;
    final expired = !submitted && q.isExpired;
    final pending = !submitted && !expired;

    final Color barColor = pending ? Pal.accent : Pal.rule;
    final Color titleColor =
        pending ? Pal.ink : (submitted ? Pal.inkSoft : Pal.inkFaint);
    final Color tagColor = pending ? Pal.accent : Pal.inkFaint;
    final Color tagBorder =
        pending ? Pal.accent.withValues(alpha: 0.45) : Pal.rule;
    final String tagText = submitted ? '已提交' : (expired ? '已截止' : '待填写');

    final titleStyle = displaySerif(
      size: 15.5,
      color: titleColor,
      weight: pending ? FontWeight.w600 : FontWeight.w500,
    ).copyWith(height: 1.42, letterSpacing: 0.2);

    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      color: pending ? Pal.accent : Pal.inkFaint,
      letterSpacing: 0.2,
    );

    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => QuestionnaireFillPage(item: q),
          ),
        );
        if (mounted) await _reload();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: barColor, width: 2)),
          ),
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      q.title,
                      style: titleStyle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(_metaLine(q, pending), style: metaStyle),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: pending
                      ? Pal.accent.withValues(alpha: 0.05)
                      : Colors.transparent,
                  border: Border.all(color: tagBorder),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: Text(
                  tagText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    letterSpacing: 1.0,
                    color: tagColor,
                    decoration:
                        expired ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 待填项显示「截止 MM-DD HH:mm · 剩 N 天」，其余显示起止日期范围。
  String _metaLine(QuestionnaireItem q, bool pending) {
    if (!pending) return q.timeRange;
    final end = DateTime.tryParse(q.endTime.trim().replaceAll('/', '-'));
    if (end == null) return q.timeRange;
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${two(end.month)}-${two(end.day)} ${two(end.hour)}:${two(end.minute)}';
    final now = DateTime.now();
    final days = DateTime(end.year, end.month, end.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final left = days <= 0 ? '今天截止' : '剩 $days 天';
    return '截止 $stamp · $left';
  }
}

class _SectionHead extends StatelessWidget {
  const _SectionHead({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.0,
              color: Pal.inkFaint,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: const TextStyle(fontSize: 10.5, color: Pal.inkFaint),
          ),
          const SizedBox(width: 10),
          const Expanded(child: Divider(height: 1, color: Pal.ruleSoft)),
        ],
      ),
    );
  }
}

/// 问卷答题页。
class QuestionnaireFillPage extends StatefulWidget {
  const QuestionnaireFillPage({super.key, required this.item});

  final QuestionnaireItem item;

  @override
  State<QuestionnaireFillPage> createState() => _QuestionnaireFillPageState();
}

class _QuestionnaireFillPageState extends State<QuestionnaireFillPage> {
  QuestionnaireDetail? _detail;
  final _answers = <String, dynamic>{};
  final _controllers = <String, TextEditingController>{};
  bool _loading = true;
  bool _submitting = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final detail =
          await CampusScope.of(context).api.questionnaire.fetchDetail(widget.item);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _submit() async {
    final detail = _detail;
    if (detail == null) return;
    final missing = detail.questions
        .where((q) => q.required)
        .where((q) {
          final v = _answers[q.dm];
          if (v is List) return v.isEmpty;
          return (v ?? '').toString().trim().isEmpty;
        })
        .map((q) => q.title)
        .toList();
    if (missing.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('还有必填项没填：${missing.first}')),
      );
      return;
    }
    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final cache = CampusScope.of(context).dataCache;
    try {
      await CampusScope.of(context)
          .api
          .questionnaire
          .submit(detail: detail, answers: _answers);
      await cache.remove('questionnaire.list');
      messenger.showSnackBar(const SnackBar(content: Text('已提交')));
      navigator.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.title, maxLines: 1)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _CenterError(message: humanize(_error!), onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                  children: [
                    if ((_detail!.desc).isNotEmpty) ...[
                      Text(_detail!.desc, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 16),
                    ],
                    for (var i = 0; i < _detail!.questions.length; i++)
                      _question(_detail!.questions[i], i + 1),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed:
                            _submitting || !_detail!.canSubmit ? null : _submit,
                        child: Text(_submitting ? '提交中…' : '提交'),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _question(QuestionnaireQuestion q, int index) {
    final theme = Theme.of(context);
    // 题型看 stType：1=单选 2=多选 4=填空；txType 是填空题的输入类型，不能用来判多选。
    final multi = q.stType.trim() == '2';
    final options = q.options;

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Text('$index', style: theme.textTheme.bodySmall),
              ),
              Expanded(
                child: Text(
                  q.title + (q.required ? ' *' : ''),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (options.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: TextField(
                controller: _controllers.putIfAbsent(
                  q.dm,
                  () => TextEditingController(),
                ),
                maxLines: 3,
                decoration: const InputDecoration(hintText: '填写答案'),
                onChanged: (v) => _answers[q.dm] = v,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Column(
                children: [
                  for (final o in options)
                    InkWell(
                      onTap: () {
                        setState(() {
                          if (multi) {
                            final cur = (_answers[q.dm] as List?)?.toList() ??
                                <String>[];
                            cur.contains(o.dm) ? cur.remove(o.dm) : cur.add(o.dm);
                            _answers[q.dm] = cur;
                          } else {
                            _answers[q.dm] = o.dm;
                          }
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Icon(
                              multi
                                  ? ((_answers[q.dm] as List?) ?? const [])
                                          .contains(o.dm)
                                      ? Icons.check_box_rounded
                                      : Icons.check_box_outline_blank_rounded
                                  : _answers[q.dm] == o.dm
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: _answers[q.dm] == o.dm ||
                                      ((_answers[q.dm] as List?) ?? const [])
                                          .contains(o.dm)
                                  ? Pal.ink
                                  : Pal.inkFaint,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(o.name,
                                  style: theme.textTheme.bodyMedium),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CenterError extends StatelessWidget {
  const _CenterError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 44, color: Pal.inkFaint),
            const SizedBox(height: 14),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onRetry,
              child: const Icon(Icons.refresh_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
