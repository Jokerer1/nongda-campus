import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../theme/app_theme.dart';

/// 报修平台：四类报修入口 + 我的工单（处理中 / 已完成 / 草稿箱）。
class RepairPage extends StatefulWidget {
  const RepairPage({super.key});

  @override
  State<RepairPage> createState() => _RepairPageState();
}

class _RepairPageState extends State<RepairPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController =
      TabController(length: 3, vsync: this);

  List<RepairOrder> _ongoing = const [];
  List<RepairOrder> _done = const [];
  List<RepairOrder> _drafts = const [];
  bool _loading = true;
  bool _draftsLoading = true;
  Object? _error;
  Object? _draftError;

  /// 空字符串表示全部分类。
  String _category = '';

  /// 「先旧后新」缓存键：进行中 / 已完成 / 草稿箱 三组工单快照。
  static const _cacheKey = 'repair.list';

  bool _started = false;
  bool _hasListCache = false;
  bool _hasDraftCache = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  /// 先用本地快照立刻铺满界面，随后再由 [_load] 网络刷新。
  Future<void> _restoreCache() async {
    final cache = CampusScope.of(context).dataCache;
    final entry = await cache.read<Map<String, dynamic>>(
      _cacheKey,
      (json) => Map<String, dynamic>.from(json as Map),
    );
    if (entry == null || !mounted) return;
    final data = entry.value;
    List<RepairOrder> decodeList(Object? raw) {
      if (raw is! List) return const [];
      final out = <RepairOrder>[];
      for (final e in raw) {
        if (e is Map) out.add(_repairOrderFromMap(Map<String, dynamic>.from(e)));
      }
      return out;
    }

    setState(() {
      _ongoing = decodeList(data['ongoing']);
      _done = decodeList(data['done']);
      _drafts = decodeList(data['drafts']);
      _loading = false;
      _draftsLoading = false;
      _error = null;
      _draftError = null;
      _hasListCache = true;
      _hasDraftCache = true;
    });
  }

  /// 把当前展示的三组工单写成轻量 JSON 快照（只保留列表与详情定位需要的字段）。
  void _writeSnapshot() {
    if (!mounted) return;
    final cache = CampusScope.of(context).dataCache;
    _hasListCache = true;
    unawaited(cache.write(_cacheKey, {
      'ongoing': [for (final o in _ongoing) _repairOrderToMap(o)],
      'done': [for (final o in _done) _repairOrderToMap(o)],
      'drafts': [for (final o in _drafts) _repairOrderToMap(o)],
    }));
  }

  Future<void> _load() async {
    if (!_hasListCache) {
      await _restoreCache();
      if (!mounted) return;
    }
    setState(() {
      _loading = !_hasListCache;
      _error = null;
    });
    try {
      final api = CampusScope.of(context).api;
      final ongoing = await api.repair.fetchOrders(ongoing: true);
      final done = await api.repair.fetchOrders(ongoing: false);
      if (!mounted) return;
      setState(() {
        _ongoing = ongoing;
        _done = done;
        _loading = false;
        _error = null;
      });
      _writeSnapshot();
    } catch (e) {
      if (!mounted) return;
      final showingCache = _hasListCache || _ongoing.isNotEmpty || _done.isNotEmpty;
      setState(() {
        _loading = false;
        if (!showingCache) _error = e;
      });
      if (showingCache) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(e)}')),
        );
      }
    }
    await _loadDrafts();
  }

  /// 草稿箱走报修平台自带的草稿接口（`fetchOrders(isDraft: true)`）。
  /// 单独加载，失败不影响处理中 / 已完成列表。
  Future<void> _loadDrafts() async {
    if (!mounted) return;
    final api = CampusScope.of(context).api;
    setState(() {
      _draftsLoading = !_hasDraftCache;
      _draftError = null;
    });
    try {
      final drafts = await api.repair.fetchOrders(
        ongoing: false,
        isDraft: true,
      );
      if (!mounted) return;
      setState(() {
        _drafts = drafts;
        _draftsLoading = false;
        _draftError = null;
        _hasDraftCache = true;
      });
      _writeSnapshot();
    } catch (e) {
      if (!mounted) return;
      final showingCache = _hasDraftCache || _drafts.isNotEmpty;
      setState(() {
        _draftsLoading = false;
        if (!showingCache) _draftError = e;
      });
      if (showingCache) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(e)}')),
        );
      }
    }
  }

  bool _matchesCategory(RepairOrder order) {
    if (_category.isEmpty) return true;
    return RepairCatalogs.resolveCatalog(order).title == _category;
  }

  Future<void> _openForm(RepairCatalog catalog) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RepairFormPage(catalog: catalog)),
    );
    if (changed == true) await _load();
  }

  Future<void> _openDraft(RepairOrder order) async {
    final catalog = RepairCatalogs.resolveCatalog(order);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => RepairFormPage(catalog: catalog, draft: order),
      ),
    );
    if (changed == true) await _load();
  }

  Future<void> _newOrder() async {
    final catalog = await showModalBottomSheet<RepairCatalog>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 20, 22, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('选一类报修', style: TextStyle(fontSize: 17)),
              ),
            ),
            for (final c in RepairCatalogs.catalogs)
              ListTile(
                title: Text(c.title),
                subtitle: Text(c.subtitle),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => Navigator.pop(context, c),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (catalog == null || !mounted) return;
    await _openForm(catalog);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('报修平台'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newOrder,
        backgroundColor: Pal.ink,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded, size: 20),
        label: const Text('新建报修'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(message: humanize(_error!), onRetry: _load)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('报修服务', style: theme.textTheme.labelSmall),
                          const SizedBox(height: 8),
                          _buildCatalogEntries(context),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                      child: Text(
                        '我的工单',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        children: [
                          _buildCategoryChip('', '全部'),
                          for (final c in RepairCatalogs.catalogs)
                            _buildCategoryChip(c.title, c.title),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    TabBar(
                      controller: _tabController,
                      tabs: const [
                        Tab(text: '处理中'),
                        Tab(text: '已完成'),
                        Tab(text: '草稿箱'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _OrderList(
                            orders:
                                _ongoing.where(_matchesCategory).toList(),
                            empty: _category.isEmpty
                                ? '没有进行中的报修'
                                : '暂无$_category进行中的工单',
                            onTap: _openDetail,
                          ),
                          _OrderList(
                            orders: _done.where(_matchesCategory).toList(),
                            empty: _category.isEmpty
                                ? '还没有完成的报修记录'
                                : '暂无$_category已完成的工单',
                            onTap: _openDetail,
                          ),
                          _buildDraftsTab(),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildDraftsTab() {
    if (_draftsLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_draftError != null) {
      return _ErrorView(
        message: humanize(_draftError!),
        onRetry: _loadDrafts,
      );
    }
    return _OrderList(
      orders: _drafts.where(_matchesCategory).toList(),
      empty: _category.isEmpty ? '草稿箱是空的' : '暂无$_category的草稿',
      onTap: _openDraft,
    );
  }

  Widget _buildCatalogEntries(BuildContext context) {
    final catalogs = RepairCatalogs.catalogs;
    final rows = <Widget>[];
    for (var i = 0; i < catalogs.length; i += 2) {
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildCatalogCard(context, catalogs[i])),
            const SizedBox(width: 10),
            Expanded(
              child: i + 1 < catalogs.length
                  ? _buildCatalogCard(context, catalogs[i + 1])
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
      if (i + 2 < catalogs.length) rows.add(const SizedBox(height: 10));
    }
    return Column(children: rows);
  }

  Widget _buildCatalogCard(BuildContext context, RepairCatalog catalog) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openForm(catalog),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    _catalogIcon(catalog.title),
                    size: 18,
                    color: Pal.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      catalog.title,
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                catalog.department,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Pal.inkFaint,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _catalogIcon(String title) {
    if (title.contains('网络')) return Icons.wifi_rounded;
    if (title.contains('一校通')) return Icons.credit_card_rounded;
    if (title.contains('业务')) return Icons.dns_outlined;
    return Icons.build_circle_outlined;
  }

  Widget _buildCategoryChip(String value, String label) {
    final selected = _category == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _category = value),
      ),
    );
  }

  Future<void> _openDetail(RepairOrder order) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => RepairDetailPage(order: order)),
    );
    await _load();
  }
}

