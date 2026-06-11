import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/footprint.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../providers/map_providers.dart';

class CheckinPlacesPage extends ConsumerWidget {
  const CheckinPlacesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final footprints = ref.watch(footprintRepositoryProvider).getAll()
      ..sort(
        (a, b) => (b.visitedAt ?? b.createdAt ?? DateTime.now()).compareTo(
          a.visitedAt ?? a.createdAt ?? DateTime.now(),
        ),
      );

    final cities = _cityCounts(footprints);
    final attractions = footprints
        .where((item) => item.type == FootprintType.attraction)
        .length;
    final withPhotos =
        footprints.where((item) => item.photoIds.isNotEmpty).length;

    return Scaffold(
      appBar: AppBar(title: const Text('我打卡的地点')),
      body: footprints.isEmpty
          ? EmptyView(
              icon: Icons.add_location_alt_outlined,
              title: '还没有打卡地点',
              subtitle: '从地图新建足迹，或导入带定位的照片生成打卡点。',
              accentColor: AppColors.memoryRoute,
              action: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.push(RouteNames.photoImport),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('导入照片生成打卡'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => context.push(RouteNames.footprintCreate),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('手动打卡'),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _CheckinSummary(
                  total: footprints.length,
                  cityCount: cities.length,
                  attractionCount: attractions,
                  photoCount: withPhotos,
                ),
                const SizedBox(height: 16),
                if (cities.isNotEmpty) ...[
                  Text('打卡城市', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final city in cities.entries)
                        _CityChip(name: city.key, count: city.value),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '最近打卡',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => context.push(RouteNames.footprintCreate),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新打卡'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final item in footprints) ...[
                  _CheckinTile(item: item),
                  const SizedBox(height: 10),
                ],
              ],
            ),
    );
  }

  Map<String, int> _cityCounts(List<Footprint> footprints) {
    final result = <String, int>{};
    for (final item in footprints) {
      final city = item.city ?? item.country ?? '未命名区域';
      result[city] = (result[city] ?? 0) + 1;
    }
    return result;
  }
}

class _CheckinSummary extends StatelessWidget {
  const _CheckinSummary({
    required this.total,
    required this.cityCount,
    required this.attractionCount,
    required this.photoCount,
  });

  final int total;
  final int cityCount;
  final int attractionCount;
  final int photoCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Row(
        children: [
          _Metric(label: '打卡', value: total),
          _Metric(label: '城市', value: cityCount),
          _Metric(label: '景点', value: attractionCount),
          _Metric(label: '有照片', value: photoCount),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            '$value',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 3),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _CityChip extends StatelessWidget {
  const _CityChip({required this.name, required this.count});

  final String name;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: const Icon(Icons.location_city_outlined, size: 16),
      label: Text('$name $count'),
      backgroundColor: AppColors.memoryMapTint,
      side: BorderSide.none,
    );
  }
}

class _CheckinTile extends ConsumerWidget {
  const _CheckinTile({required this.item});

  final Footprint item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        ref.read(selectedFootprintIdProvider.notifier).state = item.id;
        context.go(RouteNames.map);
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.divider, width: 0.5),
        ),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: _colorOf(item.type).withValues(alpha: 0.14),
              foregroundColor: _colorOf(item.type),
              child: Icon(_iconOf(item.type), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _subtitle(item),
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.public, color: AppColors.primary),
          ],
        ),
      ),
    );
  }

  String _subtitle(Footprint item) {
    final parts = [
      if (item.city != null) item.city,
      if (item.visitedAt != null) AppDateUtils.formatDate(item.visitedAt!),
      if (item.photoIds.isNotEmpty) '${item.photoIds.length} 张照片',
    ];
    return parts.isEmpty ? '已记录在地图上' : parts.join(' · ');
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
}
