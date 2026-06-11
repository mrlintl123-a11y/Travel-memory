import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../data/models/footprint.dart';

/// 足迹列表 - 按时间轴倒序展示
class FootprintListPage extends ConsumerWidget {
  const FootprintListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(footprintRepositoryProvider);
    final list = repo.getAll()
      ..sort(
        (a, b) => (b.visitedAt ?? b.createdAt ?? DateTime.now())
            .compareTo(a.visitedAt ?? a.createdAt ?? DateTime.now()),
      );

    return Scaffold(
      appBar: AppBar(
        title: const Text('足迹'),
        actions: [
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            onPressed: () => context.push(RouteNames.photoImport),
          ),
        ],
      ),
      body: list.isEmpty
          ? EmptyView(
              icon: Icons.add_location_alt_outlined,
              title: '还没有照片足迹',
              subtitle: '先导入带定位的照片，系统会帮你把地点串成可回看的路线。',
              accentColor: AppColors.memoryRoute,
              action: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.push(RouteNames.photoImport),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('导入照片生成足迹'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => context.push(RouteNames.footprintCreate),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('手动添加地点'),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: list.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) => _FootprintTile(item: list[i]),
            ),
      floatingActionButton: list.isEmpty
          ? null
          : FloatingActionButton(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.textOnPrimary,
              onPressed: () => context.push(RouteNames.footprintCreate),
              child: const Icon(Icons.add),
            ),
    );
  }
}

class _FootprintTile extends StatelessWidget {
  const _FootprintTile({required this.item});

  final Footprint item;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: CircleAvatar(
        backgroundColor: AppColors.primaryLight,
        foregroundColor: AppColors.primary,
        child: Icon(_iconOf(item.type)),
      ),
      title: Text(
        item.name,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      subtitle: Text(
        [
          if (item.city != null) item.city,
          if (item.address != null) item.address,
        ].join(' · '),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      trailing: const Icon(Icons.chevron_right, color: AppColors.textTertiary),
      onTap: () => context.push('${RouteNames.footprintDetail}/${item.id}'),
    );
  }

  IconData _iconOf(FootprintType type) => switch (type) {
        FootprintType.attraction => Icons.place_outlined,
        FootprintType.restaurant => Icons.restaurant_outlined,
        FootprintType.hotel => Icons.hotel_outlined,
        FootprintType.transport => Icons.directions_bus_outlined,
        FootprintType.other => Icons.bookmark_outline,
      };
}
