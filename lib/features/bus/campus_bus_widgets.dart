part of 'campus_bus_page.dart';

/// 地图区域：百度地图 WebView（失败回退 InteractiveViewer + 自绘示意图）
/// + 状态胶囊 + 重置视图按钮。
class _CampusMapArea extends StatelessWidget {
  const _CampusMapArea({
    required this.buses,
    required this.nearestStation,
    required this.refPoint,
    required this.hasUserLocation,
    required this.userLocation,
    required this.controller,
    required this.mapKey,
    required this.onMapFallback,
    required this.statusText,
    required this.statusColor,
    required this.onReset,
  });

  final List<BusGps> buses;
  final BusStation nearestStation;
  final GeoPoint refPoint;
  final bool hasUserLocation;

  /// 用户真实位置（设备定位或初始参考点）；为空时地图不画用户圆点。
  final GeoPoint? userLocation;
  final TransformationController controller;
  final GlobalKey<BaiduMapViewState> mapKey;
  final ValueChanged<String> onMapFallback;
  final String statusText;
  final Color statusColor;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final pillBg = scheme.surfaceContainerLowest.withOpacity(0.94);

    // 自绘示意图：仅在 WebView 不可用 / 加载失败时显示。
    final fallback = LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return InteractiveViewer(
          transformationController: controller,
          minScale: 1,
          maxScale: 4,
          boundaryMargin: const EdgeInsets.all(32),
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: CustomPaint(
              size: size,
              painter: CampusMapPainter(
                buses: buses,
                nearestStation: nearestStation,
                refPoint: refPoint,
                hasUserLocation: hasUserLocation,
                primary: scheme.primary,
                surface: scheme.surface,
                onSurface: scheme.onSurface,
                outline: scheme.outline,
                isDark: isDark,
              ),
            ),
          ),
        );
      },
    );

    return ColoredBox(
      color: scheme.surface,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: BaiduMapView(
              key: mapKey,
              buses: buses,
              userLocation: userLocation,
              fallback: fallback,
              onFallback: onMapFallback,
            ),
          ),
          Positioned(
            top: 10,
            left: 12,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface.withOpacity(0.75),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 8,
            right: 10,
            child: Material(
              color: pillBg,
              shape: CircleBorder(
                side: BorderSide(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: IconButton(
                tooltip: '重置地图视图',
                onPressed: onReset,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                icon: Icon(
                  Icons.center_focus_strong_outlined,
                  size: 18,
                  color: scheme.onSurface.withOpacity(0.7),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 到站胶囊卡片：1号车 / 距站 114 米。
class _ArrivalCard extends StatelessWidget {
  const _ArrivalCard({required this.arrival, required this.expired});

  final BusArrival arrival;
  final bool expired;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bus = arrival.bus;
    final color = bus.isMoving ? kBusMovingColor : kBusParkedColor;
    final badgeColor = expired ? scheme.outline.withOpacity(0.55) : color;
    final id = bus.busId.isEmpty ? '校车' : '${bus.busId}号车';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: expired
            ? scheme.outline.withOpacity(isDark ? 0.10 : 0.07)
            : color.withOpacity(isDark ? 0.20 : 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: expired
              ? scheme.outlineVariant
              : color.withOpacity(isDark ? 0.50 : 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.directions_bus_filled,
                  size: 15,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            '距站 ${arrival.distanceMetersRounded} 米',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurface.withOpacity(expired ? 0.45 : 0.62),
            ),
          ),
          if (expired)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '数据已过期',
                style: TextStyle(fontSize: 10.5, color: Color(0xFFB25E09)),
              ),
            ),
        ],
      ),
    );
  }
}

class _ServiceTimeItem extends StatelessWidget {
  const _ServiceTimeItem({
    required this.label,
    required this.value,
    required this.textColor,
    required this.labelColor,
  });

  final String label;
  final String value;
  final Color textColor;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.4,
            color: labelColor,
          ),
        ),
        const SizedBox(width: 7),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
      ],
    );
  }
}
