import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme_tokens.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/repositories/footprint_repository.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../data/models/trip.dart';
import '../../../../data/models/trip_memory_palette.dart';

/// 行程列表
class TripListPage extends ConsumerWidget {
  const TripListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(tripRepositoryProvider);
    final fpRepo = ref.watch(footprintRepositoryProvider);
    final list = repo.getAll();

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('行程'),
          bottom: list.isEmpty
              ? null
              : TabBar(
                  tabs: const [
                    Tab(text: '计划中'),
                    Tab(text: '进行中'),
                    Tab(text: '已完成'),
                  ],
                  indicatorColor: Theme.of(context).colorScheme.primary,
                  labelColor: Theme.of(context).colorScheme.onSurface,
                  unselectedLabelColor:
                      Theme.of(context).colorScheme.onSurfaceVariant,
                ),
        ),
        body: list.isEmpty
            ? EmptyView(
                icon: Icons.photo_album_outlined,
                title: '还没有旅行相册',
                subtitle: '导入一组带定位的照片，或先为一趟旅程设定回忆色。',
                accentColor: AppColors.secondary,
                action: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: () => context.push(RouteNames.photoImport),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('导入照片'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => context.push(RouteNames.tripEdit),
                      icon: const Icon(Icons.add),
                      label: const Text('新建旅行相册'),
                    ),
                  ],
                ),
              )
            : TabBarView(
                children: [
                  _tripList(context, list, TripStatus.planning, fpRepo),
                  _tripList(context, list, TripStatus.ongoing, fpRepo),
                  _tripList(context, list, TripStatus.finished, fpRepo),
                ],
              ),
        floatingActionButton: list.isEmpty
            ? null
            : FloatingActionButton(
                onPressed: () => context.push(RouteNames.tripEdit),
                child: const Icon(Icons.add),
              ),
      ),
    );
  }

  Widget _tripList(
    BuildContext context,
    List<Trip> all,
    TripStatus status,
    FootprintRepository fpRepo,
  ) {
    final filtered = all.where((t) => t.status == status).toList();
    if (filtered.isEmpty) {
      return const EmptyView(
        icon: Icons.photo_album_outlined,
        title: '这个册页还没有内容',
        subtitle: '有照片和足迹后，这里会按旅程整理成册。',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: filtered.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, i) => _TripCard(
        trip: filtered[i],
        footprintCount: fpRepo.getByTrip(filtered[i].id).length,
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  const _TripCard({
    required this.trip,
    required this.footprintCount,
  });

  final Trip trip;
  final int footprintCount;

  @override
  Widget build(BuildContext context) {
    final palette = trip.memoryPalette;
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.softTint(palette.primary, alpha: 0.09),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => context.push('${RouteNames.tripDetail}/${trip.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _MemoryCover(palette: palette, status: trip.status),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _StatusDot(
                          color: colors.accentGraphic(
                            _statusColor(trip.status),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _statusName(trip.status),
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                        const Spacer(),
                        Text(
                          palette.name,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      trip.title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      AppDateUtils.formatTripRange(
                        trip.startDate,
                        trip.endDate,
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _MetaChip(
                          label: '${trip.days} 天',
                          color: palette.primary,
                        ),
                        _MetaChip(
                          label: '$footprintCount 个足迹',
                          color: palette.route,
                        ),
                        for (final d in trip.destinations.take(2))
                          _MetaChip(label: d, color: palette.secondary),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _statusColor(TripStatus s) => switch (s) {
        TripStatus.planning => AppColors.secondary,
        TripStatus.ongoing => AppColors.accent,
        TripStatus.finished => AppColors.primary,
      };

  String _statusName(TripStatus s) => switch (s) {
        TripStatus.planning => '计划中',
        TripStatus.ongoing => '进行中',
        TripStatus.finished => '已完成',
      };
}

class _MemoryCover extends StatelessWidget {
  const _MemoryCover({
    required this.palette,
    required this.status,
  });

  final TripMemoryPalette palette;
  final TripStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 84,
      height: 98,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outline, width: 0.5),
      ),
      padding: const EdgeInsets.all(8),
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: colors.softTint(palette.primary, alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          Positioned(
            left: 12,
            top: 16,
            bottom: 22,
            child: CustomPaint(
              painter: _RouteLinePainter(
                color: colors.accentGraphic(palette.route),
              ),
              size: const Size(44, 48),
            ),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            right: 8,
            child: Row(
              children: [
                _SmallDot(color: palette.primary),
                _SmallDot(color: palette.secondary),
                _SmallDot(color: palette.route),
              ],
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: Icon(
              status == TripStatus.finished
                  ? Icons.photo_album_outlined
                  : Icons.map_outlined,
              size: 18,
              color: colors.accentGraphic(palette.primary),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteLinePainter extends CustomPainter {
  const _RouteLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(4, size.height - 4)
      ..cubicTo(
        size.width * 0.2,
        size.height * 0.3,
        size.width * 0.8,
        size.height * 0.7,
        size.width - 4,
        4,
      );
    canvas.drawPath(path, paint);

    final dotPaint = Paint()..color = color;
    canvas.drawCircle(Offset(4, size.height - 4), 4, dotPaint);
    canvas.drawCircle(Offset(size.width - 4, 4), 4, dotPaint);
    canvas.drawCircle(
      Offset(size.width * 0.52, size.height * 0.48),
      3,
      dotPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _RouteLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _SmallDot extends StatelessWidget {
  const _SmallDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.softTint(color, alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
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
