import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'bus_models.dart';

/// 校车状态配色（与地图标记、下方卡片共用）。
const Color kBusMovingColor = Color(0xFF2E8B57);
const Color kBusParkedColor = Color(0xFFB7791F);
const Color kCampusReferenceColor = Color(0xFF2F6FED);
const Color kMetroTraceColor = Color(0xFF2F7D6B);

/// 校园示意图投影：站点与走线都是示意坐标，横纵分别拉伸铺满画布，
/// 不保证真实方位比例。
class _MapProjection {
  _MapProjection(this.size)
    : rect = Rect.fromLTRB(
        30,
        size.height < 300 ? 42 : 52,
        size.width - 30,
        size.height - 26,
      );

  final Size size;
  final Rect rect;

  Offset project(double lat, double lng) {
    final dx =
        (lng - CampusBusData.minLng) /
        (CampusBusData.maxLng - CampusBusData.minLng);
    final dy =
        (CampusBusData.maxLat - lat) /
        (CampusBusData.maxLat - CampusBusData.minLat);
    return Offset(rect.left + dx * rect.width, rect.top + dy * rect.height);
  }

  bool isInside(Offset p) => rect.inflate(8).contains(p);
}

/// 自绘校园公交示意图：网格底、线路、站点、参考点与在线车辆。
class CampusMapPainter extends CustomPainter {
  CampusMapPainter({
    required this.buses,
    required this.nearestStation,
    required this.refPoint,
    required this.hasUserLocation,
    required this.primary,
    required this.surface,
    required this.onSurface,
    required this.outline,
    required this.isDark,
  });