class _OrderList extends StatelessWidget {
  const _OrderList({
    required this.orders,
    required this.empty,
    required this.onTap,
  });

  final List<RepairOrder> orders;
  final String empty;
  final ValueChanged<RepairOrder> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (orders.isEmpty) {
      return Center(
        child: Text(empty, style: theme.textTheme.bodyMedium),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 90),
      itemCount: orders.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Pal.rule),
      itemBuilder: (context, i) {
        final o = orders[i];
        return InkWell(
          onTap: () => onTap(o),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        o.title.isEmpty ? o.catalog : o.title,
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      o.status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: o.status.contains('完成')
                            ? Pal.inkSoft
                            : Pal.accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  '${o.code} · ${o.department}'
                  '${o.createdAt == null ? '' : ' · ${o.createdAt!.month}/${o.createdAt!.day}'}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 新建 / 编辑草稿报修的动态表单。
Map<String, dynamic> _repairOrderToMap(RepairOrder o) {
  final raw = o.raw;
  final slimRaw = <String, dynamic>{};
  for (final key in const ['type', 'workorder_type']) {
    final v = raw[key];
    if (v != null) slimRaw[key] = v is Map ? Map<String, dynamic>.from(v) : v;
  }
  return {
    'id': o.id,
    'code': o.code,
    'title': o.title,
    'catalog': o.catalog,
    'status': o.status,
    'statusId': o.statusId,
    'department': o.department,
    'createdAt': o.createdAt?.toIso8601String(),
    'closedAt': o.closedAt?.toIso8601String(),
    'raw': slimRaw,
  };
}

RepairOrder _repairOrderFromMap(Map<String, dynamic> j) {
  final raw = j['raw'];
  return RepairOrder(
    id: (j['id'] ?? '').toString(),
    code: (j['code'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    description: '',
    catalog: (j['catalog'] ?? '').toString(),
    status: (j['status'] ?? '').toString(),
    statusId: (j['statusId'] ?? '').toString(),
    createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()),
    closedAt: DateTime.tryParse((j['closedAt'] ?? '').toString()),
    department: (j['department'] ?? '').toString(),
    applicant: '',
    applicantDepartment: '',
    raw: raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{},
  );
}

class RepairFormPage extends StatefulWidget {
  const RepairFormPage({super.key, required this.catalog, this.draft});

  final RepairCatalog catalog;

  /// 非空时从草稿加载表单（走 [RepairGateway.loadDraftForm]）。
  final RepairOrder? draft;

  @override
  State<RepairFormPage> createState() => _RepairFormPageState();
}

class _RepairFormPageState extends State<RepairFormPage> {
  RepairFormSession? _session;
  final _values = <String, dynamic>{};
  final _controllers = <String, TextEditingController>{};
  final _choices = <String, List<RepairChoice>>{};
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
      final api = CampusScope.of(context).api.repair;
      final draft = widget.draft;
      final session = draft == null
          ? await api.loadForm(widget.catalog)
          : await api.loadDraftForm(draft);
      if (!mounted) return;
      _values.addAll(session.initialValues);
      setState(() {
        _session = session;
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

  Future<void> _loadChoices(RepairField field) async {
    final ref = field.referenceType;
    if (ref == null || _choices.containsKey(field.name)) return;
    try {
      final list =
          await CampusScope.of(context).api.repair.references(ref);
      if (!mounted) return;
      setState(() => _choices[field.name] = list);
    } catch (_) {
      // 拿不到候选就当普通文本输入。
    }
  }

  Future<void> _submit() async {
    final session = _session;
    if (session == null) return;
    final missing = session.fields
        .where((f) => f.required && !f.hidden)
        .where((f) => (_values[f.name] ?? '').toString().trim().isEmpty)
        .map((f) => f.label)
        .toList();
    if (missing.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('还差：${missing.join('、')}')),
      );
      return;
    }
    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final cache = CampusScope.of(context).dataCache;
    try {
      await CampusScope.of(context).api.repair.submit(session, _values);
      await cache.remove('repair.list');
      messenger.showSnackBar(const SnackBar(content: Text('已提交')));
      navigator.pop(true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// 保存草稿：不校验必填项，直接走 `submit(isDraft: true)`。
  Future<void> _saveDraft() async {
    final session = _session;
    if (session == null) return;
    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final cache = CampusScope.of(context).dataCache;
    try {
      await CampusScope.of(context)
          .api
          .repair
          .submit(session, _values, isDraft: true);
      await cache.remove('repair.list');
      messenger.showSnackBar(const SnackBar(content: Text('草稿已保存')));
      navigator.pop(true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.draft == null ? widget.catalog.title : '编辑草稿 · ${widget.catalog.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(message: humanize(_error!), onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                  children: [
                    Text(
                      widget.catalog.subtitle,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 18),
                    for (final field in _session!.fields)
                      if (!field.hidden) _buildField(field),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _submitting ? null : _submit,
                        child: Text(_submitting ? '提交中…' : '提交报修'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: _submitting ? null : _saveDraft,
                        child: const Text('保存草稿'),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildField(RepairField field) {
    final controller = _controllers.putIfAbsent(
      field.name,
      () => TextEditingController(
        text: (_values[field.name] ?? '').toString(),
      ),
    );
    if (field.referenceType != null) _loadChoices(field);
    final choices = _choices[field.name];
    final multiline = field.editor.contains('textarea') ||
        field.editor.contains('memo') ||
        field.editor.contains('rich');

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: choices == null
          ? TextField(
              controller: controller,
              maxLines: multiline ? 4 : 1,
              readOnly: field.readonly,
              decoration: InputDecoration(
                labelText: field.label + (field.required ? ' *' : ''),
              ),
              onChanged: (v) => _values[field.name] = v,
            )
          : DropdownButtonFormField<String>(
              initialValue: choices.any(
                      (c) => c.id == (_values[field.name] ?? '').toString())
                  ? _values[field.name].toString()
                  : null,
              decoration: InputDecoration(
                labelText: field.label + (field.required ? ' *' : ''),
              ),
              items: choices
                  .map((c) => DropdownMenuItem(value: c.id, child: Text(c.label)))
                  .toList(),
              onChanged: (v) => setState(() => _values[field.name] = v),
            ),
    );
  }
}

/// 报修详情。
class RepairDetailPage extends StatefulWidget {
  const RepairDetailPage({super.key, required this.order});

  final RepairOrder order;

  @override
  State<RepairDetailPage> createState() => _RepairDetailPageState();
}

class _RepairDetailPageState extends State<RepairDetailPage> {
  RepairOrder? _order;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final detail = await CampusScope.of(context)
          .api
          .repair
          .fetchOrderDetail(widget.order);
      if (!mounted) return;
      setState(() {
        _order = detail;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = _order ?? widget.order;
    return Scaffold(
      appBar: AppBar(title: Text(o.code.isEmpty ? '报修详情' : o.code)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(message: humanize(_error!), onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                  children: [
                    Text(o.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text(o.status, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 18),
                    _Row(label: '单号', value: o.code),
                    _Row(label: '类型', value: o.catalog),
                    _Row(label: '部门', value: o.department),
                    _Row(label: '申请人', value: o.applicant),
                    _Row(label: '处理人', value: o.handler),
                    if (o.handleResult.isNotEmpty)
                      _Row(label: '处理结果', value: o.handleResult),
                    if (o.description.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text('描述', style: theme.textTheme.labelSmall),
                      const SizedBox(height: 6),
                      Text(o.description, style: theme.textTheme.bodyMedium),
                    ],
                    if (o.logs.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      Text('处理记录', style: theme.textTheme.labelSmall),
                      const SizedBox(height: 8),
                      for (final log in o.logs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(log.description,
                                  style: theme.textTheme.bodyMedium),
                              Text(
                                '${log.userName}'
                                '${log.time == null ? '' : ' · ${log.time!.month}/${log.time!.day} ${log.time!.hour}:${log.time!.minute.toString().padLeft(2, '0')}'}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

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
