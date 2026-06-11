import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../../../map/presentation/providers/map_providers.dart';
import '../../../share/presentation/widgets/poster_painter.dart';

/// 足迹详情
class FootprintDetailPage extends ConsumerWidget {
  const FootprintDetailPage({super.key, required this.footprintId});

  final String footprintId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(footprintRepositoryProvider);
    final fp = repo.getById(footprintId);

    if (fp == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('足迹不存在或已被删除')),
      );
    }
    final photoRepo = ref.watch(photoRepositoryProvider);
    final photos =
        fp.photoIds.map(photoRepo.getById).whereType<Photo>().toList();
    final firstPhoto = photos.isEmpty ? null : photos.first;

    return Scaffold(
      appBar: AppBar(
        title: Text(fp.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              context.push(
                RouteNames.sharePreview,
                extra: FootprintPosterData(fp),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _FootprintHero(photo: firstPhoto),
          const SizedBox(height: 16),
          Text(fp.name, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InfoChip(
                icon: Icons.location_on_outlined,
                text: fp.city ?? fp.address ?? '已记录位置',
              ),
              if (fp.visitedAt != null)
                _InfoChip(
                  icon: Icons.calendar_today_outlined,
                  text: AppDateUtils.formatDate(fp.visitedAt!),
                ),
              _InfoChip(
                icon: Icons.route_outlined,
                text:
                    '${fp.lat.toStringAsFixed(4)}, ${fp.lng.toStringAsFixed(4)}',
              ),
            ],
          ),
          const SizedBox(height: 16),
          _MiniMapCard(lat: fp.lat, lng: fp.lng),
          const SizedBox(height: 16),
          if (fp.note != null && fp.note!.isNotEmpty) ...[
            Card(
              color: AppColors.paper,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '此刻笔记',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      fp.note!,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          OutlinedButton.icon(
            onPressed: () {
              ref.read(selectedFootprintIdProvider.notifier).state = fp.id;
              context.go(RouteNames.map);
            },
            icon: const Icon(Icons.edit_location_alt_outlined),
            label: const Text('在地图查看'),
          ),
        ],
      ),
    );
  }
}

class _FootprintHero extends StatelessWidget {
  const _FootprintHero({
    required this.photo,
  });

  final Photo? photo;

  @override
  Widget build(BuildContext context) {
    final path = photo?.path;
    final url = path != null && path.startsWith('http') ? path : null;

    return AspectRatio(
      aspectRatio: 4 / 3,
      child: Stack(
        children: [
          Positioned.fill(
            child: path != null && path.isNotEmpty
                ? TravelImage(
                    filePath: path,
                    url: url,
                    borderRadius: BorderRadius.circular(8),
                  )
                : const _MapMemoryPlaceholder(),
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.add_location_alt_outlined,
                    color: AppColors.primary,
                    size: 16,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '照片足迹',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapMemoryPlaceholder extends StatelessWidget {
  const _MapMemoryPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.memoryMapTint,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CustomPaint(
        painter: _MemoryRoutePainter(),
        child: const Center(
          child: Icon(
            Icons.photo_album_outlined,
            size: 44,
            color: AppColors.primary,
          ),
        ),
      ),
    );
  }
}

class _MemoryRoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.18, size.height * 0.72)
      ..cubicTo(
        size.width * 0.3,
        size.height * 0.2,
        size.width * 0.7,
        size.height * 0.8,
        size.width * 0.84,
        size.height * 0.22,
      );
    final paint = Paint()
      ..color = AppColors.memoryRoute
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, paint);
    final dot = Paint()..color = AppColors.primary;
    canvas.drawCircle(Offset(size.width * 0.18, size.height * 0.72), 6, dot);
    canvas.drawCircle(Offset(size.width * 0.84, size.height * 0.22), 6, dot);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _MiniMapCard extends StatelessWidget {
  const _MiniMapCard({
    required this.lat,
    required this.lng,
  });

  final double lat;
  final double lng;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.memoryMapTint,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.public,
                color: AppColors.textOnPrimary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '已在地图上留下一个圆点：${lat.toStringAsFixed(5)}, '
                '${lng.toStringAsFixed(5)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