  /// 待绘制的在线车辆（已过滤离线 / 过期）。
  final List<BusGps> buses;
  final BusStation? nearestStation;
  final GeoPoint refPoint;
  final bool hasUserLocation;
  final Color primary;
  final Color surface;
  final Color onSurface;
  final Color outline;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 60 || size.height < 60) return;
    final projection = _MapProjection(size);

    _paintBackground(canvas, size);
    _paintGrid(canvas, size, projection);
    _paintRoutes(canvas, projection);
    _paintStations(canvas, size, projection);
    _paintReference(canvas, size, projection);
    _paintBuses(canvas, size, projection);
  }

  void _paintBackground(Canvas canvas, Size size) {
    final tint = isDark
        ? Color.alphaBlend(primary.withOpacity(0.06), surface)
        : Color.alphaBlend(primary.withOpacity(0.035), surface);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[surface, tint],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, paint);
  }

  void _paintGrid(Canvas canvas, Size size, _MapProjection projection) {
    final paint = Paint()
      ..color = outline.withOpacity(isDark ? 0.28 : 0.55)
      ..strokeWidth = 0.6;
    const step = 38.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    // 两层很淡的“校园地块”圆角块，只用来增强底图层次，不代表真实建筑。
    final patch = Paint()..color = primary.withOpacity(isDark ? 0.05 : 0.035);
    final rect = projection.rect;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          rect.left + rect.width * 0.26,
          rect.top + rect.height * 0.34,
          rect.width * 0.6,
          rect.height * 0.48,
        ),
        const Radius.circular(26),
      ),
      patch,
    );
  }

  void _paintRoutes(Canvas canvas, _MapProjection projection) {
    final mainPts = CampusBusData.mainRoute
        .map((p) => projection.project(p.lat, p.lng))
        .toList();
    final mainPath = _smoothPath(mainPts);

    // 主线：先铺一层淡色晕，再画主线。
    canvas.drawPath(
      mainPath,
      Paint()
        ..color = primary.withOpacity(0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      mainPath,
      Paint()
        ..color = primary.withOpacity(0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 地铁方向：虚线，与主线区分。
    final tracePts = CampusBusData.topTrace
        .map((p) => projection.project(p.lat, p.lng))
        .toList();
    _drawDashedPath(
      canvas,
      _smoothPath(tracePts),
      Paint()
        ..color = kMetroTraceColor.withOpacity(isDark ? 0.95 : 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
      dash: 7,
      gap: 6,
    );
  }

  void _paintStations(Canvas canvas, Size size, _MapProjection projection) {
    final isNearest = nearestStation;
    for (final station in CampusBusData.stations) {
      final p = projection.project(station.lat, station.lng);
      final nearest = isNearest?.name == station.name;
      if (nearest) {
        canvas.drawCircle(p, 11.5, Paint()..color = primary.withOpacity(0.14));
        canvas.drawCircle(
          p,
          9.5,
          Paint()
            ..color = primary.withOpacity(0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3,
        );
      }
      canvas.drawCircle(p, 4.7, Paint()..color = surface);
      canvas.drawCircle(
        p,
        4.7,
        Paint()
          ..color = primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    for (final station in CampusBusData.stations) {
      final p = projection.project(station.lat, station.lng);
      final nearest = isNearest?.name == station.name;
      _drawLabel(
        canvas,
        size,
        p,
        station.name,
        station.labelSide,
        textColor: nearest ? primary : onSurface.withOpacity(0.86),
        backgroundColor: surface.withOpacity(0.86),
        bold: nearest,
      );
    }
  }

  void _paintReference(Canvas canvas, Size size, _MapProjection projection) {
    final raw = projection.project(refPoint.lat, refPoint.lng);
    final p = Offset(
      raw.dx.clamp(projection.rect.left, projection.rect.right),
      raw.dy.clamp(projection.rect.top, projection.rect.bottom),
    );
    canvas.drawCircle(
      p,
      13,
      Paint()..color = kCampusReferenceColor.withOpacity(0.18),
    );
    canvas.drawCircle(p, 5.6, Paint()..color = surface);
    canvas.drawCircle(p, 4, Paint()..color = kCampusReferenceColor);
    _drawLabel(
      canvas,
      size,
      Offset(p.dx, p.dy - 11),
      hasUserLocation ? '您的位置' : '校园中心',
      StationLabelSide.above,
      textColor: kCampusReferenceColor,
      backgroundColor: surface.withOpacity(0.90),
      fontSize: 9.2,
    );
  }

  void _paintBuses(Canvas canvas, Size size, _MapProjection projection) {
    for (final bus in buses) {
      if (!bus.hasPosition) continue;
      final raw = projection.project(bus.lat!, bus.lng!);
      final p = Offset(
        raw.dx.clamp(projection.rect.left + 10, projection.rect.right - 10),
        raw.dy.clamp(projection.rect.top + 10, projection.rect.bottom - 10),
      );
      final color = bus.isMoving ? kBusMovingColor : kBusParkedColor;
      canvas.drawCircle(
        p.translate(0, 1.6),
        9.6,
        Paint()..color = Colors.black.withOpacity(isDark ? 0.35 : 0.16),
      );
      canvas.drawCircle(p, 9, Paint()..color = color);
      canvas.drawCircle(
        p,
        9,
        Paint()
          ..color = surface
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      final id = bus.busId;
      final tp = TextPainter(
        text: TextSpan(
          text: id,
          style: TextStyle(
            color: Colors.white,
            fontSize: id.length > 1 ? 8 : 9.6,
            fontWeight: FontWeight.w700,
            height: 1,
            letterSpacing: id.length > 1 ? -0.4 : 0,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _drawLabel(
    Canvas canvas,
    Size size,
    Offset anchor,
    String text,
    StationLabelSide side, {
    required Color textColor,
    required Color backgroundColor,
    double fontSize = 9.6,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.15,
          color: textColor,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    const gap = 7.0;
    Offset topLeft;
    switch (side) {
      case StationLabelSide.above:
        topLeft = Offset(anchor.dx - tp.width / 2, anchor.dy - gap - tp.height);
      case StationLabelSide.below:
        topLeft = Offset(anchor.dx - tp.width / 2, anchor.dy + gap);
      case StationLabelSide.left:
        topLeft = Offset(anchor.dx - gap - tp.width, anchor.dy - tp.height / 2);
      case StationLabelSide.right:
        topLeft = Offset(anchor.dx + gap, anchor.dy - tp.height / 2);
    }

    final maxX = math.max(2.0, size.width - tp.width - 2);
    final maxY = math.max(2.0, size.height - tp.height - 2);
    topLeft = Offset(topLeft.dx.clamp(2.0, maxX), topLeft.dy.clamp(2.0, maxY));

    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(topLeft.dx, topLeft.dy, tp.width, tp.height).inflate(2.5),
      const Radius.circular(3),
    );
    canvas.drawRRect(bg, Paint()..color = backgroundColor);
    tp.paint(canvas, topLeft);
  }

  Path _smoothPath(List<Offset> pts) {
    final path = Path();
    if (pts.isEmpty) return path;
    path.moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts[1].dx, pts[1].dy);
      return path;
    }
    for (var i = 1; i < pts.length - 1; i++) {
      final mid = Offset(
        (pts[i].dx + pts[i + 1].dx) / 2,
        (pts[i].dy + pts[i + 1].dy) / 2,
      );
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  void _drawDashedPath(
    Canvas canvas,
    Path path,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CampusMapPainter oldDelegate) {
    if (oldDelegate.primary != primary ||
        oldDelegate.surface != surface ||
        oldDelegate.onSurface != onSurface ||
        oldDelegate.outline != outline ||
        oldDelegate.isDark != isDark ||
        oldDelegate.hasUserLocation != hasUserLocation) {
      return true;
    }
    if (oldDelegate.refPoint.lat != refPoint.lat ||
        oldDelegate.refPoint.lng != refPoint.lng) {
      return true;
    }
    if (oldDelegate.nearestStation?.name != nearestStation?.name) return true;
    if (oldDelegate.buses.length != buses.length) return true;
    for (var i = 0; i < buses.length; i++) {
      final a = oldDelegate.buses[i];
      final b = buses[i];
      if (a.busId != b.busId ||
          a.lat != b.lat ||
          a.lng != b.lng ||
          a.status != b.status ||
          a.stale != b.stale) {
        return true;
      }
    }
    return false;
  }
}
