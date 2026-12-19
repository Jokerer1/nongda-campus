import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';

/// 空教室查询：按「查询日期 + 节次 + 校区 + 教学楼 + 教室类型」筛选。
///
/// 接口 `getIdleClassroom` 的参数与官方 H5 一致：date / nodeId / buildingId /
/// campusId / jslx（教室类型）。其中 `nodeId` 是「起始节次+结束节次」拼接，
/// 单节 01 必须传 `0101`，不能传 `01`。
class ClassroomPage extends StatefulWidget {
  const ClassroomPage({super.key});

  @override
  State<ClassroomPage> createState() => _ClassroomPageState();
}

class _ClassroomPageState extends State<ClassroomPage> {
  static const String _optionsKey = 'classroom.options';

  ClassroomInquiryOptions? _options;
  List<ClassroomBuilding> _buildings = const [];
  List<ClassroomModel> _rooms = const [];

  /// 当前列表来自哪条结果快照及其写入时间（用于「更新于 HH:mm」与失败降级判断）。
  String? _resultKey;
  DateTime? _resultAt;
  bool _resultFromCache = false;

  DateTime _date = DateTime.now();
  String? _nodeId;
  String _campusId = '';
  String _buildingId = '';
  String _roomTypeCode = '';

  bool _loadingOptions = true;
  bool _loadingBuildings = false;
  bool _querying = false;
  Object? _error;

