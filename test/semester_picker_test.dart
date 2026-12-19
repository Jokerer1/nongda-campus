import 'package:nongda_core/nongda_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/semester_picker.dart';

List<SemesterModel> _semesters(List<String> ids, {Set<String> active = const {}}) =>
    ids
        .map((id) => SemesterModel(id: id, name: id, isActive: active.contains(id)))
        .toList();

/// 只会返回固定成绩的假网关，用来验证「挑哪一个是它」。
class _FakeGateway implements ScoreGateway {
  _FakeGateway({
    required this.semesters,
    required this.scoresBySemester,
  });

  final List<SemesterModel> semesters;
  final Map<String, List<ScoreModel>> scoresBySemester;
  final List<String> probed = <String>[];

  @override
  Future<List<SemesterModel>> fetchSemesterList() async => semesters;

  @override
  Future<List<ScoreModel>> fetchScores({required String semester}) async {
    probed.add(semester);
    return scoresBySemester[semester] ?? const <ScoreModel>[];
  }
}

ScoreModel _score(String name) =>
    ScoreModel(courseName: name, score: '90', credit: '2');

void main() {
  group('orderSemesters', () {
    test('在读学期排在还没开课的下学期前面', () {
      final list = _semesters([
        '2026-2027-2',
        '2026-2027-1',
        '2025-2026-2',
        '2025-2026-1',
      ]);
      final ordered = orderSemesters(list, currentLabel: '2026-2027-1');
      expect(ordered.first.id, '2026-2027-1');
      expect(ordered.map((s) => s.id).toList(), [
        '2026-2027-1',
        '2026-2027-2',
        '2025-2026-2',
        '2025-2026-1',
      ]);
    });

    test('没有匹配标签时按学期从新到旧', () {
      final list = _semesters(['2024-2025-1', '2026-2027-2', '2025-2026-2']);
      final ordered = orderSemesters(list, currentLabel: '2026-2027-1');
      expect(ordered.map((s) => s.id).toList(), [
        '2026-2027-2',
        '2025-2026-2',
        '2024-2025-1',
      ]);
    });

    test('服务端标了 isActive 的排在标签之后、其余之前', () {
      final list = _semesters(
        ['2026-2027-2', '2024-2025-1', '2023-2024-2'],
        active: {'2024-2025-1'},
      );
      final ordered = orderSemesters(list, currentLabel: '2026-2027-1');
      expect(ordered.map((s) => s.id).toList(), [
        '2024-2025-1',
        '2026-2027-2',
        '2023-2024-2',
      ]);
    });
  });

  group('pickScores', () {
    test('跳过空的在读学期，取第一个真有成绩的', () async {
      final gateway = _FakeGateway(
        semesters: _semesters(['2026-2027-2', '2026-2027-1', '2025-2026-2']),
        scoresBySemester: {
          '2025-2026-2': [_score('高等数学')],
        },
      );
      final picked = await pickScores(gateway, currentLabel: '2026-2027-1');
      expect(picked, isNotNull);
      expect(picked!.semester.id, '2025-2026-2');
      expect(picked.scores.single.courseName, '高等数学');
      expect(picked.semesters.length, 3);
      // 2026-2027-2 不在前 3 个候选里也只会试 3 次，顺序必须是 1 → 2 → 2025-2026-2
      expect(gateway.probed, ['2026-2027-1', '2026-2027-2', '2025-2026-2']);
    });

    test('在读学期有成绩就直接用，不多探', () async {
      final gateway = _FakeGateway(
        semesters: _semesters(['2026-2027-2', '2026-2027-1', '2025-2026-2']),
        scoresBySemester: {'2026-2027-1': [_score('大学物理')]},
      );
      final picked = await pickScores(gateway, currentLabel: '2026-2027-1');
      expect(picked!.semester.id, '2026-2027-1');
      expect(gateway.probed, ['2026-2027-1']);
    });

    test('全都空时返回排在最前的那个并给空列表', () async {
      final gateway = _FakeGateway(
        semesters: _semesters(['2026-2027-2', '2026-2027-1']),
        scoresBySemester: const {},
      );
      final picked = await pickScores(gateway, currentLabel: '2026-2027-1');
      expect(picked!.semester.id, '2026-2027-1');
      expect(picked.scores, isEmpty);
      expect(picked.isEmpty, isTrue);
    });

    test('学期列表为空时返回 null', () async {
      final gateway = _FakeGateway(
        semesters: const [],
        scoresBySemester: const {},
      );
      expect(await pickScores(gateway, currentLabel: '2026-2027-1'), isNull);
    });
  });
}
