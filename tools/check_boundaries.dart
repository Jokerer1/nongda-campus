// 架构边界检查器：扫描 lib/**/*.dart 的 import/export，列出未登记的违规。
//
// 用法（仓库根目录）：
//   dart run tools/check_boundaries.dart
// 退出码：0 = 无未登记违规；1 = 存在未登记违规（新增违规必须失败）。
import 'dart:io';

import 'arch_rules.dart';
import 'architecture_allow.dart';

void main() {
  final root = Directory.current;
  final libDir = Directory('${root.path}/lib');
  if (!libDir.existsSync()) {
    stderr.writeln('找不到 lib 目录：${libDir.path}');
    exit(2);
  }
  final files = <String, String>{};
  for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(root.path.length + 1).replaceAll('\\', '/');
    files[rel] = entity.readAsStringSync();
  }
  final violations = analyzeAll(files, allow: kCrossFeatureAllow);
  final cross = violations.where((v) => v.kind == 'cross-feature').length;
  final core = violations.where((v) => v.kind == 'core-src').length;
  stdout.writeln('扫描 lib/**/*.dart：${files.length} 个文件');
  stdout.writeln('白名单登记：${kCrossFeatureAllow.length} 对（tools/architecture_allow.dart）');
  stdout.writeln('未登记违规：共 ${violations.length} 条（cross-feature=$cross, core-src=$core）');
  for (final v in violations) {
    stdout.writeln('${v.file}:${v.line}: [${v.kind}] ${v.message}');
  }
  exit(violations.isEmpty ? 0 : 1);
}
