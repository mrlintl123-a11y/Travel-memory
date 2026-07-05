import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../share/presentation/widgets/poster_painter.dart';

/// 攻略详情
class GuideDetailPage extends ConsumerWidget {
  const GuideDetailPage({super.key, required this.guideId});
  final String guideId;

  Future<void> _deleteGuide(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除攻略'),
        content: const Text('删除后只会移除你的本地攻略，不会影响发现页精选攻略摘要。'),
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
    await ref.read(guideRepositoryProvider).delete(guideId);
    ref.invalidate(guideRepositoryProvider);
    if (!context.mounted) return;
    context.go(RouteNames.guideList);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('攻略已删除')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(guideRepositoryProvider);
    final guide = repo.getById(guideId);

    if (guide == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('攻略不存在')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('攻略'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '编辑攻略',
            onPressed: () async {
              await context.push(RouteNames.guideEdit, extra: guide.id);
              ref.invalidate(guideRepositoryProvider);
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除攻略',
            onPressed: () => _deleteGuide(context, ref),
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              context.push(
                RouteNames.sharePreview,
                extra: GuidePosterData(guide),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(guide.title, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          if (guide.destination != null)
            Text(
              '目的地：${guide.destination}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 16),
          Text(guide.content, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}
