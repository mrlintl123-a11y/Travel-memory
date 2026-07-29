import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../data/models/footprint.dart';
import '../controllers/footprint_map_navigation_controller.dart';

class FootprintMapMarker extends StatelessWidget {
  const FootprintMapMarker({
    super.key,
    required this.footprint,
    required this.selected,
    required this.reduceMotion,
    required this.onTap,
  });

  final Footprint footprint;
  final bool selected;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = _colorOf(footprint.type);
    final colors = Theme.of(context).colorScheme;
    final displayTitle =
        const FootprintCatalogService().buildItem(footprint).displayTitle;
    final semanticsLabel = '$displayTitle，${_typeLabel(footprint.type)}，'
        '${footprint.visitTime.label}${selected ? '，已选中' : ''}';
    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      child: Tooltip(
        message: displayTitle,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : FootprintMapNavigationController.markerSelectionDuration,
                width: selected ? 40 : 32,
                height: selected ? 40 : 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? colors.onSurface : color,
                    width: selected ? 3 : 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: selected ? 0.2 : 0.08,
                      ),
                      blurRadius: selected ? 14 : 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(_iconOf(footprint.type), size: 17, color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _colorOf(FootprintType type) {
    return switch (type) {
      FootprintType.attraction => AppColors.primary,
      FootprintType.restaurant => AppColors.secondary,
      FootprintType.hotel => AppColors.info,
      FootprintType.transport => AppColors.memoryRoute,
      FootprintType.other => AppColors.accent,
    };
  }

  IconData _iconOf(FootprintType type) {
    return switch (type) {
      FootprintType.attraction => Icons.place_outlined,
      FootprintType.restaurant => Icons.restaurant_outlined,
      FootprintType.hotel => Icons.hotel_outlined,
      FootprintType.transport => Icons.directions_bus_outlined,
      FootprintType.other => Icons.bookmark_border,
    };
  }

  String _typeLabel(FootprintType type) {
    return switch (type) {
      FootprintType.attraction => '景点',
      FootprintType.restaurant => '餐厅',
      FootprintType.hotel => '酒店',
      FootprintType.transport => '交通',
      FootprintType.other => '其他',
    };
  }
}
