import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/photo_library_status.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';
import 'photo_duplicate_cleanup_page_route.dart';

/// 照片库 - 按时间倒序展示
class PhotoGalleryPage extends ConsumerStatefulWidget {
  const PhotoGalleryPage({super.key});

  @override
  ConsumerState<PhotoGalleryPage> createState() => _PhotoGalleryPageState();
}

class _PhotoGalleryPageState extends ConsumerState<PhotoGalleryPage> {
  final Set<String> _selected = {};
  bool _editing = false;
  PhotoLibraryCategory _category = PhotoLibraryCategory.all;

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(photoRepositoryProvider);
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final statusResolver = PhotoLibraryStatusResolver(footprints);
    final all = repo.getAll()
      ..sort(
        (a, b) {
          final comparison = FlexibleTime.compare(
            a.captureTime,
            b.captureTime,
            descending: true,
          );
          if (comparison != 0) return comparison;
          final importedComparison = (b.importedAt?.millisecondsSinceEpoch ?? 0)
              .compareTo(a.importedAt?.millisecondsSinceEpoch ?? 0);
          return importedComparison != 0
              ? importedComparison
              : a.id.compareTo(b.id);
        },
      );
    final visible = all
        .where((photo) => statusResolver.factsFor(photo).matches(_category))
        .toList();

    return Scaffold(
      appBar: AppBar(
        leading: _buildBackButton(context),
        title: Text(_editing ? '已选择 ${_selected.length} 张' : '照片库'),
        actions: [
          IconButton(
            onPressed: _editing
                ? null
                : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PhotoDuplicateCleanupPage(),
                      ),
                    ),
            icon: const Icon(Icons.content_copy_outlined),
            tooltip: '查找重复照片',
          ),
          if (_editing)
            IconButton(
              onPressed: _selected.isEmpty ? null : _confirmDeleteSelected,
              icon: const Icon(Icons.delete_outline),
              tooltip: '删除所选照片',
            ),
          TextButton(
            onPressed: () {
              setState(() {
                _editing = !_editing;
                _selected.clear();
              });
            },
            child: Text(_editing ? '完成' : '编辑'),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: PhotoLibraryCategory.values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, index) {
                final category = PhotoLibraryCategory.values[index];
                final count = statusResolver.count(all, category);
                return ChoiceChip(
                  avatar: Icon(_categoryIcon(category), size: 16),
                  label: Text('${_categoryLabel(category)} $count'),
                  selected: _category == category,
                  onSelected: (_) => setState(() => _category = category),
                );
              },
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? all.isEmpty
                    ? const EmptyView(
                        icon: Icons.photo_library_outlined,
                        title: '照片库还是空的',
                        subtitle: '导入照片后会自动出现在对应分类',
                      )
                    : Center(child: Text('${_categoryLabel(_category)}中没有照片'))
                : GridView.builder(
                    padding: const EdgeInsets.all(2),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 2,
                      crossAxisSpacing: 2,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (_, i) {
                      final photo = visible[i];
                      final selected = _selected.contains(photo.id);
                      return _PhotoTile(
                        photo: photo,
                        facts: statusResolver.factsFor(photo),
                        editing: _editing,
                        selected: selected,
                        onTap: _editing
                            ? () {
                                setState(() {
                                  if (selected) {
                                    _selected.remove(photo.id);
                                  } else {
                                    _selected.add(photo.id);
                                  }
                                });
                              }
                            : () async {
                                await context.push(
                                  '${RouteNames.photoDetail}/${photo.id}',
                                );
                                ref.invalidate(photoRepositoryProvider);
                                ref.invalidate(footprintRepositoryProvider);
                                if (mounted) setState(() {});
                              },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _categoryLabel(PhotoLibraryCategory category) => switch (category) {
        PhotoLibraryCategory.all => '全部',
        PhotoLibraryCategory.generated => '已生成足迹',
        PhotoLibraryCategory.ready => '待生成足迹',
        PhotoLibraryCategory.needsLocation => '待补地点',
        PhotoLibraryCategory.needsTime => '时间待补充',
      };

  IconData _categoryIcon(PhotoLibraryCategory category) => switch (category) {
        PhotoLibraryCategory.all => Icons.photo_library_outlined,
        PhotoLibraryCategory.generated => Icons.route_outlined,
        PhotoLibraryCategory.ready => Icons.add_location_alt_outlined,
        PhotoLibraryCategory.needsLocation => Icons.location_off_outlined,
        PhotoLibraryCategory.needsTime => Icons.schedule_outlined,
      };

  Future<void> _confirmDeleteSelected() async {
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除照片'),
        content: Text(
          '确定从 Travel Mate 照片库删除这 $count 张照片吗？不会删除系统相册或 Finder 里的原图。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ids = _selected.toList();
    await ref.read(photoRepositoryProvider).deleteMany(ids);
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _editing = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已从照片库删除 $count 张照片')));
  }

  Widget _buildBackButton(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.arrow_back),
      tooltip: '返回',
      onPressed: () {
        if (context.canPop()) {
          context.pop();
          return;
        }
        context.go(RouteNames.map);
      },
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.photo,
    required this.facts,
    required this.editing,
    required this.selected,
    required this.onTap,
  });
  final Photo photo;
  final PhotoStatusFacts facts;
  final bool editing;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned.fill(
            child: TravelImage(
              filePath: photo.path,
              url: photo.path.startsWith('http') ? photo.path : null,
              externalPhotoUnavailable: photo.isExternalUnavailable,
              fit: BoxFit.cover,
            ),
          ),
          if (editing)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: selected ? Colors.black26 : Colors.black12,
                  border: selected
                      ? Border.all(color: Colors.white, width: 3)
                      : null,
                ),
              ),
            ),
          if (editing)
            Positioned(
              top: 6,
              right: 6,
              child: Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: Colors.white,
                shadows: const [Shadow(color: Colors.black54, blurRadius: 4)],
              ),
            )
          else
            Positioned(
              right: 4,
              bottom: 4,
              child: _PhotoStatusBadge(facts: facts, photo: photo),
            ),
        ],
      ),
    );
  }
}

class _PhotoStatusBadge extends StatelessWidget {
  const _PhotoStatusBadge({required this.facts, required this.photo});

  final PhotoStatusFacts facts;
  final Photo photo;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = facts.generated
        ? (Icons.route, AppColors.success, '已生成足迹')
        : facts.needsLocation
            ? (Icons.location_off, AppColors.warning, '缺少地点')
            : facts.ready
                ? (Icons.add_location_alt, AppColors.primary, '待生成足迹')
                : (
                    Icons.schedule,
                    AppColors.textSecondary,
                    photo.captureTime.label
                  );
    return Tooltip(
      message: label,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
        ),
        child: Icon(icon, size: 14, color: Colors.white),
      ),
    );
  }
}
