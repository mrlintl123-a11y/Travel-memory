import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/imported_photo_storage_service.dart';
import '../../../../core/services/local_image_import_service.dart';
import '../../../../core/services/photo_import_metadata_resolver.dart';
import '../../../../core/services/photo_library_permission.dart';
import '../../../../core/services/photo_service.dart';
import '../../../../data/models/photo.dart';
import 'photo_metadata_review_page.dart';

/// 照片导入 - 选择相册照片并按 GPS 聚合
class PhotoImportPage extends ConsumerStatefulWidget {
  const PhotoImportPage({super.key});

  @override
  ConsumerState<PhotoImportPage> createState() => _PhotoImportPageState();
}

class _PhotoImportPageState extends ConsumerState<PhotoImportPage>
    with WidgetsBindingObserver {
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _selected;
  List<AssetEntity> _assets = [];
  final Set<String> _picked = {};
  final _localImportService = const LocalImageImportService();
  final _metadataResolver = const PhotoImportMetadataResolver();
  final _photoStorage = const ImportedPhotoStorageService();
  bool _loading = true;
  bool _localImporting = false;
  PhotoLibraryPermissionStatus? _photoLibraryPermission;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _request();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_photoLibraryPermission?.requiresSystemSettings ?? false) {
      _request(requestPermission: false);
    }
  }

  Future<void> _request({bool requestPermission = true}) async {
    if (mounted) {
      setState(() => _loading = true);
    }
    final permission = requestPermission
        ? await PhotoService.instance.requestPhotoLibraryPermission()
        : await PhotoService.instance.checkPhotoLibraryPermission();
    if (!permission.hasAccess) {
      if (!mounted) return;
      setState(() {
        _photoLibraryPermission = permission;
        _albums = [];
        _selected = null;
        _assets = [];
        _picked.clear();
        _loading = false;
      });
      return;
    }
    final albums = await PhotoService.instance.getAlbums();
    final first = albums.isNotEmpty ? albums.first : null;
    List<AssetEntity> assets = [];
    if (first != null) {
      assets = await PhotoService.instance.getAssets(first);
    }
    if (!mounted) return;
    setState(() {
      _albums = albums;
      _selected = first;
      _assets = assets;
      _photoLibraryPermission = permission;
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
    int skippedUnavailable = 0;
    final metadataWarnings = <String>[];
    final gpsPhotoIds = <String>[];
    for (final id in _picked) {
      final asset = await PhotoService.instance.findById(id);
      if (asset == null) continue;
      final file = await asset.file;
      if (file == null) {
        final fileName = await _assetFileName(asset, id);
        metadataWarnings.add(
          '$fileName 无法从系统相册导出，可能 iCloud 原图尚未下载。',
        );
        skippedUnavailable++;
        continue;
      }
      final fileName = await _assetFileName(asset, file.path);
      final metadata = await _resolveAssetMetadata(asset, file, fileName);
      if (metadata.warning != null) {
        metadataWarnings.add(metadata.warning!);
      }
      final storedPath = await _photoStorage.importFile(
        file,
        preferredFileName: fileName,
      );
      final photo = await repo.create(
        Photo(
          id: '',
          path: storedPath,
          lat: metadata.lat,
          lng: metadata.lng,
          takenAt: metadata.takenAt,
          width: metadata.width,
          height: metadata.height,
          source: PhotoSource.gallery,
        ),
      );
      imported++;
      if (metadata.hasGps) {
        withGps++;
        gpsPhotoIds.add(photo.id);
      }
    }
    if (!mounted) return;
    final skippedText =
        skippedUnavailable > 0 ? '，跳过 $skippedUnavailable 张' : '';
    final warningText = metadataWarnings.isEmpty
        ? ''
        : '；${metadataWarnings.length} 张未读取 GPS：${metadataWarnings.first}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已导入 $imported 张，含 GPS $withGps 张$skippedText$warningText',
        ),
      ),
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

  Future<PhotoImportMetadataResult> _resolveAssetMetadata(
    AssetEntity asset,
    File displayFile,
    String fileName,
  ) async {
    final systemMetadata = await PhotoService.instance.getAssetMetadata(asset);
    return _metadataResolver.resolve(
      fileName: fileName,
      embeddedGps: systemMetadata?.hasGps == true
          ? (lat: systemMetadata!.lat!, lng: systemMetadata.lng!)
          : PhotoService.instance.getGpsFromAsset(asset),
      asyncGpsLoader: () async {
        if (systemMetadata?.hasGps == true) {
          return (lat: systemMetadata!.lat!, lng: systemMetadata.lng!);
        }
        return PhotoService.instance.getGpsFromAssetAsync(asset);
      },
      originLocallyAvailableLoader: () => asset.isLocallyAvailable(
        isOrigin: true,
      ),
      originMetadataLoader: () async {
        final originFile = await asset.originFile;
        if (originFile == null) return null;
        return _localImportService.inspectPath(
          originFile.path,
          source: PhotoSource.gallery,
        );
      },
      originBytesLoader: () => asset.originBytes,
      fallbackTakenAt: systemMetadata?.takenAt ?? asset.createDateTime,
      fallbackWidth: systemMetadata?.width ?? asset.width,
      fallbackHeight: systemMetadata?.height ?? asset.height,
    );
  }

  Future<String> _assetFileName(AssetEntity asset, String fallbackPath) async {
    final title = asset.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    try {
      final asyncTitle = (await asset.titleAsync).trim();
      if (asyncTitle.isNotEmpty) return asyncTitle;
    } catch (_) {
      // Use the file name from the exported path below.
    }
    return _fileName(fallbackPath);
  }

  String _fileName(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }

  Future<void> _pickLocalFiles() async {
    await _pickLocalImages(_localImportService.pickImageFiles);
  }

  Future<void> _pickLocalFolder() async {
    await _pickLocalImages(_localImportService.pickImageFolder);
  }

  Future<void> _openPhotoLibrarySettings() async {
    try {
      await PhotoService.instance.openPhotoLibrarySettings();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开系统设置，请手动前往“隐私与安全性 > 照片”开启权限')),
      );
    }
  }

  Future<void> _pickLocalImages(
    Future<List<LocalImageImportCandidate>> Function() loader,
  ) async {
    if (_localImporting) return;
    setState(() => _localImporting = true);
    try {
      final candidates = await loader();
      if (!mounted) return;
      if (candidates.isEmpty) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhotoMetadataReviewPage(candidates: candidates),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法读取所选文件，请确认路径可访问')),
      );
    } finally {
      if (mounted) setState(() => _localImporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(
          leading: _buildBackButton(context),
          title: const Text('导入照片'),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_albums.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          leading: _buildBackButton(context),
          title: const Text('导入照片'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (_localImporting) const LinearProgressIndicator(minHeight: 2),
            _buildLocalImportPanel(context),
            const SizedBox(height: 16),
            _buildPhotoLibraryStatusCard(context),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: _buildBackButton(context),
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
          if (_localImporting) const LinearProgressIndicator(minHeight: 2),
          _buildLocalImportPanel(context),
          _buildSystemAlbumHeader(context),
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

  Widget _buildPhotoLibraryStatusCard(BuildContext context) {
    final permission = _photoLibraryPermission;
    final hasPermissionIssue = permission != null && !permission.hasAccess;
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: AppColors.textSecondary,
        );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            hasPermissionIssue
                ? Icons.lock_outline
                : Icons.photo_library_outlined,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasPermissionIssue
                      ? '${permission.message} 你仍然可以用上方“本地文件”或“文件夹”从 Finder 导入图片。'
                      : '系统相册里暂时没有可读取的照片。你可以用上方“本地文件”或“文件夹”导入图片。',
                  style: textStyle,
                ),
                if (hasPermissionIssue) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _request(
                          requestPermission: permission.canRequest,
                        ),
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          permission.canRequest ? '请求相册权限' : '重新检查权限',
                        ),
                      ),
                      if (permission.requiresSystemSettings)
                        TextButton.icon(
                          onPressed: _openPhotoLibrarySettings,
                          icon: const Icon(Icons.settings_outlined),
                          label: const Text('打开系统设置'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalImportPanel(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.memoryMapTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.folder_open_outlined,
                color: AppColors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '本地图片',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '从 Finder、下载、AirDrop、外接硬盘或 iCloud Drive 选择图片，先检查 EXIF 再生成足迹。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _localImporting ? null : _pickLocalFiles,
                icon: const Icon(Icons.image_outlined),
                label: const Text('选择图片文件'),
              ),
              OutlinedButton.icon(
                onPressed: _localImporting ? null : _pickLocalFolder,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('选择图片文件夹'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSystemAlbumHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(
        children: [
          const Icon(
            Icons.photo_library_outlined,
            size: 18,
            color: AppColors.primary,
          ),
          const SizedBox(width: 6),
          Text(
            '系统相册',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
          ),
          const SizedBox(width: 8),
          Text(
            '选择后点右上角导入',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textTertiary,
                ),
          ),
        ],
      ),
    );
  }
}
