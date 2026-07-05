import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';

bool canCreatePhotoFootprint(Photo photo) {
  return photo.hasGps && photo.takenAt != null;
}

/// 照片导入后的待确认足迹页。
class PhotoFootprintDraftPage extends ConsumerStatefulWidget {
  const PhotoFootprintDraftPage({super.key, required this.photoIds});

  final List<String> photoIds;

  @override
  ConsumerState<PhotoFootprintDraftPage> createState() =>
      _PhotoFootprintDraftPageState();
}

class _PhotoFootprintDraftPageState
    extends ConsumerState<PhotoFootprintDraftPage> {
  final Set<String> _selected = {};
  final Map<String, TextEditingController> _nameCtrls = {};

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.photoIds);
  }

  @override
  void dispose() {
    for (final ctrl in _nameCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(Photo photo, int index) {
    return _nameCtrls.putIfAbsent(
      photo.id,
      () => TextEditingController(text: _defaultName(photo, index)),
    );
  }

  Future<void> _createFootprints(List<Photo> photos) async {
    final footprintRepo = ref.read(footprintRepositoryProvider);
    final photoRepo = ref.read(photoRepositoryProvider);
    var created = 0;

    for (var i = 0; i < photos.length; i++) {
      final photo = photos[i];
      if (!_selected.contains(photo.id) || !canCreatePhotoFootprint(photo)) {
        continue;
      }
      final name = _controllerFor(photo, i).text.trim();
      final footprint = await footprintRepo.create(
        Footprint(
          id: '',
          name: name.isEmpty ? _defaultName(photo, i) : name,
          lat: photo.lat!,
          lng: photo.lng!,
          type: FootprintType.attraction,
          note: '由旅行照片生成',
          photoIds: [photo.id],
          visitedAt: photo.takenAt!,
          createdAt: DateTime.now(),
        ),
      );
      await photoRepo.update(photo.copyWith(footprintId: footprint.id));
      created++;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已生成 $created 个照片足迹')),
    );
    context.go(RouteNames.map);
  }

  @override
  Widget build(BuildContext context) {
    final photoRepo = ref.watch(photoRepositoryProvider);
    final allPhotos =
        widget.photoIds.map(photoRepo.getById).whereType<Photo>().toList();
    final photos = allPhotos.where(canCreatePhotoFootprint).toList();
    final missingTakenAtCount = allPhotos
        .where((photo) => photo.hasGps && photo.takenAt == null)
        .length;
    final selectedCount =
        photos.where((photo) => _selected.contains(photo.id)).length;

    if (photos.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('生成足迹')),
        body: EmptyView(
          icon: Icons.add_location_alt_outlined,
          title: '没有可生成足迹的照片',
          subtitle: missingTakenAtCount > 0
              ? '有 $missingTakenAtCount 张照片缺少拍摄时间，无法自动生成足迹'
              : '带 GPS 和拍摄时间的旅行照片会在这里等待确认',
          action: FilledButton.icon(
            onPressed: () => context.go(RouteNames.photoImport),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('重新导入照片'),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('待生成足迹'),
        actions: [
          TextButton(
            onPressed:
                selectedCount == 0 ? null : () => _createFootprints(photos),
            child: Text('生成($selectedCount)'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.memoryMapTint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.divider, width: 0.5),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.route_outlined,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '确认地点名称后，照片会变成地图上的圆点足迹。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (missingTakenAtCount > 0) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.divider, width: 0.5),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.schedule_outlined,
                    color: AppColors.warning,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '已跳过 $missingTakenAtCount 张缺少拍摄时间的照片，无法自动生成足迹。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          for (var i = 0; i < photos.length; i++) ...[
            _DraftPhotoCard(
              photo: photos[i],
              index: i,
              selected: _selected.contains(photos[i].id),
              controller: _controllerFor(photos[i], i),
              onSelected: (selected) {
                setState(() {
                  if (selected) {
                    _selected.add(photos[i].id);
                  } else {
                    _selected.remove(photos[i].id);
                  }
                });
              },
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }

  String _defaultName(Photo photo, int index) {
    final note = photo.note?.trim();
    if (note != null && note.isNotEmpty) return note;
    final date = photo.takenAt;
    if (date == null) return '旅行照片 ${index + 1}';
    return '${date.month}月${date.day}日的足迹';
  }
}

class _DraftPhotoCard extends StatelessWidget {
  const _DraftPhotoCard({
    required this.photo,
    required this.index,
    required this.selected,
    required this.controller,
    required this.onSelected,
  });

  final Photo photo;
  final int index;
  final bool selected;
  final TextEditingController controller;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                TravelImage(
                  filePath: photo.path,
                  url: photo.path.startsWith('http') ? photo.path : null,
                  width: 92,
                  height: 92,
                  borderRadius: BorderRadius.circular(8),
                ),
                const Positioned(
                  right: 6,
                  bottom: 6,
                  child: _GpsBadge(),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _RouteDot(index: index),
                      const SizedBox(width: 6),
                      Text(
                        '照片足迹',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const Spacer(),
                      Checkbox(
                        value: selected,
                        onChanged: (value) => onSelected(value ?? false),
                      ),
                    ],
                  ),
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(
                      labelText: '地点名称',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${photo.lat!.toStringAsFixed(5)}, '
                    '${photo.lng!.toStringAsFixed(5)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GpsBadge extends StatelessWidget {
  const _GpsBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.memoryPhotoBadge,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(
        Icons.location_on,
        size: 12,
        color: AppColors.textPrimary,
      ),
    );
  }
}

class _RouteDot extends StatelessWidget {
  const _RouteDot({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: AppColors.primary,
        shape: BoxShape.circle,
      ),
      child: Text(
        '${index + 1}',
        style: const TextStyle(
          color: AppColors.textOnPrimary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
