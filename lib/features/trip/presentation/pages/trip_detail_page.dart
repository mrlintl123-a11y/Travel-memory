import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme_tokens.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/photo.dart';
import '../../../../data/models/trip.dart';
import '../../../../data/models/trip_memory_palette.dart';
import '../../../share/presentation/widgets/poster_painter.dart';

/// 行程详情
class TripDetailPage extends ConsumerStatefulWidget {
  const TripDetailPage({super.key, required this.tripId});
  final String tripId;

  @override
  ConsumerState<TripDetailPage> createState() => _TripDetailPageState();
}

class _TripDetailPageState extends ConsumerState<TripDetailPage> {
  Future<void> _openFootprintPicker(
    Trip trip,
    List<Footprint> linkedFootprints,
  ) async {
    final allFootprints = ref.read(footprintRepositoryProvider).getAll()
      ..sort(
        (a, b) {
          final comparison = FlexibleTime.compare(
            a.visitTime,
            b.visitTime,
            descending: true,
          );
          return comparison != 0 ? comparison : a.id.compareTo(b.id);
        },
      );
    if (allFootprints.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有可添加的足迹')),
      );
      return;
    }

    final linkedIds = linkedFootprints.map((item) => item.id).toSet();
    final selectedIds = <String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.add_location_alt_outlined,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '添加足迹',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '已在当前行程中的足迹会保持已添加状态，不会重复写入。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final footprint in allFootprints)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: linkedIds.contains(footprint.id) ||
                          selectedIds.contains(footprint.id),
                      onChanged: linkedIds.contains(footprint.id)
                          ? null
                          : (checked) {
                              setSheetState(() {
                                if (checked ?? false) {
                                  selectedIds.add(footprint.id);
                                } else {
                                  selectedIds.remove(footprint.id);
                                }
                              });
                            },
                      title: Text(
                        const FootprintCatalogService()
                            .buildItem(footprint)
                            .displayTitle,
                      ),
                      subtitle: Text(
                        linkedIds.contains(footprint.id)
                            ? '已添加'
                            : footprint.tripId != null &&
                                    footprint.tripId != trip.id
                                ? '已在其他行程，保存后会移动到这里'
                                : [
                                    if (footprint.city != null) footprint.city,
                                    footprint.visitTime.label,
                                  ].join(' · '),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: selectedIds.isEmpty
                        ? null
                        : () async {
                            await ref
                                .read(tripRepositoryProvider)
                                .addFootprints(trip.id, selectedIds);
                            ref.invalidate(tripRepositoryProvider);
                            ref.invalidate(footprintRepositoryProvider);
                            if (mounted) setState(() {});
                            if (sheetContext.mounted) {
                              Navigator.pop(sheetContext);
                            }
                            if (!mounted) return;
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text('已添加 ${selectedIds.length} 个足迹'),
                              ),
                            );
                          },
                    icon: const Icon(Icons.check),
                    label: Text('添加 ${selectedIds.length} 个足迹'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _deleteTrip(Trip trip) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除行程'),
        content: const Text('删除行程不会删除其中的足迹，但会清除足迹与该行程的关联。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(tripRepositoryProvider).delete(trip.id);
    ref.invalidate(tripRepositoryProvider);
    ref.invalidate(footprintRepositoryProvider);
    if (!mounted) return;
    context.go(RouteNames.trip);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('行程已删除，足迹仍保留')),
    );
  }

  List<Photo> _photosForTrip(List<Footprint> footprints, List<Photo> photos) {
    final footprintIds = footprints.map((item) => item.id).toSet();
    final photoById = {for (final photo in photos) photo.id: photo};
    final result = <String, Photo>{};
    for (final footprint in footprints) {
      for (final photoId in footprint.photoIds) {
        final photo = photoById[photoId];
        if (photo != null) result[photo.id] = photo;
      }
    }
    for (final photo in photos) {
      if (photo.tripId == widget.tripId ||
          (photo.footprintId != null &&
              footprintIds.contains(photo.footprintId))) {
        result[photo.id] = photo;
      }
    }
    final list = result.values.toList();
    list.sort(
      (a, b) {
        final comparison = FlexibleTime.compare(
          a.captureTime,
          b.captureTime,
          descending: true,
        );
        return comparison != 0 ? comparison : a.id.compareTo(b.id);
      },
    );
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(tripRepositoryProvider);
    final trip = repo.getById(widget.tripId);

    if (trip == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('行程不存在')),
      );
    }

    final fpRepo = ref.watch(footprintRepositoryProvider);
    final fps = fpRepo.getByTrip(widget.tripId);
    final tripPhotos = _photosForTrip(
      fps,
      ref.watch(photoRepositoryProvider).getAll(),
    );
    final palette = trip.memoryPalette;

    return Scaffold(
      appBar: AppBar(
        title: Text(trip.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '编辑行程',
            onPressed: () async {
              await context.push(RouteNames.tripEdit, extra: trip.id);
              if (!mounted) return;
              ref.invalidate(tripRepositoryProvider);
              setState(() {});
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除行程',
            onPressed: () => _deleteTrip(trip),
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              context.push(
                RouteNames.sharePreview,
                extra: TripPosterData(
                  trip,
                  footprintCount: fps.length,
                  photos: [
                    for (final photo in tripPhotos.take(6))
                      TripPosterPhoto.fromPhoto(photo),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _TripMemoryHeader(
            title: trip.title,
            date: AppDateUtils.formatTripRange(trip.startDate, trip.endDate),
            days: trip.days,
            footprintCount: fps.length,
            palette: palette,
          ),
          const SizedBox(height: 16),
          if ((trip.description ?? '').isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  trip.description!,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Text(
                '足迹 (${fps.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _openFootprintPicker(trip, fps),
                icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                label: const Text('添加足迹'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (fps.isEmpty)
            _EmptyFootprintCard(palette: palette)
          else
            Column(
              children: [
                for (var i = 0; i < fps.length; i++)
                  _TripFootprintTile(
                    footprint: fps[i],
                    index: i,
                    palette: palette,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TripMemoryHeader extends StatelessWidget {
  const _TripMemoryHeader({
    required this.title,
    required this.date,
    required this.days,
    required this.footprintCount,
    required this.palette,
  });

  final String title;
  final String date;
  final int days;
  final int footprintCount;
  final TripMemoryPalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final primary = colors.accentGraphic(palette.primary);
    final route = colors.accentGraphic(palette.route);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.softTint(palette.primary, alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: primary.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _PaletteDots(palette: palette),
              const Spacer(),
              Text(
                palette.name,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          CustomPaint(
            painter: _HeaderRoutePainter(color: route),
            child: const SizedBox(height: 56, width: double.infinity),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          Text(date, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              _HeaderChip(label: '$days 天', color: palette.primary),
              _HeaderChip(label: '$footprintCount 个足迹', color: palette.route),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaletteDots extends StatelessWidget {
  const _PaletteDots({required this.palette});

  final TripMemoryPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _Dot(color: palette.primary),
        _Dot(color: palette.secondary),
        _Dot(color: palette.route),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      margin: const EdgeInsets.only(right: 5),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _HeaderRoutePainter extends CustomPainter {
  const _HeaderRoutePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(8, size.height - 10)
      ..cubicTo(
        size.width * 0.25,
        8,
        size.width * 0.6,
        size.height - 4,
        size.width - 8,
        10,
      );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    final dotPaint = Paint()..color = color;
    canvas.drawCircle(Offset(8, size.height - 10), 5, dotPaint);
    canvas.drawCircle(Offset(size.width - 8, 10), 5, dotPaint);
    canvas.drawCircle(
      Offset(size.width * 0.52, size.height * 0.45),
      4,
      dotPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _HeaderRoutePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HeaderChip extends StatelessWidget {
  const _HeaderChip({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.softTint(color, alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colors.accentGraphic(color).withValues(alpha: 0.28),
          width: 0.5,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurface,
            ),
      ),
    );
  }
}

class _EmptyFootprintCard extends StatelessWidget {
  const _EmptyFootprintCard({required this.palette});

  final TripMemoryPalette palette;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(Icons.add_location_alt_outlined, color: palette.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '这趟旅行还没有足迹，可以从照片导入生成。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TripFootprintTile extends StatelessWidget {
  const _TripFootprintTile({
    required this.footprint,
    required this.index,
    required this.palette,
  });

  final Footprint footprint;
  final int index;
  final TripMemoryPalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.accentGraphic(palette.primary);
    final displayTitle =
        const FootprintCatalogService().buildItem(footprint).displayTitle;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.softTint(palette.primary, alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Text(
            '${index + 1}',
            style: TextStyle(
              color: accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        title: Text(displayTitle),
        subtitle: Text(
          [
            if (footprint.city != null) footprint.city,
            footprint.visitTime.label,
          ].join(' · '),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(
          '${RouteNames.footprintDetail}/${footprint.id}',
        ),
      ),
    );
  }
}
