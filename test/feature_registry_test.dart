import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/feature_registry.dart';

void main() {
  group('FeatureRegistry', () {
    test('分组非空且与 group 字段一致', () {
      expect(FeatureRegistry.study, isNotEmpty);
      expect(FeatureRegistry.life, isNotEmpty);
      for (final e in FeatureRegistry.study) {
        expect(e.group, FeatureGroup.study, reason: '${e.key} 分组字段不符');
      }
      for (final e in FeatureRegistry.life) {
        expect(e.group, FeatureGroup.life, reason: '${e.key} 分组字段不符');
      }
      expect(
        FeatureRegistry.all.length,
        FeatureRegistry.study.length + FeatureRegistry.life.length,
      );
    });

    test('key 全局唯一', () {
      final keys = FeatureRegistry.all.map((e) => e.key).toList();
      expect(keys.toSet().length, keys.length, reason: '存在重复 key: $keys');
    });

    test('aliases 不与其他 key 冲突', () {
      final keys = FeatureRegistry.all.map((e) => e.key).toSet();
      for (final e in FeatureRegistry.all) {
        for (final alias in e.aliases) {
          expect(alias, isNotEmpty, reason: '${e.key} 的 alias 为空');
          expect(
            keys.difference(<String>{e.key}).contains(alias),
            isFalse,
            reason: '${e.key} 的 alias "$alias" 与其他 key 冲突',
          );
        }
      }
    });

    test('标题非空', () {
      for (final e in FeatureRegistry.all) {
        expect(e.title.trim(), isNotEmpty, reason: '${e.key} 标题为空');
      }
    });

    test('每条 builder 非空且返回 Widget', () {
      for (final e in FeatureRegistry.all) {
        expect(e.builder, isNotNull, reason: '${e.key} builder 为空');
        expect(e.builder(), isA<Widget>(), reason: '${e.key} builder 未返回 Widget');
      }
    });
  });
}
