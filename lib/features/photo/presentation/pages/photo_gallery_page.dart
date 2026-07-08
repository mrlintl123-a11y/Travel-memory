import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';

/// 照片库 - 按时间倒序展示
class PhotoGalleryPage extends ConsumerStatefulWidget {
  const PhotoGalleryPage({super.key});

  @override
  ConsumerState<PhotoGalleryPage> createState() => _PhotoGalleryPageState();
}

class _PhotoGalleryPageState extends ConsumerState<PhotoGalleryPage> {
  final Set<String> _selected = {};
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(photoRepositoryProvider);
    final all = repo.getAll()
      ..sort(
        (a, b) => (b.takenAt ?? DateTime.now())
            .compareTo(a.takenAt ?? DateTime.now()),
      );

    if (all.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          leading: _buildBackButton(context),
          title: const Text('照片库'),
        ),
        body: const EmptyView(
          icon: Icons.photo_library_outlined,
          title: '照片库还是空的',
          subtitle: '从系统相册导入后会自动出现在这里',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: _buildBackButton(context),
        title: Text(_editing ? '已选择 ${_selected.length} 张' : '照片库'),
        actions: [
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
      body: GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
        ),
        itemCount: all.length,
        itemBuilder: (_, i) {
          final photo = all[i];
          final selected = _selected.contains(photo.id);
          return _PhotoTile(
            photo: photo,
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
                : null,
          );
        },
      ),
    );
  }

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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已从照片库删除 $count 张照片')),
    );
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
    required this.editing,
    required this.selected,
    required this.onTap,
  });
  final Photo photo;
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
          else if (photo.hasGps)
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
      ),
    );
  }
}
