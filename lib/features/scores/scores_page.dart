import 'dart:async';

import 'package:nongda_core/nongda_core.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/campus_controller.dart';
import '../../core/semester_picker.dart';
import '../../core/telemetry.dart';

class ScoresPage extends StatefulWidget {
  const ScoresPage({super.key});

  @override
  State<ScoresPage> createState() => _ScoresPageState();
}

class _ScoresPageState extends State<ScoresPage> {
  static const _semestersKey = 'scores.semesters';

  List<SemesterModel> _semesters = const [];
  SemesterModel? _selected;
  List<ScoreModel> _scores = const [];
  bool _loading = true;
  String? _error;
  bool _kickedOff = false;
  bool _hasScores = false;
  DateTime? _scoresAt;
  int _loadToken = 0;

  static String _scoresKey(String semesterId) => 'scores.$semesterId';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_kickedOff) return;
    _kickedOff = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSemesters());
  }

  Future<void> _loadSemesters() async {
    if (!mounted) return;
    final sw = Stopwatch()..start();
    final token = ++_loadToken;
    final cache = CampusScope.read(context).dataCache;
    setState(() {
      _loading = true;
      _error = null;
    });

    // 进入页面先拿上次的学期 + 成绩快照垫上，再请求最新数据。
    if (_semesters.isEmpty) {
      final cached = await cache.read<_ScoresSemestersSnapshot>(
        _semestersKey,
        _decodeSemesters,
      );
      if (!mounted || token != _loadToken) return;
      if (cached != null && cached.value.semesters.isNotEmpty) {
        final snap = cached.value;
        SemesterModel? found;
        for (final semester in snap.semesters) {
          if (semester.id == snap.selectedId) {
            found = semester;
            break;
          }
        }
        final selected = found ?? snap.semesters.first;
        final cachedScores = await cache.read<List<ScoreModel>>(
          _scoresKey(selected.id),
          _decodeScores,
        );
        if (!mounted || token != _loadToken) return;
        setState(() {
          _semesters = snap.semesters;
          _selected = selected;
          if (cachedScores != null) {
            _scores = cachedScores.value;
            _scoresAt = cachedScores.at;
            _hasScores = true;
          }
          _loading = false;
          _error = null;
        });
      }
    }

    if (!mounted || token != _loadToken) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final controller = CampusScope.read(context);
      final picked = await pickScores(
        controller.api.scores,
        currentLabel: controller.semesterLabel,
      );
      if (!mounted || token != _loadToken) return;
      if (picked == null) {
        setState(() => _loading = false);
        _handleSemestersFailure('没有拿到学期列表');
        Telemetry.track(
          'action',
          page: 'scores',
          ok: false,
          ms: sw.elapsedMilliseconds,
          props: {'name': 'grade_load'},
        );
        return;
      }
      setState(() {
        _semesters = picked.semesters;
        _selected = picked.semester;
        _scores = picked.scores;
        _scoresAt = DateTime.now();
        _hasScores = true;
        _loading = false;
        _error = null;
      });
      unawaited(cache.write(
        _semestersKey,
        _ScoresSemestersSnapshot(
          semesters: picked.semesters,
          selectedId: picked.semester.id,
        ).toJson(),
      ));
      unawaited(cache.write(
        _scoresKey(picked.semester.id),
        _encodeScores(picked.scores),
      ));
      Telemetry.track(
        'action',
        page: 'scores',
        ok: true,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'grade_load'},
      );
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() => _loading = false);
      _handleSemestersFailure(humanize(error));
      Telemetry.track(
        'action',
        page: 'scores',
        ok: false,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'grade_load'},
      );
    }
  }

  void _handleSemestersFailure(String message) {
    if (_semesters.isNotEmpty && _selected != null && _hasScores) {
      _showRefreshFailed(message);
      return;
    }
    setState(() {
      _error = message;
      if (_semesters.isEmpty) {
        _selected = null;
        _scores = const [];
        _scoresAt = null;
        _hasScores = false;
      }
    });
  }

  void _selectSemester(SemesterModel semester) {
    if (_selected?.id == semester.id) return;
    setState(() {
      _selected = semester;
      _loading = true;
      _error = null;
      _scores = const [];
      _scoresAt = null;
      _hasScores = false;
    });
    _loadScores(semester);
  }

  Future<void> _loadScores(SemesterModel semester) async {
    final sw = Stopwatch()..start();
    final token = ++_loadToken;
    final cache = CampusScope.read(context).dataCache;
    final key = _scoresKey(semester.id);

    final cached = await cache.read<List<ScoreModel>>(key, _decodeScores);
    if (!mounted || token != _loadToken) return;
    setState(() {
      _loading = true;
      _error = null;
      if (cached != null) {
        _scores = cached.value;
        _scoresAt = cached.at;
        _hasScores = true;
      } else {
        _scores = const [];
        _scoresAt = null;
        _hasScores = false;
      }
    });
    try {
      final api = CampusScope.read(context).api;
      final scores = await api.scores.fetchScores(semester: semester.id);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _scores = scores;
        _scoresAt = DateTime.now();
        _hasScores = true;
        _loading = false;
        _error = null;
      });
      unawaited(cache.write(key, _encodeScores(scores)));
      Telemetry.track(
        'action',
        page: 'scores',
        ok: true,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'grade_load'},
      );
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      final message = humanize(error);
      final keep = _hasScores;
      setState(() {
        _loading = false;
        if (!keep) _error = message;
      });
      if (keep) _showRefreshFailed(message);
      Telemetry.track(
        'action',
        page: 'scores',
        ok: false,
        ms: sw.elapsedMilliseconds,
        props: {'name': 'grade_load'},
      );
    }
  }

  void _showRefreshFailed(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text('刷新失败：$message 当前显示上次数据')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('成绩'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _loadSemesters,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_semesters.isNotEmpty) _SemesterChips(
            semesters: _semesters,
            selected: _selected,
            onSelected: _selectSemester,
          ),
          if (_scores.isNotEmpty) _Summary(scores: _scores),
          if (_scores.isNotEmpty && _scoresAt != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '更新于 ${_formatClock(_scoresAt!)}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  Widget _buildList() {
    final theme = Theme.of(context);
    if (_loading) {
      if (_scores.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      return Column(
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _buildScoreList(theme)),
        ],
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 40,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _selected != null
                    ? () => _loadScores(_selected!)
                    : _loadSemesters,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return _buildScoreList(theme);
  }

  Widget _buildScoreList(ThemeData theme) {
    if (_scores.isEmpty) {
      return Center(
        child: Text(
          '这个学期还没有成绩',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _scores.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) => _ScoreTile(score: _scores[index]),
    );
  }
}

class _SemesterChips extends StatelessWidget {
  const _SemesterChips({
    required this.semesters,
    required this.selected,
    required this.onSelected,
  });

  final List<SemesterModel> semesters;
  final SemesterModel? selected;
  final ValueChanged<SemesterModel> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: semesters.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final semester = semesters[index];
          final active = semester == selected;
          return ChoiceChip(
            label: Text(semester.name),
            selected: active,
            onSelected: (_) => onSelected(semester),
            visualDensity: VisualDensity.compact,
          );
        },
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.scores});

  final List<ScoreModel> scores;

  /// 学分常有 0.25、1.5 这种值，固定一位小数会把 0.25 显示成 0.3。
  /// 保留两位后去掉多余的 0，整数则不带小数点。
  static String _formatCredits(double value) {
    var text = value.toStringAsFixed(2);
    if (text.contains('.')) {
      text = text.replaceAll(RegExp(r'0+$'), '');
      if (text.endsWith('.')) {
        text = text.substring(0, text.length - 1);
      }
    }
    return text;
  }

  /// 百分制转 4.0 制绩点（国标常见档位）。
  static double gradePointOf(double score) {
    if (score >= 90) return 4.0;
    if (score >= 85) return 3.7;
    if (score >= 82) return 3.3;
    if (score >= 78) return 3.0;
    if (score >= 75) return 2.7;
    if (score >= 72) return 2.3;
    if (score >= 68) return 2.0;
    if (score >= 64) return 1.5;
    if (score >= 60) return 1.0;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var sum = 0.0;
    var credits = 0.0;
    var totalCredits = 0.0;
    var pointSum = 0.0;
    for (final s in scores) {
      final credit = double.tryParse((s.credit ?? '').trim()) ?? 0;
      totalCredits += credit;
      final value = double.tryParse(s.score.trim());
      if (value == null || credit <= 0) continue;
      sum += value * credit;
      pointSum += gradePointOf(value) * credit;
      credits += credit;
    }
    final average = credits > 0 ? (sum / credits) : null;
    final gpa = credits > 0 ? (pointSum / credits) : null;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _Metric(label: '门数', value: '${scores.length}'),
          _Metric(
            label: '加权均分',
            value: average == null ? '—' : average.toStringAsFixed(2),
          ),
          _Metric(
            label: '平均绩点',
            value: gpa == null ? '—' : gpa.toStringAsFixed(2),
          ),
          _Metric(label: '总学分', value: _formatCredits(totalCredits)),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatClock(DateTime at) {
  final local = at.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// 成绩页学期条 + 当前选中学期的轻量快照（只存显示需要的字段）。
class _ScoresSemestersSnapshot {
  const _ScoresSemestersSnapshot({
    required this.semesters,
    required this.selectedId,
  });

  final List<SemesterModel> semesters;
  final String? selectedId;

  Map<String, dynamic> toJson() => {
        'selectedId': selectedId,
        'semesters': [
          for (final semester in semesters)
            {'id': semester.id, 'name': semester.name},
        ],
      };
}

_ScoresSemestersSnapshot _decodeSemesters(Object? json) {
  final map = Map<String, dynamic>.from(json as Map);
  final raw = map['semesters'] as List<dynamic>;
  final semesters = <SemesterModel>[];
  for (final item in raw) {
    final entry = Map<String, dynamic>.from(item as Map);
    final id = entry['id']?.toString() ?? '';
    if (id.isEmpty) continue;
    semesters.add(SemesterModel(
      id: id,
      name: entry['name']?.toString() ?? '',
    ));
  }
  return _ScoresSemestersSnapshot(
    semesters: semesters,
    selectedId: map['selectedId']?.toString(),
  );
}

Object _encodeScores(List<ScoreModel> scores) => [
      for (final score in scores)
        {
          'courseName': score.courseName,
          'score': score.score,
          'credit': score.credit,
          'courseNature': score.courseNature,
          'examType': score.examType,
        },
    ];

List<ScoreModel> _decodeScores(Object? json) {
  final raw = json as List<dynamic>;
  final scores = <ScoreModel>[];
  for (final item in raw) {
    final map = Map<String, dynamic>.from(item as Map);
    scores.add(ScoreModel(
      courseName: map['courseName']?.toString() ?? '',
      score: map['score']?.toString() ?? '',
      credit: map['credit']?.toString(),
      courseNature: map['courseNature']?.toString(),
      examType: map['examType']?.toString(),
    ));
  }
  return scores;
}

class _ScoreTile extends StatelessWidget {
  const _ScoreTile({required this.score});

  final ScoreModel score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final numeric = double.tryParse(score.score.trim());
    final failed = numeric != null && numeric < 60;
    final meta = <String>[
      if ((score.credit ?? '').isNotEmpty) '${score.credit} 学分',
      if (numeric != null) '绩点 ${_Summary.gradePointOf(numeric).toStringAsFixed(1)}',
      if ((score.courseNature ?? '').isNotEmpty) score.courseNature!,
      if ((score.examType ?? '').isNotEmpty) score.examType!,
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  score.courseName,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    meta.join(' · '),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            score.score,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: failed ? scheme.error : scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}
