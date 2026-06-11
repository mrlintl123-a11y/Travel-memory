import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/trip_memory_palette.dart';
import '../../../share/presentation/widgets/poster_painter.dart';

/// 行程详情
class TripDetailPage extends ConsumerWidget {
  const TripDetailPage({super.key, required this.tripId});
  final String tripId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(tripRepositoryProvider);
    final trip = repo.getById(tripId);

    if (trip == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('行程不存在')),
      );
    }

    final fpRepo = ref.watch(footprintRepositoryProvider);
    final fps = fpRepo.getByTrip(tripId);
    final palette = trip.memoryPalette;

    return Scaffold(
      appBar: AppBar(
        title: Text(trip.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              context.push(
                RouteNames.sharePreview,
                extra: TripPosterData(trip, footprintCount: fps.length),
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
              color: AppColors.paper,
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
              Text(
                '按回忆路线排列',
                style: Theme.of(context).textTheme.bodySmall,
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
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.primary.withValues(alpha: 0.18)),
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
                      color: palette.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          CustomPaint(
            painter: _HeaderRoutePainter(color: palette.route),
            child: const SizedBox(height: 56, width: double.infinity),
          ),
          const SizedBox(height: 14),
          Text(title, style: Theme.of(context).textTheme.headlineMedium),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(label, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _EmptyFootprintCard extends StatelessWidget {
  const _EmptyFootprintCard({required this.palette});

  final TripMemoryPalette palette;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.paper,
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
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Text(
            '${index + 1}',
            style: TextStyle(
              color: palette.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        title: Text(footprint.name),
        subtitle: Text(
          [
            if (footprint.city != null) footprint.city,
            if (footprint.visitedAt != null)
              AppDateUtils.formatDate(footprint.visitedAt!),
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
