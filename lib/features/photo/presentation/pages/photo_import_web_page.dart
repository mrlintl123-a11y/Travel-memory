import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';

class PhotoImportPage extends ConsumerWidget {
  const PhotoImportPage({super.key});

  Future<void> _importDemoPhotos(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(photoRepositoryProvider);
    final now = DateTime.now();
    final samples = [
      Photo(
        id: '',
        path:
            'https://images.unsplash.com/photo-1500530855697-b586d89ba3ee?w=900',
        lat: 25.6065,
        lng: 100.2676,
        takenAt: now.subtract(const Duration(days: 3)),
        width: 900,
        height: 600,
        source: PhotoSource.network,
        note: 'Web 示例照片：大理古城',
      ),
      Photo(
        id: '',
        path:
            'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=900',
        lat: 25.8521,
        lng: 100.1384,
        takenAt: now.subtract(const Duration(days: 2)),
        width: 900,
        height: 600,
        source: PhotoSource.network,
        note: 'Web 示例照片：洱海',
      ),
      Photo(
        id: '',
        path:
            'https://images.unsplash.com/photo-1493246507139-91e8fad9978e?w=900',
        lat: 25.9092,
        lng: 100.1367,
        takenAt: now.subtract(const Duration(days: 1)),
        width: 900,
        height: 600,
        source: PhotoSource.network,
        note: 'Web 示例照片：喜洲',
      ),
    ];

    final ids = <String>[];
    for (final sample in samples) {
      final photo = await repo.create(sample);
      ids.add(photo.id);
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已导入 3 张 Web 示例照片')),
    );
    context.pushReplacement(RouteNames.photoFootprintDraft, extra: ids);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('导入照片')),
      body: EmptyView(
        icon: Icons.photo_library_outlined,
        title: 'Web 预览不能读取本地照片元数据',
        subtitle:
            '浏览器预览不会扫描系统相册、Finder 文件夹或 EXIF。正式端会读取用户主动选择的照片，检查 GPS 和拍摄时间后再进入确认页面。',
        accentColor: AppColors.memoryPhotoBadge,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: () => _importDemoPhotos(context, ref),
              icon: const Icon(Icons.auto_awesome_motion_outlined),
              label: const Text('导入示例照片'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => context.pop(),
              icon: const Icon(Icons.arrow_back),
              label: const Text('返回'),
            ),
          ],
        ),
      ),
    );
  }
}
