import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';

/// 我的
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trips = ref.watch(tripRepositoryProvider).getAll().length;
    final fps = ref.watch(footprintRepositoryProvider).getAll().length;
    final photos = ref.watch(photoRepositoryProvider).getAll().length;
    final guides = ref.watch(guideRepositoryProvider).getAll().length;
    final session = ref.watch(authRepositoryProvider).currentSession;

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push(RouteNames.settings),
          ),
        ],
      ),
      body: ListView(
        children: [
          // 用户信息
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 32,
                  backgroundColor: AppColors.primaryLight,
                  child: Icon(Icons.person, color: AppColors.primary, size: 32),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session?.displayName ?? '旅行者',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        session == null
                            ? '记录走过的每一片山海'
                            : '${session.account} · 本地记录空间',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 数据
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    _Stat(
                      label: '行程',
                      value: trips,
                      onTap: () => context.go(RouteNames.trip),
                    ),
                    _Stat(
                      label: '足迹',
                      value: fps,
                      onTap: () => context.go(RouteNames.footprint),
                    ),
                    _Stat(
                      label: '照片',
                      value: photos,
                      onTap: () => context.push(RouteNames.photoGallery),
                    ),
                    _Stat(
                      label: '攻略',
                      value: guides,
                      onTap: () => context.push(RouteNames.guideList),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 列表
          _Item(
            icon: Icons.luggage_outlined,
            title: '我的行程',
            onTap: () => context.go(RouteNames.trip),
          ),
          _Item(
            icon: Icons.bookmark_outline,
            title: '我的足迹',
            onTap: () => context.go(RouteNames.footprint),
          ),
          _Item(
            icon: Icons.menu_book_outlined,
            title: '我的攻略',
            onTap: () => context.push(RouteNames.guideList),
          ),
          _Item(
            icon: Icons.photo_library_outlined,
            title: '照片库',
            onTap: () => context.push(RouteNames.photoGallery),
          ),
          _Item(
            icon: Icons.settings_outlined,
            title: '设置',
            onTap: () => context.push(RouteNames.settings),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Text(
                '$value',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '进入',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right,
                    size: 14,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.icon, required this.title, this.onTap});
  final IconData icon;
  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: AppColors.primary),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
