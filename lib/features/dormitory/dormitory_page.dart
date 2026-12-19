import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../theme/app_theme.dart';

/// 宿舍信息：楼栋 / 房间 / 床位。
class DormitoryPage extends StatefulWidget {
  const DormitoryPage({super.key});

  @override
  State<DormitoryPage> createState() => _DormitoryPageState();
}

class _DormitoryPageState extends State<DormitoryPage> {
  DormitoryInfo? _info;
  bool _loading = true;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading) _load();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await CampusScope.of(context)
          .api
          .dormitory
          .fetchDormitoryInfo(forceRefresh: force);
      if (!mounted) return;
      setState(() {
        _info = info;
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('宿舍'),
        actions: [
          IconButton(
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(humanize(_error!), textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: () => _load(force: true),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : _buildBody(theme),
    );
  }

  Widget _buildBody(ThemeData theme) {
    final info = _info;
    if (info == null || !info.isAssigned) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(22, 120, 22, 32),
        children: [
          Center(
            child: Text('还没有分配宿舍', style: theme.textTheme.bodyMedium),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 32),
      children: [
        Text(theme.textTheme.labelSmall?.fontFamily ?? '',
            style: const TextStyle(fontSize: 0)),
        Text(
          info.building ?? '',
          style: theme.textTheme.displaySmall?.copyWith(fontSize: 34),
        ),
        const SizedBox(height: 6),
        Text(
          [info.formattedRoom, info.formattedBed ?? '']
              .where((e) => e.isNotEmpty)
              .join(' · '),
          style: theme.textTheme.bodyLarge,
        ),
        if ((info.academicYear ?? '').isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '${info.academicYear}${info.termName == null ? '' : ' · ${info.termName}'}',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 24),
        const Divider(color: Pal.rule),
        const SizedBox(height: 12),
        for (final f in info.fields)
          if (f.value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(f.label, style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: Text(f.value, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
