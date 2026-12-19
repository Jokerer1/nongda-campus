import 'package:flutter/material.dart';

import '../core/route_utils.dart';

/// 设计语言：极简编辑风（白纸 · 细线 · 衬线标题 · 单一暗红重音）。
///
/// 信息组织借自卡片流（余额格、快捷入口、课程条目），但视觉上压掉一切
/// 阴影和彩色块，只留线条与留白。暗红色是全应用唯一的强调色。
class Pal {
  // 纸面
  static const paper = Color(0xFFFBFAF8);
  static const paperAlt = Color(0xFFF4F2ED);

  /// 卡片面：比纸面更白一档，靠圆角与细边从纸面上浮起来（不是靠阴影）。
  static const panel = Color(0xFFFFFFFF);

  // 墨色三级
  static const ink = Color(0xFF1A1A1A);
  static const inkSoft = Color(0xFF6B6B6B);
  static const inkFaint = Color(0xFF9C968B);

  // 细线
  static const rule = Color(0xFFE5E2DA);
  static const ruleSoft = Color(0xFFEFEDE7);

  // 唯一重音
  static const accent = Color(0xFF8C2F22);
  static const accentSoft = Color(0xFFB8543F);

  // 夜间
  static const nightBg = Color(0xFF131211);
  static const nightSurface = Color(0xFF1B1A18);
  static const nightInk = Color(0xFFF2EFE9);
  static const nightInkSoft = Color(0xFFA8A29A);
  static const nightRule = Color(0xFF2C2A27);
}

/// 版面尺度。参考 DayMark 的 Gutter/CardGap/CardShape：页面边距 20、
/// 卡片 26 圆角、卡与卡之间 10，行高下限 58。整套尺寸只在这里改。
class Dim {
  static const double gutter = 20;
  static const double cardRadius = 26;
  static const double cardGap = 10;
  static const double rowMin = 58;
  static const double iconBox = 24;
  /// 组内分隔线从图标右侧起，让左侧图标列保持连续。
  static const double dividerInset = 52;

  static BorderRadius get card => BorderRadius.circular(cardRadius);
}

/// 衬线家族。Android 上多数 ROM 带 Noto Serif CJK；缺失时降级为系统默认，
/// 标题会变成黑体但版式不受影响。
const _serif = 'serif';
const _serifFallback = <String>[
  'Noto Serif CJK SC',
  'NotoSerifCJK',
  'Source Han Serif SC',
  'Songti SC',
  'STSong',
];

/// 大标题：日期、姓名。字重要轻，靠字号和字距撑气场。
TextStyle displaySerif({
  double size = 32,
  Color color = Pal.ink,
  FontWeight weight = FontWeight.w400,
  double letterSpacing = 0.5,
}) =>
    TextStyle(
      fontFamily: _serif,
      fontFamilyFallback: _serifFallback,
      fontSize: size,
      height: 1.22,
      color: color,
      fontWeight: weight,
      letterSpacing: letterSpacing,
    );

/// 小标题：分区名。全大写感的细字距标签。
TextStyle labelCaps({
  Color color = Pal.inkFaint,
  double size = 11,
  double letterSpacing = 1.6,
}) =>
    TextStyle(
      fontSize: size,
      color: color,
      fontWeight: FontWeight.w600,
      letterSpacing: letterSpacing,
    );

ThemeData buildLightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Pal.accent,
    brightness: Brightness.light,
  ).copyWith(
    primary: Pal.accent,
    onPrimary: Colors.white,
    surface: Pal.paper,
    onSurface: Pal.ink,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Pal.paperAlt,
    surfaceContainer: Pal.paperAlt,
    outline: Pal.rule,
    outlineVariant: Pal.ruleSoft,
    error: Pal.accent,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    pageTransitionsTheme: kSlideFadePageTransitionsTheme,
    scaffoldBackgroundColor: Pal.paper,
    splashFactory: InkSparkle.splashFactory,
    dividerTheme: const DividerThemeData(
      color: Pal.rule,
      thickness: 1,
      space: 1,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Pal.paper,
      foregroundColor: Pal.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: Pal.ink,
        letterSpacing: 0.2,
      ),
    ),
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Pal.ink),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Pal.ink),
      titleSmall: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Pal.ink),
      bodyLarge: TextStyle(fontSize: 15, color: Pal.ink, height: 1.5),
      bodyMedium: TextStyle(fontSize: 13.5, color: Pal.inkSoft, height: 1.5),
      bodySmall: TextStyle(fontSize: 12, color: Pal.inkSoft, height: 1.45),
      labelSmall: TextStyle(fontSize: 11, color: Pal.inkFaint, letterSpacing: 0.4),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: Pal.rule),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        side: BorderSide(color: Pal.rule),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: false,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: UnderlineInputBorder(borderSide: BorderSide(color: Pal.rule)),
      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Pal.rule)),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: Pal.accent, width: 1.4),
      ),
      hintStyle: TextStyle(color: Pal.inkFaint, fontSize: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Pal.ink,
        foregroundColor: Pal.paper,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        textStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Pal.accent,
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Pal.ink,
        side: const BorderSide(color: Pal.rule),
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      backgroundColor: Pal.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected) ? Pal.ink : Pal.inkFaint,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 21,
          color: states.contains(WidgetState.selected) ? Pal.accent : Pal.inkFaint,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: Pal.ink,
      side: const BorderSide(color: Pal.rule),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
      labelStyle: const TextStyle(fontSize: 12.5, color: Pal.ink),
      secondaryLabelStyle: const TextStyle(fontSize: 12.5, color: Pal.paper),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
  );
}

