import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nongda/app.dart';
import 'package:nongda/core/campus_controller.dart';
import 'package:nongda/core/ui.dart';
import 'package:nongda/theme/app_theme.dart';

/// 电费：余额 + 充值。
///
/// 第一次进来要先选一次宿舍，选完位置会记在本机，之后直接显示余额。
class ElectricityPage extends StatefulWidget {
  const ElectricityPage({super.key});

  @override
  State<ElectricityPage> createState() => _ElectricityPageState();
}

class _ElectricityPageState extends State<ElectricityPage> {
  SavedElectricityRoom? _room;
  SavedElectricityRoom? _room2;
  ElectricityBalance? _balance;
  ElectricityBalance? _balance2;
  bool _loading = true;
  bool _binding = false;
  Object? _error;

  /// 一键匹配的失败/部分失败原因，显示在未绑定页或已绑定页的提示条里。
  String? _bindError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _autoBind() async {
    if (_binding) return;
    _binding = true;
    final controller = CampusScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(const SnackBar(content: Text('正在按宿舍匹配电表…')));
    setState(() {
      _loading = true;
      _error = null;
      _bindError = null;
    });
    try {
      final bound = await controller.autoBindElectricity();
      if (!mounted) return;
      await _init();
      if (!mounted) return;
      final hint = controller.bindHint;
      final summary = _bindSummary(bound, hint, controller.bindOutcomes);
      setState(() {
        _loading = false;
        // 两个槽位都绑好时不留下旧提示；部分成功/失败保留原因，
        // 已绑定页会用提示条继续展示，未绑定页显示在按钮下方。
        _bindError = bound >= 2 || hint.isEmpty ? null : hint;
      });
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(summary),
        duration: Duration(seconds: bound >= 2 ? 4 : 10),
      ));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      if (!mounted) return;
      final text = humanize(e);
      setState(() {
        _loading = false;
        _bindError = text;
      });
      messenger.showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 10)),
      );
    } finally {
      _binding = false;
    }
  }

  /// 一键匹配结果文案：按槽位分别列出「照明/空调」的结果。
  static String _bindSummary(
    int bound,
    String hint,
    List<ElectricityBindOutcome> outcomes,
  ) {
    if (outcomes.isNotEmpty) {
      return outcomes.map((o) => o.summary).join('\n');
    }
    if (bound <= 0) {
      return hint.isEmpty ? '没对上：缴费系统里没有同名的楼栋房间' : hint;
    }
    return '已绑定 $bound 个电表';
  }

  Future<void> _init() async {
    final api = CampusScope.of(context).api;
    try {
      final rooms = await api.electricity.getSavedRooms(maxSlots: 2);
      _room = rooms.isNotEmpty ? rooms[0] : null;
      _room2 = rooms.length > 1 ? rooms[1] : null;
    } catch (_) {
      // 读本地记忆失败就当没记过。
    }
    if (_room != null) {
      await _query();
    } else if (mounted) {
      setState(() => _loading = false);
    }
    if (_room2 != null) await _query2();
  }

  Future<void> _query({bool force = false}) async {
    final room = _room;
    if (room == null) {
      // 未绑定时的「重试」改走一键匹配；旧实现这里直接 return，
      // 导致 AsyncErrorView 的重试按钮在 room==null 时完全没反应。
      await _autoBind();
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final balance = await CampusScope.of(context).api.electricity.getBalance(
            areaName: room.areaName,
            buildingName: room.buildingName,
            roomId: room.roomId,
            mertype: room.mertype,
            slot: 0,
          );
      if (!mounted) return;
      setState(() {
        _balance = balance;
        _loading = false;
      });
      CampusScope.of(context).loadElectricityBalances(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _pickRoom({int slot = 0}) async {
    final api = CampusScope.of(context).api;
    final picked = await showDialog<SavedElectricityRoom>(
      context: context,
      builder: (context) => _RoomPickerDialog(api: api),
    );
    if (picked == null) return;
    await api.electricity.saveSavedRoom(picked, slot: slot);
    if (!mounted) return;
    if (slot == 0) {
      setState(() {
        _room = picked;
        _bindError = null;
      });
      await _query();
    } else {
      setState(() {
        _room2 = picked;
        // 手动把缺的槽位补齐后，旧的一键匹配失败提示就不再适用。
        if (_room != null) _bindError = null;
      });
      await _query2();
    }
  }

  /// 第二个电表（空调）。
  Future<void> _query2() async {
    final room = _room2;
    if (room == null) return;
    try {
      final balance = await CampusScope.of(context).api.electricity.getBalance(
            areaName: room.areaName,
            buildingName: room.buildingName,
            roomId: room.roomId,
            mertype: room.mertype,
            slot: 1,
          );
      if (!mounted) return;
      setState(() => _balance2 = balance);
      CampusScope.of(context).loadElectricityBalances(force: true);
    } catch (_) {
      // 空调表查不到不影响照明那块。
    }
  }

  /// 第二个槽位该绑哪种表：第一个槽位已经占掉空调就提示照明，反之亦然。
  static String _secondSlotLabel(SavedElectricityRoom? primary) {
    final name = primary?.areaName ?? '';
    if (name.contains('空调')) return '照明电表';
    if (name.contains('照明')) return '空调电表';
    return '第二个电表';
  }

  Future<void> _recharge(double amount, {int slot = 0}) async {
    final room = slot == 0 ? _room : _room2;
    if (room == null) return;
    final api = CampusScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认充值'),
        content: Text(
          '给 ${room.roomName} 充 ¥${amount.toStringAsFixed(0)}？\n'
          '款项从校园卡余额扣除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final ok = await api.electricity.recharge(
        areaName: room.areaName,
        buildingName: room.buildingName,
        roomId: room.roomId,
        roomName: room.roomName,
        mertype: room.mertype,
        amount: amount,
        slot: slot,
      );
      messenger.showSnackBar(
        SnackBar(content: Text(ok ? '充值成功' : '充值未完成，请稍后在官方渠道核对')),
      );
      if (ok) {
        if (slot == 0) {
          await _query();
        } else {
          await _query2();
        }
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('电费'),
        actions: [
          if (_room != null)
            IconButton(
              onPressed: _loading ? null : () => _query(),
              icon: const Icon(Icons.refresh, size: 20),
            ),
          if (_room != null)
            IconButton(
              onPressed: _loading ? null : () => _unbind(0),
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: '解除绑定',
            ),
          IconButton(
            onPressed: () => _pickRoom(),
            icon: const Icon(Icons.swap_horiz, size: 20),
            tooltip: '切换宿舍',
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Future<void> _unbind(int slot) async {
    final controller = CampusScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解除绑定'),
        content: Text(
          slot == 0
              ? '解绑后首页不再显示这个电表，可以随时重新绑定。'
              : '解绑${_secondSlotLabel(_room)}？',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('解绑'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await controller.clearElectricitySlot(slot);
      setState(() {
        if (slot == 0) {
          _room = null;
          _balance = null;
        } else {
          _room2 = null;
          _balance2 = null;
        }
        _bindError = null;
      });
      messenger.showSnackBar(const SnackBar(content: Text('已解绑')));
      if (slot == 0) await _init();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(humanize(e))));
    }
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final theme = Theme.of(context);
    final room = _room;

    // 先分「有没有绑定」再看查询错误：未绑定时绝不能让 _error 抢先走
    // AsyncErrorView，否则绑定失败的原因无处显示，重试也会落空。
    if (room == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('还没有绑定宿舍', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                '按你宿舍的楼栋和房间号自动对一次；对不上再手动挑',
                style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _loading ? null : _autoBind,
                child: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('一键匹配'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _loading ? null : () => _pickRoom(),
                child: const Text('手动选择'),
              ),
              if (_bindError != null) ...[
                const SizedBox(height: 18),
                Text(
                  _bindError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.accent,
                    height: 1.6,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return AsyncErrorView(message: humanize(_error!), onRetry: _query);
    }

    final low = double.tryParse(_balance?.balance ?? '') ?? 999;

    return RefreshIndicator(
      onRefresh: _query,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 30),
        children: [
          if (_bindError != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Pal.accent.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                '自动匹配提示：$_bindError',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Pal.accent,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            '${room.areaName} · ${room.buildingName} · ${room.roomName}',
            style: labelCaps(color: Pal.inkFaint, size: 11),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                _balance?.balance ?? '—',
                style: displaySerif(
                  size: 40,
                  weight: FontWeight.w500,
                  color: low < 20 ? Pal.accent : Pal.ink,
                ),
              ),
              const SizedBox(width: 6),
              Text('元', style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint)),
            ],
          ),
          if (low < 20) ...[
            const SizedBox(height: 8),
            Text(
              '余额偏低，建议尽快充值',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.accent),
            ),
          ],
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 18),
          Text('充值', style: labelCaps(color: Pal.inkSoft, size: 11.5)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final amount in const [30.0, 50.0, 100.0, 200.0])
                OutlinedButton(
                  onPressed: () => _recharge(amount),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(84, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  child: Text('¥${amount.toInt()}'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _CustomAmountRow(onPay: (amount) => _recharge(amount)),
          const SizedBox(height: 14),
          const _PaymentMethodRow(),
          const SizedBox(height: 8),
          Text(
            '充值从校园卡余额扣款，成功后余额会自动刷新',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Pal.inkFaint,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 18),
          Row(
            children: [
              Text(
                _secondSlotLabel(room),
                style: labelCaps(color: Pal.inkSoft, size: 11.5),
              ),
              const Spacer(),
              if (_room2 != null) ...[
                TextButton(
                  onPressed: () => _pickRoom(slot: 1),
                  child: const Text('更换'),
                ),
                TextButton(
                  onPressed: () => _unbind(1),
                  child: const Text('解绑'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          if (_room2 == null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 第一个槽位已经被占掉一种表时，这里只提示还缺的那种，
                // 免得刚绑完空调、下面又问一遍「绑定空调电表」。
                OutlinedButton(
                  onPressed: () => _pickRoom(slot: 1),
                  child: Text('绑定${_secondSlotLabel(room)}'),
                ),
                const SizedBox(height: 8),
                Text(
                  '宿舍一般有两个电表：照明和空调。刚绑的那个已经生效，'
                  '再把另一种也绑上，首页就能并排看到两个余额。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Pal.inkFaint,
                    fontSize: 11,
                    height: 1.5,
                  ),
                ),
              ],
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  _balance2?.balance ?? '—',
                  style: displaySerif(size: 32, weight: FontWeight.w500),
                ),
                const SizedBox(width: 6),
                Text(
                  '元',
                  style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${_room2!.areaName} · ${_room2!.buildingName} · ${_room2!.roomName}',
              style: theme.textTheme.bodySmall?.copyWith(color: Pal.inkFaint),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final amount in const [30.0, 50.0, 100.0, 200.0])
                  OutlinedButton(
                    onPressed: () => _recharge(amount, slot: 1),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(84, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Text('¥${amount.toInt()}'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _CustomAmountRow(onPay: (amount) => _recharge(amount, slot: 1)),
          ],
        ],
      ),
    );
  }
}

/// 「其他金额」自定义输入：只收正整数，1–1000 元（与上游校验一致）。
class _CustomAmountRow extends StatefulWidget {
  const _CustomAmountRow({required this.onPay});

  final ValueChanged<double> onPay;

  @override
  State<_CustomAmountRow> createState() => _CustomAmountRowState();
}

class _CustomAmountRowState extends State<_CustomAmountRow> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final amount = int.tryParse(_controller.text.trim());
    if (amount == null || amount < 1 || amount > 1000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入 1–1000 元的整数金额')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    widget.onPay(amount.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: '其他金额',
              prefixText: '¥ ',
              hintText: '1–1000',
              isDense: true,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton(
          onPressed: _submit,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(84, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          child: const Text('充值'),
        ),
      ],
    );
  }
}

/// 支付方式展示：电费从校园卡余额扣款（不是微信/支付宝）。
class _PaymentMethodRow extends StatelessWidget {
  const _PaymentMethodRow();

  @override
  Widget build(BuildContext context) {
    return const Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: Text('校园卡支付（从校园卡余额扣款）'),
          selected: true,
          onSelected: null,
        ),
      ],
    );
  }
}

/// 校区 → 楼栋 → 房间 三级选择。
class _RoomPickerDialog extends StatefulWidget {
  const _RoomPickerDialog({required this.api});

  final CampusApi api;

  @override
  State<_RoomPickerDialog> createState() => _RoomPickerDialogState();
}

class _RoomPickerDialogState extends State<_RoomPickerDialog> {
  List<ElectricityArea> _areas = const [];
  List<ElectricityBuilding> _buildings = const [];
  List<ElectricityRoom> _rooms = const [];

  ElectricityArea? _area;
  ElectricityBuilding? _building;
  ElectricityRoom? _room;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAreas();
  }

  Future<void> _loadAreas() async {
    try {
      final areas = await widget.api.electricity.getAreas();
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _busy = false;
        _error = areas.isEmpty ? '没拿到宿舍分区，稍后重试一次。' : null;
        if (areas.length == 1) _area = areas.first;
      });
      if (_area != null) await _loadBuildings(_area!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _busy = false;
      });
    }
  }

  Future<void> _loadBuildings(ElectricityArea area) async {
    setState(() {
      _busy = true;
      _buildings = const [];
      _rooms = const [];
      _building = null;
      _room = null;
    });
    try {
      final list = await widget.api.electricity.getBuildings(area.name);
      if (!mounted) return;
      setState(() {
        _buildings = list;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanize(e);
        _busy = false;
      });
    }
  }

  Future<void> _loadRooms(ElectricityBuilding building) async {
    final area = _area;
    if (area == null) return;
    setState(() {
      _busy = true;
      _rooms = const [];
      _room = null;
    });
    try {
      final list = await widget.api.electricity.getRooms(area.name, building.name);
      if (!mounted) return;
      setState(() {
        _rooms = list;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanize(e);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('选择宿舍'),
      content: SizedBox(
        width: 340,
        child: _busy
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : _error != null
                ? Text(_error!)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Dropdown<ElectricityArea>(
                        label: '校区',
                        value: _area,
                        items: _areas,
                        text: (e) => e.name,
                        onChanged: (v) {
                          setState(() => _area = v);
                          if (v != null) _loadBuildings(v);
                        },
                      ),
                      const SizedBox(height: 12),
                      _Dropdown<ElectricityBuilding>(
                        label: '楼栋',
                        value: _building,
                        items: _buildings,
                        text: (e) => e.name,
                        onChanged: (v) {
                          setState(() => _building = v);
                          if (v != null) _loadRooms(v);
                        },
                      ),
                      const SizedBox(height: 12),
                      _Dropdown<ElectricityRoom>(
                        label: '房间',
                        value: _room,
                        items: _rooms,
                        text: (e) => e.name,
                        onChanged: (v) => setState(() => _room = v),
                      ),
                    ],
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            final area = _area;
            final building = _building;
            final room = _room;
            if (area == null || building == null || room == null) {
              Navigator.pop(context);
              return;
            }
            Navigator.pop(
              context,
              SavedElectricityRoom(
                areaName: area.name,
                buildingName: building.name,
                roomId: room.id,
                roomName: room.name,
                mertype: room.mertype,
              ),
            );
          },
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.text,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) text;
  final void Function(T?) onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final item in items)
          DropdownMenuItem<T>(value: item, child: Text(text(item))),
      ],
      onChanged: items.isEmpty ? null : onChanged,
    );
  }
}
