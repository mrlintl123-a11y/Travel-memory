import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';

/// 照片库 - 按时间倒序展示
class PhotoGalleryPage extends ConsumerWidget {
  const PhotoGalleryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(photoRepositoryProvider);
    final all = repo.getAll()
      ..sort(
        (a, b) => (b.takenAt ?? DateTime.now())
            .compareTo(a.takenAt ?? DateTime.now()),
      );

    if (all.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('照片库')),
        body: const EmptyView(
          icon: Icons.photo_library_outlined,
          title: '照片库还是空的',
          subtitle: '从系统相册导入后会自动出现在这里',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('照片库')),
      body: GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
        ),
        itemCount: all.length,
        itemBuilder: (_, i) => _PhotoTile(photo: all[i]),
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.photo});
  final Photo photo;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: TravelImage(
            filePath: photo.path,
            url: photo.path.startsWith('http') ? photo.path : null,
            fit: BoxFit.cover,
          ),
        ),
        if (photo.hasGps)
          const Positioned(
            right: 4,
            bottom: 4,
            child: Icon(
              Icons.location_on,
              size: 16,
              color: Colors.white,
              shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
            ),
          ),
      ],
    );
  }
}
