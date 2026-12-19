/// 架构边界规则库：`tools/check_boundaries.dart` 与 `test/architecture_test.dart` 共用。
///
/// 规则（详见 docs/ARCHITECTURE.md）：
///  a) `lib/features/<x>/` 不得依赖 `lib/features/<y>/`（x ≠ y），除非 `allow` 白名单登记了 `x -> y`；
///  b) 任何业务文件不得 import `package:nongda_core/src/`（或相对路径落入 third_party/nongda_core/lib/src/），
///     只能用顶层导出 `package:nongda_core/nongda_core.dart`。
///
/// 本库不依赖 dart:io，可直接用内存中的假文件列表做单测。
class ArchViolation {
  const ArchViolation({
    required this.file,
    required this.line,
    required this.kind,
    required this.message,
  });

  /// 仓库相对路径（正斜杠），如 `lib/features/home/home_page.dart`。
  final String file;

  /// 1-based 行号。
  final int line;

  /// `cross-feature` 或 `core-src`。
  final String kind;

  final String message;

  @override
  String toString() => '$file:$line: [$kind] $message';
}

/// 从 `import` / `export` 指令中抽出所有 URI（含条件 import 的备选 URI）。
final RegExp _directive = RegExp(
  r'''^\s*(?:import|export)\s+([^;]+);''',
  multiLine: true,
);

final RegExp _uriLiteral = RegExp(r'''(['"])([^'"]+)\1''');

final RegExp _featureDir = RegExp(r'^lib/features/([^/]+)/');

const String _coreSrcPrefix = 'third_party/nongda_core/lib/src/';

/// 把 import URI 解析成仓库相对路径；外部包与 dart: 返回 null。
String? resolveImportTarget(String fromFile, String uri) {
  if (uri.startsWith('package:nongda/')) {
    return 'lib/${uri.substring('package:nongda/'.length)}';
  }
  if (uri.startsWith('package:nongda_core/')) {
    return 'third_party/nongda_core/lib/${uri.substring('package:nongda_core/'.length)}';
  }
  if (uri.startsWith('dart:') || uri.startsWith('package:')) return null;
  if (!uri.startsWith('.')) return null;
  final parts = fromFile.split('/')..removeLast();
  for (final seg in uri.split('/')) {
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (seg != '.' && seg.isNotEmpty) {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

/// 检查单个文件，返回该文件的全部违规（未按白名单过滤前的原始违规）。
List<ArchViolation> analyzeSource(
  String file,
  String content, {
  Set<String> allow = const <String>{},
}) {
  final out = <ArchViolation>[];
  final fromFeature = _featureDir.firstMatch(file)?.group(1);
  for (final d in _directive.allMatches(content)) {
    final line = '\n'.allMatches(content.substring(0, d.start)).length + 1;
    final body = d.group(1)!;
    for (final m in _uriLiteral.allMatches(body)) {
      final uri = m.group(2)!;
      final target = resolveImportTarget(file, uri);
      if (target == null) continue;
      if (target.startsWith(_coreSrcPrefix) || uri.startsWith('package:nongda_core/src/')) {
        out.add(ArchViolation(
          file: file,
          line: line,
          kind: 'core-src',
          message: '禁止直接引用 nongda_core 内部实现（$uri），请改用 package:nongda_core/nongda_core.dart 顶层导出',
        ));
        continue;
      }
      if (fromFeature == null) continue;
      final toFeature = _featureDir.firstMatch(target)?.group(1);
      if (toFeature == null || toFeature == fromFeature) continue;
      if (allow.contains('$fromFeature -> $toFeature')) continue;
      out.add(ArchViolation(
        file: file,
        line: line,
        kind: 'cross-feature',
        message: '跨功能 import：features/$fromFeature -> features/$toFeature（$uri）；'
            '请改用 lib/core 或登记白名单 tools/architecture_allow.dart',
      ));
    }
  }
  return out;
}

/// 批量检查（内存文件表：key 为仓库相对路径，value 为源码），返回按 文件/行 排序的全部违规。
List<ArchViolation> analyzeAll(
  Map<String, String> files, {
  Set<String> allow = const <String>{},
}) {
  final out = <ArchViolation>[];
  for (final e in files.entries) {
    out.addAll(analyzeSource(e.key, e.value, allow: allow));
  }
  out.sort((a, b) {
    final c = a.file.compareTo(b.file);
    return c != 0 ? c : a.line.compareTo(b.line);
  });
  return out;
}
