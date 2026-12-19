import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// 统一页面转场：轻微滑动 + 线性淡入。
///
/// 对照上游 `route_utils.dart`：
/// - 纵向入场：从下方 5% 屏高滑入（`Offset(0, 0.05)`）；
/// - 横向入场：从右侧 8% 屏宽滑入（`Offset(0.08, 0)`）；
/// - 位移曲线 `easeOutCubic`，透明度跟随动画线性变化；
/// - 背景 `barrierColor: null`，避免深色模式下闪白。
const Offset kSlideFadeUpBegin = Offset(0, 0.05);
const Offset kSlideFadeHorizontalBegin = Offset(0.08, 0);

/// 首页内 push 的统一转场时长（要求 220–280ms）。
const Duration kSlideFadeDuration = Duration(milliseconds: 260);

/// 主题级页面转场：让所有 `MaterialPageRoute` 也走 Slide+Fade，
/// 时长通过 [transitionDuration] 传给路由（Flutter 3.50 起生效）。
class SlideFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const SlideFadePageTransitionsBuilder({
    this.begin = kSlideFadeUpBegin,
  });

  final Offset begin;

  @override
  Duration get transitionDuration => kSlideFadeDuration;

  @override
  Duration get reverseTransitionDuration => kSlideFadeDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _SlideFadeTransition(
      animation: animation,
      begin: begin,
      child: child,
    );
  }
}

class _SlideFadeTransition extends StatelessWidget {
  const _SlideFadeTransition({
    required this.animation,
    required this.begin,
    required this.child,
  });

  final Animation<double> animation;
  final Offset begin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final slide = animation.drive(
      Tween<Offset>(begin: begin, end: Offset.zero)
          .chain(CurveTween(curve: Curves.easeOutCubic)),
    );
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(position: slide, child: child),
    );
  }
}

/// 主题级转场表：Android/桌面走 Slide+Fade，iOS/macOS 保留 Cupertino（不破坏边缘返回手势）。
const PageTransitionsTheme kSlideFadePageTransitionsTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: SlideFadePageTransitionsBuilder(),
    TargetPlatform.fuchsia: SlideFadePageTransitionsBuilder(),
    TargetPlatform.linux: SlideFadePageTransitionsBuilder(),
    TargetPlatform.windows: SlideFadePageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
  },
);

/// 与主题一致的页面路由：260ms、Slide+Fade、easeOutCubic、barrierColor null。
///
/// 用 [PageRouteBuilder] 而不是 MaterialPageRoute，是为了让转场时长不依赖
/// 路由默认值，同时保持 opaque 与系统返回手势 / PopScope 的行为不变。
Route<T> slideFadeRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
  Offset begin = kSlideFadeUpBegin,
}) {
  return PageRouteBuilder<T>(
    settings: settings,
    transitionDuration: kSlideFadeDuration,
    reverseTransitionDuration: kSlideFadeDuration,
    opaque: true,
    barrierColor: null,
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return _SlideFadeTransition(
        animation: animation,
        begin: begin,
        child: child,
      );
    },
  );
}

/// 横向版（8% 右侧滑入），供同级切换页面使用。
Route<T> slideFadeHorizontalRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
}) {
  return slideFadeRoute<T>(
    builder: builder,
    settings: settings,
    begin: kSlideFadeHorizontalBegin,
  );
}
