import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../data/models/footprint.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../providers/map_providers.dart';

/// 地图底部：选中的足迹信息卡片
class FootprintInfoCard extends ConsumerWidget {
  const FootprintInfoCard({super.key, required this.footprintId});

  final String footprintId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fp = ref.watch(footprintRepositoryProvider).getById(footprintId);
    final colors = Theme.of(context).colorScheme;

    if (fp == null) return const SizedBox.shrink();
    final photoRepo = ref.watch(photoRepositoryProvider);
    final linkedPhotos = photoRepo
        .getAll()
        .where(
          (photo) =>
              fp.photoIds.contains(photo.id) || photo.footprintId == fp.id,
        )
        .toList();
    final firstPhoto = linkedPhotos.isEmpty ? null : linkedPhotos.first;
    final catalogItem = const FootprintCatalogService().buildItem(
      fp,
      linkedPhotos: linkedPhotos,
    );

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.outline),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(
                alpha: colors.brightness == Brightness.light ? 0.16 : 0.34,
              ),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        padding: const EdgeInsets.all(12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FootprintPhotoPreview(
              type: fp.type,
              filePath: firstPhoto?.path,
              hasGps: fp.lat != 0 && fp.lng != 0,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          catalogItem.displayTitle,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(color: colors.onSurface),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          ref.read(selectedFootprintIdProvider.notifier).state =
                              null;
                        },
                      ),
                    ],
                  ),
                  Text(
                    [
                      catalogItem.location.pathLabel,
                      if (catalogItem.location.isApproximate) '近似地区',
                      if (fp.address?.trim().isNotEmpty == true) fp.address!,
                    ].join(' · '),
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (fp.note != null && fp.note!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      fp.note!,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: colors.onSurface),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        fp.visitTime.label,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(width: 16),
                      if (fp.photoIds.isNotEmpty) ...[
                        Icon(
                          Icons.photo_outlined,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${fp.photoIds.length} 张照片',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          ref.read(selectedFootprintIdProvider.notifier).state =
                              null;
                          context
                              .push('${RouteNames.footprintDetail}/${fp.id}');
                        },
                        child: const Text('查看详情'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FootprintPhotoPreview extends StatelessWidget {
  const _FootprintPhotoPreview({
    required this.type,
    required this.filePath,
    required this.hasGps,
  });

  final FootprintType type;
  final String? filePath;
  final bool hasGps;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final url =
        filePath != null && filePath!.startsWith('http') ? filePath : null;
    final color = switch (type) {
      FootprintType.attraction => colors.primary,
      FootprintType.restaurant => colors.secondary,
      FootprintType.hotel => AppColors.info,
      FootprintType.transport => AppColors.info,
      FootprintType.other => colors.tertiary,
    };
    return Stack(
      children: [
        Container(
          width: 76,
          height: 86,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.outline, width: 0.5),
          ),
          child: (filePath != null && filePath!.isNotEmpty) || url != null
              ? TravelImage(
                  filePath: filePath,
                  url: url,
                  width: 76,
                  height: 86,
                  borderRadius: BorderRadius.circular(8),
                )
              : Icon(_iconOf(type), color: color, size: 26),
        ),
        if (hasGps)
          const Positioned(
            right: 6,
            bottom: 6,
            child: _GpsDot(),
          ),
      ],
    );
  }

  IconData _iconOf(FootprintType t) => switch (t) {
        FootprintType.attraction => Icons.place_outlined,
        FootprintType.restaurant => Icons.restaurant_outlined,
        FootprintType.hotel => Icons.hotel_outlined,
        FootprintType.transport => Icons.directions_bus_outlined,
        FootprintType.other => Icons.bookmark_outline,
      };
}

class _GpsDot extends StatelessWidget {
  const _GpsDot();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.location_on,
        size: 12,
        color: colors.onSecondaryContainer,
      ),
    );
  }
}