ThemeData buildDarkTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Pal.accent,
    brightness: Brightness.dark,
  ).copyWith(
    primary: const Color(0xFFE08A76),
    onPrimary: Pal.nightBg,
    surface: Pal.nightBg,
    onSurface: Pal.nightInk,
    surfaceContainerLowest: Pal.nightSurface,
    surfaceContainerLow: Pal.nightSurface,
    surfaceContainer: Pal.nightSurface,
    outline: Pal.nightRule,
    outlineVariant: Pal.nightRule,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    pageTransitionsTheme: kSlideFadePageTransitionsTheme,
    scaffoldBackgroundColor: Pal.nightBg,
    dividerTheme: const DividerThemeData(
      color: Pal.nightRule,
      thickness: 1,
      space: 1,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Pal.nightBg,
      foregroundColor: Pal.nightInk,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: Pal.nightInk,
      ),
    ),
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Pal.nightInk),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Pal.nightInk),
      titleSmall: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Pal.nightInk),
      bodyLarge: TextStyle(fontSize: 15, color: Pal.nightInk, height: 1.5),
      bodyMedium: TextStyle(fontSize: 13.5, color: Pal.nightInkSoft, height: 1.5),
      bodySmall: TextStyle(fontSize: 12, color: Pal.nightInkSoft, height: 1.45),
      labelSmall: TextStyle(fontSize: 11, color: Pal.nightInkSoft, letterSpacing: 0.4),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Pal.nightSurface,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: Pal.nightRule),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: false,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: UnderlineInputBorder(borderSide: BorderSide(color: Pal.nightRule)),
      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Pal.nightRule)),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: Color(0xFFE08A76), width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Pal.nightInk,
        foregroundColor: Pal.nightBg,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      backgroundColor: Pal.nightBg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? Pal.nightInk
              : Pal.nightInkSoft,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 21,
          color: states.contains(WidgetState.selected)
              ? const Color(0xFFE08A76)
              : Pal.nightInkSoft,
        ),
      ),
    ),
  );
}

/// 课程块配色：低饱和水彩，配合极简风不喧宾夺主。
class PalTone {
  const PalTone(this.bg, this.fg, this.bar);
  final Color bg;
  final Color fg;
  final Color bar;
}

const _tonesLight = <PalTone>[
  PalTone(Color(0xFFE1E8EE), Color(0xFF2C3E50), Color(0xFF5B7A99)),
  PalTone(Color(0xFFEFE2D6), Color(0xFF6B4226), Color(0xFFB07A4E)),
  PalTone(Color(0xFFDDE9E2), Color(0xFF2F5D4A), Color(0xFF5E9B7E)),
  PalTone(Color(0xFFEADFE8), Color(0xFF5A3455), Color(0xFF96708E)),
  PalTone(Color(0xFFE2E6EC), Color(0xFF3A4055), Color(0xFF6E7899)),
  PalTone(Color(0xFFEFE5DA), Color(0xFF6B4B2A), Color(0xFFAE8452)),
  PalTone(Color(0xFFE6EADA), Color(0xFF4A5330), Color(0xFF828C5B)),
];

PalTone toneFor(String key, Brightness brightness) {
  final i = key.hashCode.abs() % _tonesLight.length;
  final light = _tonesLight[i];
  if (brightness == Brightness.light) return light;
  return PalTone(
    Color.alphaBlend(light.bg.withValues(alpha: 0.14), Pal.nightSurface),
    light.bg.withValues(alpha: 0.92),
    light.bar,
  );
}
