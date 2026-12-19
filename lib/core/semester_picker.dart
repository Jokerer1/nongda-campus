import 'package:nongda_core/nongda_core.dart';

/// 一次「挑学期 + 取成绩」的结果。
class PickedScores {
  const PickedScores({
    required this.semester,
    required this.scores,
    required this.semesters,
  });

  /// 最终选中的学期（可能是唯一探到的那一个，也可能是保底第一个）。
  final SemesterModel semester;

  /// 该学期下的成绩；全都为空时是空列表。
  final List<ScoreModel> scores;

  /// 后端返回的完整学期列表，页面上的学期切换条要用。
  final List<SemesterModel> semesters;

  bool get isEmpty => scores.isEmpty;
}

/// 从学期列表里挑出「该展示的那一个」，顺手把成绩取回来。
///
/// 为什么不能直接用 `semesters.first` 或 `isActive`：
/// 直连 ydjwxt 时学期列表按学期倒序返回，第一条常常是**还没开课的下学期**
/// （2026-12-12 真机实测：第一条是 2026-2027-2，而当时在读 2026-2027-1，
/// 于是在读学期显示「0 门课」，页面就说「成绩没取到」）；
/// 而 `isActive` 字段在直连模式下解析不到，恒为 false，靠它同样会落到 first。
///
/// 所以按「本地算出的当前学期标签 → isActive → 学期 id 从新到旧」排好候选，
/// 依次试探，第一个非空的就是它。试探次数默认 3 次，够跨过「下学期 + 空学期」。
Future<PickedScores?> pickScores(
  ScoreGateway gateway, {
  required String currentLabel,
  int probeLimit = 3,
}) async {
  final list = await gateway.fetchSemesterList();
  if (list.isEmpty) return null;

  final ordered = orderSemesters(list, currentLabel: currentLabel);

  PickedScores? firstEmpty;
  for (final semester in ordered.take(probeLimit)) {
    final scores = await gateway.fetchScores(semester: semester.id);
    final picked = PickedScores(
      semester: semester,
      scores: scores,
      semesters: list,
    );
    if (scores.isNotEmpty) return picked;
    firstEmpty ??= picked;
  }

  // 全都空：把排在最前的那个连同空列表一起给出去，界面显示「0 门课」而不是报错。
  return firstEmpty ??
      PickedScores(
        semester: ordered.first,
        scores: const <ScoreModel>[],
        semesters: list,
      );
}

/// 按「当前学期标签 → isActive → 学期 id 从新到旧」把学期排成候选顺序。
List<SemesterModel> orderSemesters(
  List<SemesterModel> list, {
  required String currentLabel,
}) {
  final normalised = currentLabel.replaceAll('-', '');
  final ordered = <SemesterModel>[];

  for (final semester in list) {
    if (semester.id.replaceAll('-', '') == normalised ||
        semester.name.replaceAll('-', '') == normalised) {
      ordered.add(semester);
    }
  }
  for (final semester in list) {
    if (semester.isActive && !ordered.contains(semester)) ordered.add(semester);
  }

  final rest = list.where((s) => !ordered.contains(s)).toList()
    ..sort((a, b) => b.id.compareTo(a.id));
  ordered.addAll(rest);
  return ordered;
}
