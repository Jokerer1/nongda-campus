import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nongda_core/nongda_core.dart';

import '../../theme/app_theme.dart';

/// 课表里可选的一组克制色，按米白纸面风格调过饱和度和明度。
class CourseSwatch {
  const CourseSwatch({
    required this.id,
    required this.label,
    required this.bg,
    required this.fg,
    required this.bar,
  });

  final String id;
  final String label;
  final Color bg;
  final Color fg;
  final Color bar;
}

const courseSwatches = <CourseSwatch>[
  CourseSwatch(id: 'dai', label: '黛蓝', bg: Color(0xFFE3EAF1), fg: Color(0xFF2C4358), bar: Color(0xFF6E8FAD)),
  CourseSwatch(id: 'zhe', label: '赭石', bg: Color(0xFFF3E6DE), fg: Color(0xFF6B3A25), bar: Color(0xFFB07A5B)),
  CourseSwatch(id: 'song', label: '松绿', bg: Color(0xFFE2EDE6), fg: Color(0xFF2F5041), bar: Color(0xFF6F9B85)),
  CourseSwatch(id: 'ou', label: '藕紫', bg: Color(0xFFEDE6EF), fg: Color(0xFF4E3B55), bar: Color(0xFF967CA0)),
  CourseSwatch(id: 'hui', label: '灰蓝', bg: Color(0xFFE6EAEE), fg: Color(0xFF3C4750), bar: Color(0xFF7E8E9C)),
  CourseSwatch(id: 'xing', label: '杏黄', bg: Color(0xFFF4EBD8), fg: Color(0xFF5C4826), bar: Color(0xFFC39A55)),
  CourseSwatch(id: 'tai', label: '苔绿', bg: Color(0xFFE7EBD9), fg: Color(0xFF454E2C), bar: Color(0xFF8A9562)),
  CourseSwatch(id: 'zhu', label: '朱砂', bg: Color(0xFFF2E2DE), fg: Color(0xFF6A2E24), bar: Color(0xFFA9655A)),
  CourseSwatch(id: 'cha', label: '茶褐', bg: Color(0xFFEFE7DD), fg: Color(0xFF554233), bar: Color(0xFF9B8166)),
  CourseSwatch(id: 'qing', label: '青灰', bg: Color(0xFFE1ECEC), fg: Color(0xFF2E4B4B), bar: Color(0xFF6E9A98)),
];

CourseSwatch? swatchById(String? id) {
  if (id == null || id.isEmpty) return null;
  for (final s in courseSwatches) {
    if (s.id == id) return s;
  }
  return null;
}

/// 课表「柠檬马卡龙」默认配色：浅色底、低饱和文字、大圆角色块（用户选定的界面方案 C）。
const _macaronTones = <PalTone>[
  PalTone(Color(0xFFD3ECE0), Color(0xFF2C6A53), Color(0xFF7FB79E)), // 薄荷绿
  PalTone(Color(0xFFDCE8FA), Color(0xFF34527A), Color(0xFF7FA1D0)), // 雾蓝
  PalTone(Color(0xFFFFE6CF), Color(0xFF8B5A2B), Color(0xFFD9A26A)), // 杏橙
  PalTone(Color(0xFFFBE1E9), Color(0xFF8A3E56), Color(0xFFD08BA1)), // 樱粉
  PalTone(Color(0xFFE8E1F7), Color(0xFF56427F), Color(0xFF9C86C8)), // 香芋紫
  PalTone(Color(0xFFFBF0C8), Color(0xFF7A6320), Color(0xFFD5B45A)), // 奶黄
];

/// 课程在网格/列表/详情里使用的配色；未选自定义色时回退到按课名生成的马卡龙色。
PalTone macaronToneFor(String name) =>
    _macaronTones[name.hashCode.abs() % _macaronTones.length];

PalTone courseTone(CourseModel course, String? swatchId, Brightness brightness) {
  final swatch = swatchById(swatchId);
  if (swatch == null) {
    final t = macaronToneFor(course.name);
    if (brightness == Brightness.light) return t;
    return PalTone(
      Color.alphaBlend(t.bg.withValues(alpha: 0.14), Pal.nightSurface),
      t.bg.withValues(alpha: 0.92),
      t.bar,
    );
  }
  final light = PalTone(swatch.bg, swatch.fg, swatch.bar);
  if (brightness == Brightness.light) return light;
  return PalTone(
    Color.alphaBlend(swatch.bg.withValues(alpha: 0.14), Pal.nightSurface),
    swatch.bg.withValues(alpha: 0.92),
    swatch.bar,
  );
}

/// 自定义颜色在本地存储里的键；同一门课在不同周次展开时共用同一键。
String courseColorKey(CourseModel course) {
  if (course.id.isNotEmpty) return course.id;
  return '${course.name}|${course.dayOfWeek}|${course.startPeriod}|${course.endPeriod}';
}

/// 课程颜色偏好：本机持久化，按课程键存色号，不随导出/ICS 变化。
class CourseColorStore {
  CourseColorStore(this._store);

  final KeyValueStore _store;

  static const storageKey = 'nongda.timetable.courseColors';

  Future<Map<String, String>> load() async {
    try {
      final raw = await _store.getString(storageKey);
      if (raw == null || raw.isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final out = <String, String>{};
      decoded.forEach((k, v) {
        if (k is String && v is String && swatchById(v) != null) out[k] = v;
      });
      return out;
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> save(Map<String, String> colors) async {
    try {
      await _store.setString(storageKey, jsonEncode(colors));
    } catch (_) {
      // 写失败不影响当前会话内已生效的颜色。
    }
  }
}