  /// 查询序号：连续改条件时只认最后一次返回，避免旧响应覆盖新结果。
  int _querySeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    setState(() {
      _loadingOptions = _options == null;
      _error = null;
    });
    final scope = CampusScope.read(context);
    final cache = scope.dataCache;
    final api = scope.api;
    if (_options == null) {
      // 先展示上次快照（选项 + 上次同参结果），再网络刷新。
      final cached = await cache.read<Map<String, dynamic>>(
        _optionsKey,
        _decodeOptionsSnapshot,
      );
      if (!mounted) return;
      if (cached != null) {
        final options = _decodeOptions(cached.value['options']);
        if (options != null) {
          setState(() {
            _options = options;
            _buildings = options.buildings;
            _applyLastQuery(cached.value['last'], options);
            _loadingOptions = false;
          });
          await _showCachedResult();
        }
      }
    }
    try {
      final options = await api.classrooms.fetchOptions();
      if (!mounted) return;
      setState(() {
        _options = options;
        _buildings = options.buildings;
        final selected = _nodeId;
        if (selected == null ||
            !options.nodes.any((n) => n.nodeId == selected)) {
          _nodeId = options.nodes.isEmpty ? null : options.nodes.first.nodeId;
        }
        _loadingOptions = false;
        _error = null;
      });
      await cache.write(_optionsKey, {
        'options': _encodeOptions(options),
        'last': _lastQueryJson(),
      });
      if (_nodeId != null) {
        await _query();
      }
    } catch (e) {
      if (!mounted) return;
      if (_options != null) {
        setState(() => _loadingOptions = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('刷新失败，显示的是缓存数据：${humanize(e)}'),
          ),
        );
      } else {
        setState(() {
          _error = e;
          _loadingOptions = false;
        });
      }
    }
  }

  // ── 缓存快照编解码（只存显示字段） ────────────────────────────
  static Map<String, dynamic> _decodeOptionsSnapshot(Object? json) =>
      (json as Map).cast<String, dynamic>();

  static Map<String, dynamic> _encodeOptions(ClassroomInquiryOptions o) => {
        'campuses': [
          for (final c in o.campuses)
            {'campusId': c.campusId, 'campusName': c.campusName},
        ],
        'buildings': [
          for (final b in o.buildings)
            {'buildingId': b.buildingId, 'buildingName': b.buildingName},
        ],
        'nodes': [
          for (final n in o.nodes) {'nodeId': n.nodeId, 'nodeName': n.nodeName},
        ],
        'roomTypes': [
          for (final t in o.roomTypes) {'code': t.code, 'name': t.name},
        ],
        'dateRange': o.dateRange == null
            ? null
            : {
                'startDate': _formatDate(o.dateRange!.startDate),
                'endDate': _formatDate(o.dateRange!.endDate),
              },
      };

  static ClassroomInquiryOptions? _decodeOptions(Object? json) {
    if (json is! Map) return null;
    final m = json.cast<String, dynamic>();
    List<Map<String, dynamic>> maps(Object? raw) => raw is List
        ? raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
        : const <Map<String, dynamic>>[];
    final campuses = maps(m['campuses']).map(ClassroomCampus.fromJson).toList();
    final buildings =
        maps(m['buildings']).map(ClassroomBuilding.fromJson).toList();
    final nodes = maps(m['nodes']).map(ClassroomNode.fromJson).toList();
    final roomTypes =
        maps(m['roomTypes']).map(ClassroomTypeOption.fromJson).toList();
    if (campuses.isEmpty &&
        buildings.isEmpty &&
        nodes.isEmpty &&
        roomTypes.isEmpty) {
      return null;
    }
    ClassroomDateRange? range;
    final dr = m['dateRange'];
    if (dr is Map) {
      final d = dr.cast<String, dynamic>();
      final start = ClassroomDateRange.tryParseDate(d['startDate']?.toString());
      final end = ClassroomDateRange.tryParseDate(d['endDate']?.toString());
      if (start != null && end != null) {
        range = ClassroomDateRange(startDate: start, endDate: end);
      }
    }
    return ClassroomInquiryOptions(
      campuses: campuses,
      buildings: buildings,
      nodes: nodes,
      roomTypes: roomTypes,
      dateRange: range,
    );
  }

  static List<ClassroomModel> _decodeRooms(Object? json) {
    if (json is! Map) return const [];
    final m = json.cast<String, dynamic>();
    final list = m['rooms'];
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) {
      final map = e.cast<String, dynamic>();
      return ClassroomModel.fromJson(
        map,
        buildingName: map['teachingBuildingName']?.toString() ?? '',
      );
    }).toList(growable: false);
  }

  void _applyLastQuery(Object? raw, ClassroomInquiryOptions options) {
    if (raw is! Map) {
      _nodeId ??= options.nodes.isEmpty ? null : options.nodes.first.nodeId;
      return;
    }
    final last = raw.cast<String, dynamic>();
    final nodeId = last['nodeId']?.toString();
    if (nodeId != null && options.nodes.any((n) => n.nodeId == nodeId)) {
      _nodeId = nodeId;
    } else {
      _nodeId ??= options.nodes.isEmpty ? null : options.nodes.first.nodeId;
    }
    _campusId = last['campusId']?.toString() ?? '';
    _buildingId = last['buildingId']?.toString() ?? '';
    _roomTypeCode = last['roomTypeCode']?.toString() ?? '';
    final date = DateTime.tryParse(last['date']?.toString() ?? '');
    if (date != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      if (!date.isBefore(today)) _date = date;
    }
  }

  Map<String, dynamic> _lastQueryJson() => {
        'date': _formatDate(_date),
        'nodeId': _nodeId ?? '',
        'campusId': _campusId,
        'buildingId': _buildingId,
        'roomTypeCode': _roomTypeCode,
      };

  String _resultKeyFor(ClassroomNode node) =>
      'classroom.result.${_formatDate(_date)}.${node.periodNodeId()}'
      '.$_campusId.$_buildingId.$_roomTypeCode';

  /// 打开页面时先垫上同参快照（如果存过）。
  Future<void> _showCachedResult() async {
    final node = _selectedNode();
    if (node == null || _querying) return;
    final key = _resultKeyFor(node);
    final entry = await CampusScope.read(context)
        .dataCache
        .read<List<ClassroomModel>>(key, _decodeRooms);
    if (!mounted || entry == null) return;
    final current = _selectedNode();
    if (current == null || _resultKeyFor(current) != key) return;
    setState(() {
      _rooms = entry.value;
      _resultAt = entry.at;
      _resultFromCache = true;
      _resultKey = key;
      _error = null;
    });
  }

  Future<void> _selectCampus(String campusId) async {
    if (campusId == _campusId) return _query();
    setState(() {
      _campusId = campusId;
      _buildingId = '';
      _loadingBuildings = true;
    });
    try {
      final list = await CampusScope.of(context)
          .api
          .classrooms
          .fetchBuildings(campusId: campusId);
      if (!mounted) return;
      setState(() {
        _buildings = list;
        _loadingBuildings = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _buildings = const [];
        _loadingBuildings = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('教学楼列表加载失败：${humanize(e)}')),
      );
    }
    if (mounted && _nodeId != null) unawaited(_query());
  }

  Future<void> _query() async {
    final node = _selectedNode();
    if (node == null) return;
    final seq = ++_querySeq;
    final key = _resultKeyFor(node);
    setState(() {
      _querying = true;
      _error = null;
    });
    // 同参快照若还没垫上，先读缓存再发网络请求。
    if (_resultKey != key) {
      final entry = await CampusScope.read(context)
          .dataCache
          .read<List<ClassroomModel>>(key, _decodeRooms);
      if (!mounted || seq != _querySeq) return;
      if (entry != null) {
        setState(() {
          _rooms = entry.value;
          _resultAt = entry.at;
          _resultFromCache = true;
          _resultKey = key;
        });
      }
    }
    final api = CampusScope.read(context).api;
    try {
      final rooms = await api.classrooms.queryClassrooms(
            date: _formatDate(_date),
            // 接口要「起始节次+结束节次」；当前 UI 是单节选择，起止相同。
            nodeId: node.periodNodeId(),
            buildingId: _buildingId,
            campusId: _campusId,
            roomTypeCode: _roomTypeCode,
          );
      if (!mounted || seq != _querySeq) return;
      final filtered = _filterByCampus(rooms);
      setState(() {
        _rooms = filtered;
        _resultAt = DateTime.now();
        _resultFromCache = false;
        _resultKey = key;
        _querying = false;
        _error = null;
      });
      final cache = CampusScope.read(context).dataCache;
      await cache.write(key, {
        'rooms': [for (final r in filtered) r.toJson()],
      });
      final options = _options;
      if (options != null) {
        // 选项 + 上次同参选择一起写回，下次进页面先垫同参结果。
        await cache.write(_optionsKey, {
          'options': _encodeOptions(options),
          'last': _lastQueryJson(),
        });
      }
    } catch (e) {
      if (!mounted || seq != _querySeq) return;
      final hasSnapshot = _resultFromCache && _resultKey == key;
      setState(() {
        if (_rooms.isEmpty && !hasSnapshot) _error = e;
        _querying = false;
      });
      if (_rooms.isNotEmpty || hasSnapshot) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              hasSnapshot
                  ? '刷新失败，显示的是缓存数据：${humanize(e)}'
                  : '刷新失败：${humanize(e)}',
            ),
          ),
        );
      }
    }
  }

  /// 改条件后自动查一次（不用再点「查询」）。
  void _applyAndQuery(VoidCallback change) {
    setState(change);
    if (_nodeId != null) unawaited(_query());
  }

  /// 校区过滤兜底：接口已传 `campusId`，这里再用返回的 campusName 与所选校区名
  /// 比对一次（上游 `campusId` 失效时仍能按名收敛）。
  /// 若返回数据完全没有 campusName（上游字段缺失），不做过滤以免误清空结果。
  List<ClassroomModel> _filterByCampus(List<ClassroomModel> rooms) {
    if (_campusId.isEmpty) return rooms;
    final options = _options;
    if (options == null) return rooms;
    String? campusName;
    for (final c in options.campuses) {
      if (c.campusId == _campusId) {
        campusName = c.campusName;
        break;
      }
    }
    if (campusName == null || campusName.isEmpty) return rooms;
    final available = rooms.where((r) => r.campusName.isNotEmpty);
    if (available.isEmpty) return rooms;
    return rooms.where((r) => r.campusName == campusName).toList();
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String _formatDate(DateTime d) =>
      '${d.year}-${_two(d.month)}-${_two(d.day)}';

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  ClassroomNode? _selectedNode() {
    final options = _options;
    if (options == null) return null;
    for (final n in options.nodes) {
      if (n.nodeId == _nodeId) return n;
    }
    return null;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await _pickOption<String>(
      title: '查询日期',
      items: [for (var i = 0; i < 7; i++) _formatDate(today.add(Duration(days: i)))],
      selectedId: _formatDate(_date),
      idOf: (s) => s,
      labelOf: (s) {
        final d = DateTime.parse(s);
        final label = s == _formatDate(today)
            ? '今天'
            : s == _formatDate(today.add(const Duration(days: 1)))
                ? '明天'
                : '';
        return '${_two(d.month)}/${_two(d.day)}  ${label.isEmpty ? '周${'一二三四五六日'[d.weekday - 1]}' : label}';
      },
      extraLabel: '选择其他日期…',
      onExtra: () => _pickDateFromCalendar(),
    );
    if (picked == null) return;
    _applyAndQuery(() => _date = DateTime.parse(picked));
  }

  Future<void> _pickDateFromCalendar() async {
    final now = DateTime.now();
    final range = _options?.dateRange;
    var first = range?.startDate ?? DateTime(now.year, now.month, now.day);
    var last = range?.endDate ?? now.add(const Duration(days: 60));
    if (last.isBefore(first)) {
      last = first.add(const Duration(days: 60));
    }
    var initial = _date;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null && mounted) _applyAndQuery(() => _date = picked);
  }

  Future<void> _pickNode() async {
    final options = _options;
    if (options == null || options.nodes.isEmpty) return;
    final picked = await _pickOption<ClassroomNode>(
      title: '节次',
      items: options.nodes,
      selectedId: _nodeId,
      idOf: (n) => n.nodeId,
      labelOf: (n) => _prettyNode(n.nodeName),
    );
    if (picked == null) return;
    _applyAndQuery(() => _nodeId = picked.nodeId);
  }

  Future<void> _pickCampus() async {
    final options = _options;
    if (options == null) return;
    final items = <({String id, String name})>[
      (id: '', name: '全部校区'),
      for (final c in options.campuses) (id: c.campusId, name: c.campusName),
    ];
    final picked = await _pickOption<({String id, String name})>(
      title: '校区',
      items: items,
      selectedId: _campusId,
      idOf: (c) => c.id,
      labelOf: (c) => c.name,
    );
    if (picked == null) return;
    await _selectCampus(picked.id);
  }

  Future<void> _pickBuilding() async {
    if (_loadingBuildings) return;
    final items = <({String id, String name})>[
      (id: '', name: '全部教学楼'),
      for (final b in _buildings) (id: b.buildingId, name: b.buildingName),
    ];
    final picked = await _pickOption<({String id, String name})>(
      title: '教学楼',
      items: items,
      selectedId: _buildingId,
      idOf: (b) => b.id,
      labelOf: (b) => b.name,
    );
    if (picked == null) return;
    _applyAndQuery(() => _buildingId = picked.id);
  }

  Future<void> _pickRoomType() async {
    final options = _options;
    if (options == null) return;
    final items = <({String id, String name})>[
      (id: '', name: '全部类型'),
      for (final t in options.roomTypes) (id: t.code, name: t.name),
    ];
    final picked = await _pickOption<({String id, String name})>(
      title: '教室类型',
      items: items,
      selectedId: _roomTypeCode,
      idOf: (t) => t.id,
      labelOf: (t) => t.name,
    );
    if (picked == null) return;
    _applyAndQuery(() => _roomTypeCode = picked.id);
  }

  /// 统一的底部选择面板。
  Future<T?> _pickOption<T>({
    required String title,
    required List<T> items,
    required String? selectedId,
    required String Function(T) idOf,
    required String Function(T) labelOf,
    String? extraLabel,
    VoidCallback? onExtra,
  }) async {
    final theme = Theme.of(context);
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final t = Theme.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                  child: Row(
                    children: [
                      Text(title, style: t.textTheme.titleMedium),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: items.length + (extraLabel == null ? 0 : 1),
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      indent: 20,
                      endIndent: 20,
                      color: t.colorScheme.outlineVariant.withValues(alpha: .45),
                    ),
                    itemBuilder: (_, i) {
                      if (extraLabel != null && i == items.length) {
                        return ListTile(
                          dense: true,
                          title: Text(extraLabel,
                              style: t.textTheme.bodyLarge
                                  ?.copyWith(color: t.colorScheme.primary)),
                          onTap: () {
                            Navigator.pop(ctx);
                            onExtra?.call();
                          },
                        );
                      }
                      final it = items[i];
                      final sel = idOf(it) == selectedId;
                      return ListTile(
                        dense: true,
                        title: Text(
                          labelOf(it),
                          style: t.textTheme.bodyLarge?.copyWith(
                            color: sel ? t.colorScheme.primary : null,
                            fontWeight: sel ? FontWeight.w600 : null,
                          ),
                        ),
                        trailing: sel
                            ? Icon(Icons.check,
                                size: 18, color: t.colorScheme.primary)
                            : null,
                        onTap: () => Navigator.pop(ctx, idOf(it)),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    return picked == null ? null : items.firstWhere((e) => idOf(e) == picked);
  }

  String _prettyNode(String nodeName) {
    // 上游节次名形如 "01-02" 或 "01"；统一成「01 节」「01–02 节」。
    final s = nodeName.trim().replaceAll('节', '');
    if (s.length == 5 && s[2] == '-') {
      return '${s.substring(0, 2)}–${s.substring(3)} 节';
    }
    return '$s 节';
  }

  String _idleText(String raw) {
    final s = raw.replaceAll('小节', '').trim();
    if (s.length == 4 && int.tryParse(s) != null) {
      final a = s.substring(0, 2);
      final b = s.substring(2);
      return a == b ? '$a 小节' : '$a–$b 小节';
    }
    if (s.isEmpty) return '';
    return '$s 小节';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('空教室')),
      body: _loadingOptions
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _options == null
              ? AsyncErrorView(message: humanize(_error!), onRetry: _init)
              : Column(
                  children: [
                    _buildForm(context),
                    const Divider(height: 1),
                    if (_querying)
                      const LinearProgressIndicator(minHeight: 2),
                    Expanded(child: _buildResults()),
                  ],
                ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final options = _options!;
    final theme = Theme.of(context);
    final node = _selectedNode();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _field(
                theme,
                label: '查询日期',
                value: _dateLabel(),
                onTap: _pickDate,
              ),
              const SizedBox(width: 8),
              _field(
                theme,
                label: '节次',
                value: node == null ? '加载中…' : _prettyNode(node.nodeName),
                onTap: node == null ? null : _pickNode,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _field(
                theme,
                label: '校区',
                value: _campusId.isEmpty ? '全部校区' : _campusName(options),
                onTap: _pickCampus,
              ),
              const SizedBox(width: 8),
              _field(
                theme,
                label: '教学楼',
                value: _loadingBuildings
                    ? '加载中…'
                    : (_buildingId.isEmpty ? '全部教学楼' : _buildingName(options)),
                onTap: _loadingBuildings ? null : _pickBuilding,
              ),
            ],
          ),
          const SizedBox(height: 8),
          _field(
            theme,
            label: '教室类型',
            value: _roomTypeCode.isEmpty ? '全部类型' : _roomTypeName(options),
            onTap: _pickRoomType,
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _querying || node == null ? null : _query,
              icon: const Icon(Icons.search, size: 18),
              label: Text(_querying ? '查询中…' : '查询'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _summary(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(
    ThemeData theme, {
    required String label,
    required String value,
    VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 9),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: .8),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.expand_more,
                    size: 16,
                    color: theme.colorScheme.outline,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _dateLabel() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_sameDay(_date, today)) return '${_two(_date.month)}/${_two(_date.day)} 今天';
    return '${_two(_date.month)}/${_two(_date.day)} 周${'一二三四五六日'[_date.weekday - 1]}';
  }

  String _summary() {
    final options = _options!;
    final node = _selectedNode();
    final parts = <String>[
      '${_date.month} 月 ${_date.day} 日',
      if (node != null) _prettyNode(node.nodeName),
      _campusId.isEmpty ? '全校' : _campusName(options),
      if (_buildingId.isNotEmpty) _buildingName(options),
      if (_roomTypeCode.isNotEmpty) _roomTypeName(options),
      if (_resultAt != null)
        '更新于 ${_two(_resultAt!.hour)}:${_two(_resultAt!.minute)}',
    ];
    return '${parts.join(' · ')} · 共 ${_rooms.length} 间空';
  }

  String _campusName(ClassroomInquiryOptions options) {
    for (final c in options.campuses) {
      if (c.campusId == _campusId) return c.campusName;
    }
    return '全部校区';
  }

  String _buildingName(ClassroomInquiryOptions options) {
    for (final b in _buildings) {
      if (b.buildingId == _buildingId) return b.buildingName;
    }
    return '全部教学楼';
  }

  String _roomTypeName(ClassroomInquiryOptions options) {
    for (final t in options.roomTypes) {
      if (t.code == _roomTypeCode) return t.name;
    }
    return '全部类型';
  }

  Widget _buildResults() {
    if (_error != null && _rooms.isEmpty) {
      return AsyncErrorView(message: humanize(_error!), onRetry: _query);
    }
    if (_error != null) {
      // 有旧结果时别整页变错：保留列表，只在顶部提示。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新失败：${humanize(_error!)}')),
        );
      });
    }
    if (_rooms.isEmpty) {
      if (_querying) return const SizedBox.shrink();
      return AsyncEmptyView(
        text: _campusId.isEmpty ? '这个时段没有空闲教室' : '所选校区这个时段没有空闲教室',
      );
    }
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _query,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 24),
        itemCount: _rooms.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: .5),
        ),
        itemBuilder: (context, index) {
          final room = _rooms[index];
          final meta = <String>[
            if (room.buildingName.isNotEmpty) room.buildingName,
            if ((int.tryParse(room.zws) ?? 0) > 0) '${room.zws} 座',
            if (_idleText(room.idleTime).isNotEmpty)
              '空 ${_idleText(room.idleTime)}',
            if (room.campusName.isNotEmpty &&
                !room.buildingName.startsWith(room.campusName))
              room.campusName,
          ].join(' · ');
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  room.classroomNumber.isNotEmpty
                      ? room.classroomNumber
                      : room.buildingName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w500,
                    letterSpacing: .5,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
