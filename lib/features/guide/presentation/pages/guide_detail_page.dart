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
