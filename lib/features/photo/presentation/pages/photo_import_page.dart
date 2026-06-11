import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/photo_service.dart';
import '../../../../data/models/photo.dart';

/// 照片导入 - 选择相册照片并按 GPS 聚合
class PhotoImportPage extends ConsumerStatefulWidget {
  const PhotoImportPage({super.key});

  @override
  ConsumerState<PhotoImportPage> createState() => _PhotoImportPageState();
}

class _PhotoImportPageState extends ConsumerState<PhotoImportPage> {
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _selected;
  List<AssetEntity> _assets = [];
  final Set<String> _picked = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _request();
  }

  Future<void> _request() async {
    final state = await PhotoService.instance.requestPermission();
    if (!state.hasAccess) {
      setState(() => _loading = false);
      return;
    }
    final albums = await PhotoService.instance.getAlbums();
    final first = albums.isNotEmpty ? albums.first : null;
    List<AssetEntity> assets = [];
    if (first != null) {
      assets = await PhotoService.instance.getAssets(first);
    }
    setState(() {
      _albums = albums;
      _selected = first;
      _assets = assets;
      _loading = false;
    });
  }

  Future<void> _switchAlbum(AssetPathEntity album) async {
    setState(() => _loading = true);
    final assets = await PhotoService.instance.getAssets(album);
    setState(() {
      _selected = album;
      _assets = assets;
      _loading = false;
    });
  }

  Future<void> _import() async {
    if (_picked.isEmpty) return;
    final repo = ref.read(photoRepositoryProvider);
    int imported = 0;
    int withGps = 0;
    final gpsPhotoIds = <String>[];
    for (final id in _picked) {
      final asset = await PhotoService.instance.findById(id);
      if (asset == null) continue;
      final file = await asset.file;
      if (file == null) continue;
      final gps = PhotoService.instance.getGpsFromAsset(asset);
      final photo = await repo.create(
        Photo(
          id: '',
          path: file.path,
          lat: gps?.lat,
          lng: gps?.lng,
          takenAt: asset.createDateTime,
          width: asset.width,
          height: asset.height,
          source: PhotoSource.gallery,
        ),
      );
      imported++;
      if (gps != null) {
        withGps++;
        gpsPhotoIds.add(photo.id);
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已导入 $imported 张，含 GPS $withGps 张')),
    );
    if (gpsPhotoIds.isEmpty) {
      await Navigator.of(context).maybePop();
      return;
    }
    await GoRouter.of(context).pushReplacement(
      RouteNames.photoFootprintDraft,
      extra: gpsPhotoIds,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('导入照片')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_albums.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('导入照片')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              '未获得相册权限，请到系统设置中开启',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('导入照片'),
        actions: [
          TextButton(
            onPressed: _picked.isEmpty ? null : _import,
            child: Text('导入(${_picked.length})'),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.memoryMapTint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.divider, width: 0.5),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.add_location_alt_outlined,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '选择带定位的照片，导入后可确认并生成地图足迹。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 56,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _albums.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final album = _albums[i];
                final selected = album.id == _selected?.id;
                return ChoiceChip(
                  label: Text(album.name),
                  selected: selected,
                  onSelected: (_) => _switchAlbum(album),
                  selectedColor: AppColors.primaryLight,
                );
              },
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(2),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
              ),
              itemCount: _assets.length,
              itemBuilder: (_, i) {
                final asset = _assets[i];
                final picked = _picked.contains(asset.id);
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      if (picked) {
                        _picked.remove(asset.id);
                      } else {
                        _picked.add(asset.id);
                      }
                    });
                  },
                  child: Stack(
                    children: [
                      Positioned.fill(
                        // photo_manager 3.9+ 不再提供 AssetEntityImage widget
                        // 改用 FutureBuilder + Image.memory(Uint8List)
                        child: FutureBuilder<Uint8List?>(
                          future: asset.thumbnailDataWithSize(
                            const ThumbnailSize.square(200),
                          ),
                          builder: (_, snap) {
                            if (snap.hasData && snap.data != null) {
                              return Image.memory(
                                snap.data!,
                                fit: BoxFit.cover,
                              );
                            }
                            return Container(
                              color: AppColors.surfaceAlt,
                            );
                          },
                        ),
                      ),
                      if (picked)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.primary,
                            ),
                            child: const Icon(
                              Icons.check,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
