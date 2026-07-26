import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/local_image_import_service.dart';
import '../../../../core/services/private_photo_import_service.dart';
import '../../../../core/services/photo_import_metadata_resolver.dart';
import '../../../../core/services/photo_import_progress.dart';
import '../../../../core/services/photo_library_permission.dart';
import '../../../../core/services/photo_service.dart';
import '../../../../data/models/photo.dart';
import 'photo_metadata_review_page.dart';
import '../widgets/photo_import_collapsible_section.dart';
import '../widgets/photo_import_critical_failure_dialog.dart';
import '../widgets/photo_import_progress_card.dart';

enum _SmartPhotoFilter { all, withLocation, footprintReady, recentTravel }

enum _PhotoGridDensity { compact, standard, large }

enum _PhotoGridZoomAction { zoomIn, zoomOut, reset }

/// 照片导入 - 选择相册照片并按 GPS 聚合
class PhotoImportPage extends ConsumerStatefulWidget {
  const PhotoImportPage({super.key});

  @override
  ConsumerState<PhotoImportPage> createState() => _PhotoImportPageState();
}

class _PhotoImportPageState extends ConsumerState<PhotoImportPage>
    with WidgetsBindingObserver {
  static const int _assetPageSize = 120;
  static const double _minPhotoTileExtent = 84;
  static const double _standardPhotoTileExtent = 136;
  static const double _maxPhotoTileExtent = 244;
  static const double _zoomStep = 18;

  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _selected;
  AssetPathEntity? _activeAlbum;
  List<AssetEntity> _assets = [];
  final Set<String> _picked = {};
  final Map<String, _AssetFilterFacts> _assetFacts = {};
  final ScrollController _assetScrollController = ScrollController();
  double _photoTileExtent = _standardPhotoTileExtent;
  double _panZoomStartTileExtent = _standardPhotoTileExtent;
  final _localImportService = const LocalImageImportService();
  final _metadataResolver = const PhotoImportMetadataResolver();
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMoreAssets = false;
  bool _filterResolving = false;
  bool _localImporting = false;
  bool _systemImporting = false;
  PhotoImportProgress? _systemImportProgress;
  PhotoImportProgress? _localPreparationProgress;
  PrivatePhotoImportException? _criticalImportFailure;
  bool _excludeScreenshots = false;
  _SmartPhotoFilter _smartFilter = _SmartPhotoFilter.all;
  int? _selectedYear;
  int? _selectedMonth;
  int _nextAssetPage = 0;
  int? _selectedAssetCount;
  int _albumLoadGeneration = 0;
  PhotoLibraryPermissionStatus? _photoLibraryPermission;
  bool _localSectionExpanded = false;
  bool _systemSectionExpanded = true;
  bool _sectionExpansionInitialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assetScrollController.addListener(_onAssetScroll);
    _request();
  }

  @override
  void dispose() {
    _assetScrollController.dispose();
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
    final generation = ++_albumLoadGeneration;
    final permission = requestPermission
        ? await PhotoService.instance.requestPhotoLibraryPermission()
        : await PhotoService.instance.checkPhotoLibraryPermission();
    if (!permission.hasAccess) {
      if (!mounted) return;
      setState(() {
        _initializeSectionExpansion(hasSystemAlbums: false);
        _photoLibraryPermission = permission;
        _albums = [];
        _selected = null;
        _activeAlbum = null;
        _assets = [];
        _picked.clear();
        _assetFacts.clear();
        _nextAssetPage = 0;
        _selectedAssetCount = null;
        _hasMoreAssets = false;
        _loadingMore = false;
        _filterResolving = false;
        _loading = false;
      });
      return;
    }
    final albums = await PhotoService.instance.getAlbums();
    final selected = _defaultAlbum(albums);
    if (!mounted) return;
    setState(() {
      _initializeSectionExpansion(hasSystemAlbums: albums.isNotEmpty);
      _albums = albums;
      _selected = selected;
      _photoLibraryPermission = permission;
    });
    await _loadAlbumFirstPage(selected, generation: generation);
  }

  Future<void> _switchAlbum(AssetPathEntity album) async {
    final generation = ++_albumLoadGeneration;
    await _loadAlbumFirstPage(album, generation: generation);
  }

  Future<void> _loadAlbumFirstPage(
    AssetPathEntity? album, {
    required int generation,
  }) async {
    setState(() {
      _loading = true;
      _loadingMore = false;
      _hasMoreAssets = false;
      _selected = album;
      _activeAlbum = null;
      _assets = [];
      _nextAssetPage = 0;
      _selectedAssetCount = null;
    });
    if (_assetScrollController.hasClients) {
      _assetScrollController.jumpTo(0);
    }
    final dateRange = _selectedDateRange();
    final activeAlbum = album == null
        ? null
        : await PhotoService.instance.albumForDateRange(
            album,
            startInclusive: dateRange?.start,
            endExclusive: dateRange?.end,
          );
    final albumToLoad = activeAlbum ?? album;
    final assets = albumToLoad == null
        ? <AssetEntity>[]
        : await PhotoService.instance.getAssets(
            albumToLoad,
            page: 0,
            size: _assetPageSize,
          );
    final count = albumToLoad == null
        ? null
        : await PhotoService.instance.getAssetCount(albumToLoad);
    await _primeAssetFacts(assets, resolveGpsAsync: _requiresResolvedGpsFacts);
    if (!mounted || generation != _albumLoadGeneration) return;
    setState(() {
      _selected = album;
      _activeAlbum = albumToLoad;
      _assets = _sortAssets(assets);
      _nextAssetPage = albumToLoad == null ? 0 : 1;
      _selectedAssetCount = count;
      _hasMoreAssets = _canLoadMore(
        loadedCount: assets.length,
        lastPageCount: assets.length,
        totalCount: count,
      );
      _loading = false;
    });
    await _fillFilteredResults(generation: generation);
  }

  void _onAssetScroll() {
    if (!_assetScrollController.hasClients) return;
    if (_loading || _loadingMore || !_hasMoreAssets) return;
    final position = _assetScrollController.position;
    if (position.extentAfter < 900) {
      _loadMoreAssets();
    }
  }

  Future<void> _loadMoreAssets() async {
    final album = _activeAlbum;
    if (album == null || _loading || _loadingMore || !_hasMoreAssets) return;
    setState(() => _loadingMore = true);
    final page = _nextAssetPage;
    final assets = await PhotoService.instance.getAssets(
      album,
      page: page,
      size: _assetPageSize,
    );
    await _primeAssetFacts(assets, resolveGpsAsync: _requiresResolvedGpsFacts);
    if (!mounted || album.id != _activeAlbum?.id) return;
    final existingIds = _assets.map((asset) => asset.id).toSet();
    final newAssets =
        assets.where((asset) => !existingIds.contains(asset.id)).toList();
    final mergedAssets = _sortAssets([..._assets, ...newAssets]);
    setState(() {
      _assets = mergedAssets;
      _nextAssetPage = page + 1;
      _hasMoreAssets = _canLoadMore(
        loadedCount: mergedAssets.length,
        lastPageCount: assets.length,
        totalCount: _selectedAssetCount,
      );
      _loadingMore = false;
    });
  }

  Future<void> _fillFilteredResults({
    required int generation,
    int minVisible = 32,
    int maxPages = 4,
  }) async {
    if (!_hasAssetRuleFilter) return;
    var loadedPages = 0;
    while (mounted &&
        generation == _albumLoadGeneration &&
        _hasMoreAssets &&
        _visibleAssets().length < minVisible &&
        loadedPages < maxPages) {
      await _loadMoreAssets();
      loadedPages++;
    }
  }

  Future<void> _primeAssetFacts(
    List<AssetEntity> assets, {
    required bool resolveGpsAsync,
  }) async {
    if (assets.isEmpty) return;
    final unresolvedGpsAssets = <AssetEntity>[];
    for (final asset in assets) {
      final cached = _assetFacts[asset.id];
      final hasTakenAt = PhotoService.instance.hasValidTakenAt(asset);
      final isScreenshot = PhotoService.instance.isScreenshot(asset);
      final cachedGps = PhotoService.instance.getGpsFromAsset(asset) != null;
      if (cachedGps || !resolveGpsAsync) {
        _assetFacts[asset.id] = _AssetFilterFacts(
          hasGps: cachedGps,
          gpsResolved: cachedGps,
          hasTakenAt: hasTakenAt,
          isScreenshot: isScreenshot,
        );
        continue;
      }
      if (cached != null && cached.gpsResolved) {
        _assetFacts[asset.id] = cached.copyWith(
          hasTakenAt: hasTakenAt,
          isScreenshot: isScreenshot,
        );
        continue;
      }
      unresolvedGpsAssets.add(asset);
      _assetFacts[asset.id] = _AssetFilterFacts(
        hasGps: cached?.hasGps ?? false,
        gpsResolved: false,
        hasTakenAt: hasTakenAt,
        isScreenshot: isScreenshot,
      );
    }

    if (unresolvedGpsAssets.isEmpty) return;
    if (mounted) {
      setState(() => _filterResolving = true);
    }
    final resolved = await Future.wait(
      unresolvedGpsAssets.map((asset) async {
        final gps = await PhotoService.instance.getGpsFromAssetAsync(asset);
        return MapEntry(asset.id, gps != null);
      }),
    );
    for (final entry in resolved) {
      final current = _assetFacts[entry.key];
      if (current == null) continue;
      _assetFacts[entry.key] = current.copyWith(
        hasGps: entry.value,
        gpsResolved: true,
      );
    }
    if (mounted) {
      setState(() => _filterResolving = false);
    }
  }

  _DateRange? _selectedDateRange() {
    final year = _selectedYear;
    if (year == null) return null;
    final month = _selectedMonth;
    final start = DateTime(year, month ?? 1);
    final end = month == null ? DateTime(year + 1) : DateTime(year, month + 1);
    return _DateRange(start: start, end: end);
  }

  bool get _requiresResolvedGpsFacts =>
      _smartFilter == _SmartPhotoFilter.withLocation ||
      _smartFilter == _SmartPhotoFilter.footprintReady ||
      _smartFilter == _SmartPhotoFilter.recentTravel;

  bool get _hasAssetRuleFilter =>
      _requiresResolvedGpsFacts || _excludeScreenshots;

  int get _thumbnailRequestSize {
    return (_photoTileExtent * 2).round().clamp(180, 520);
  }

  AssetPathEntity? _defaultAlbum(List<AssetPathEntity> albums) {
    for (final album in albums) {
      if (album.isAll) return album;
    }
    return albums.isEmpty ? null : albums.first;
  }

  bool _canLoadMore({
    required int loadedCount,
    required int lastPageCount,
    required int? totalCount,
  }) {
    if (lastPageCount < _assetPageSize) return false;
    if (totalCount != null && loadedCount >= totalCount) return false;
    return true;
  }

  List<AssetEntity> _sortAssets(List<AssetEntity> assets) {
    return [...assets]..sort(_compareAssetsByTakenAtDesc);
  }

  int _compareAssetsByTakenAtDesc(AssetEntity a, AssetEntity b) {
    final dateCompare = (b.createDateSecond ?? 0).compareTo(
      a.createDateSecond ?? 0,
    );
    if (dateCompare != 0) return dateCompare;
    return a.id.compareTo(b.id);
  }

  Future<void> _import() async {
    final previousCriticalFailure = _criticalImportFailure;
    if (previousCriticalFailure != null) {
      await showPhotoImportCriticalFailureDialog(
        context,
        previousCriticalFailure,
      );
      return;
    }
    if (_systemImporting) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('正在导入中，请稍候')));
      return;
    }
    if (_picked.isEmpty) return;

    final selectedIds = _picked.toList();
    setState(() {
      _systemImporting = true;
      _systemImportProgress = PhotoImportProgress(
        current: 0,
        total: selectedIds.length,
        stage: PhotoImportStage.readingPhotos,
      );
    });
    final repo = ref.read(photoRepositoryProvider);
    final persistence = ref.read(privatePhotoImportServiceProvider);
    var imported = 0;
    var duplicates = 0;
    var missingGps = 0;
    var missingTakenAt = 0;
    final failures = <PhotoImportFailure>[];
    final importedPhotoIds = <String>[];
    PrivatePhotoImportException? criticalFailure;

    try {
      for (var index = 0; index < selectedIds.length; index++) {
        final id = selectedIds[index];
        _setSystemProgress(
          index + 1,
          selectedIds.length,
          PhotoImportStage.readingPhotos,
          id,
        );

        if (repo.findDuplicate(assetId: id) != null) {
          duplicates++;
          continue;
        }

        final asset = await PhotoService.instance.findById(id);
        if (asset == null) {
          failures.add(PhotoImportFailure(fileName: id, reason: '系统相册照片已不可用'));
          continue;
        }
        var fileName = await _assetFileName(asset, id);

        bool? locallyAvailable;
        try {
          locallyAvailable = await asset
              .isLocallyAvailable(isOrigin: true)
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          locallyAvailable = null;
        }
        _setSystemProgress(
          index + 1,
          selectedIds.length,
          locallyAvailable == false
              ? PhotoImportStage.downloadingICloud
              : PhotoImportStage.readingPhotos,
          fileName,
        );

        File? file;
        try {
          file = await asset.file.timeout(const Duration(seconds: 90));
        } catch (_) {
          failures.add(
            PhotoImportFailure(
              fileName: fileName,
              reason: locallyAvailable == false ? 'iCloud 原图下载超时' : '照片读取超时',
            ),
          );
          continue;
        }
        if (file == null) {
          failures.add(
            PhotoImportFailure(
              fileName: fileName,
              reason: 'iCloud 原图不可用或系统相册无法导出',
            ),
          );
          continue;
        }
        fileName = await _assetFileName(asset, file.path);

        _setSystemProgress(
          index + 1,
          selectedIds.length,
          PhotoImportStage.parsingExif,
          fileName,
        );
        PhotoImportMetadataResult metadata;
        try {
          metadata = await _resolveAssetMetadata(
            asset,
            file,
            fileName,
          ).timeout(const Duration(seconds: 90));
        } catch (_) {
          failures.add(
            PhotoImportFailure(fileName: fileName, reason: 'EXIF 解析失败或读取超时'),
          );
          continue;
        }

        _setSystemProgress(
          index + 1,
          selectedIds.length,
          PhotoImportStage.checkingDuplicate,
          fileName,
        );
        try {
          _setSystemProgress(
            index + 1,
            selectedIds.length,
            PhotoImportStage.copyingPrivateFile,
            fileName,
          );
          _setSystemProgress(
            index + 1,
            selectedIds.length,
            PhotoImportStage.savingPhoto,
            fileName,
          );
          final result = await persistence.importFile(
            source: file,
            preferredFileName: fileName,
            photoRepository: repo,
            duplicateQuery: PrivatePhotoDuplicateQuery(
              assetId: id,
              takenAt: metadata.takenAt,
              width: metadata.width,
              height: metadata.height,
            ),
            buildPhoto: (facts) => Photo(
              id: '',
              path: facts.storedPath,
              lat: metadata.lat,
              lng: metadata.lng,
              takenAt: metadata.takenAt,
              width: metadata.width,
              height: metadata.height,
              source: PhotoSource.gallery,
              locationSource:
                  metadata.hasGps ? PhotoLocationSource.systemAsset : null,
              assetId: id,
              originalFileName: fileName,
              fileSize: facts.fileSize,
              contentHash: facts.contentHash,
              importedAt: DateTime.now(),
            ),
          );
          if (result.isDuplicate) {
            duplicates++;
            continue;
          }
          final photo = result.photo!;
          imported++;
          importedPhotoIds.add(photo.id);
          if (!photo.hasGps) missingGps++;
          if (photo.takenAt == null) missingTakenAt++;
        } on PrivatePhotoImportException catch (error) {
          if (error.isCriticalConsistencyFailure) {
            criticalFailure = error;
            if (mounted) {
              setState(() => _criticalImportFailure = error);
            }
            break;
          }
          failures.add(
            PhotoImportFailure(
              fileName: fileName,
              reason: error.residualPath == null
                  ? '照片保存失败，已回滚新私有文件'
                  : '照片保存失败，且私有文件清理失败：${error.residualPath}',
            ),
          );
        } on FileSystemException {
          failures.add(
            PhotoImportFailure(
              fileName: fileName,
              reason: '文件不可读或无法复制到 App 私有目录',
            ),
          );
        } catch (_) {
          failures.add(
            PhotoImportFailure(fileName: fileName, reason: '照片保存失败'),
          );
        }
      }

      _setSystemProgress(
        selectedIds.length,
        selectedIds.length,
        PhotoImportStage.preparingFootprints,
        null,
      );
    } finally {
      if (mounted) {
        setState(() {
          _systemImporting = false;
          _systemImportProgress = null;
          _picked.removeAll(selectedIds);
        });
      }
    }

    if (!mounted) return;
    if (criticalFailure != null) {
      await showPhotoImportCriticalFailureDialog(context, criticalFailure);
      return;
    }
    await showPhotoImportSummaryDialog(
      context,
      PhotoImportSummary(
        imported: imported,
        duplicates: duplicates,
        missingGps: missingGps,
        missingTakenAt: missingTakenAt,
        failures: failures,
      ),
    );
    if (!mounted || importedPhotoIds.isEmpty) return;
    await GoRouter.of(
      context,
    ).pushReplacement(RouteNames.photoFootprintDraft, extra: importedPhotoIds);
  }

  void _setSystemProgress(
    int current,
    int total,
    PhotoImportStage stage,
    String? fileName,
  ) {
    if (!mounted) return;
    setState(() {
      _systemImportProgress = PhotoImportProgress(
        current: current,
        total: total,
        stage: stage,
        fileName: fileName,
      );
    });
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
      originLocallyAvailableLoader: () =>
          asset.isLocallyAvailable(isOrigin: true),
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
    await _pickLocalImages(
      (onProgress) =>
          _localImportService.pickImageFiles(onProgress: onProgress),
    );
  }

  Future<void> _pickLocalFolder() async {
    await _pickLocalImages(
      (onProgress) =>
          _localImportService.pickImageFolder(onProgress: onProgress),
    );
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
    Future<List<LocalImageImportCandidate>> Function(
      LocalImageInspectionProgress onProgress,
    ) loader,
  ) async {
    if (_localImporting || _systemImporting) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('正在导入中，请稍候')));
      return;
    }
    setState(() {
      _localImporting = true;
      _localPreparationProgress = const PhotoImportProgress(
        current: 0,
        total: 0,
        stage: PhotoImportStage.readingPhotos,
      );
    });
    try {
      final candidates = await loader((current, total, fileName) {
        if (!mounted) return;
        setState(() {
          _localPreparationProgress = PhotoImportProgress(
            current: current,
            total: total,
            stage: PhotoImportStage.parsingExif,
            fileName: fileName,
          );
        });
      });
      if (!mounted) return;
      if (candidates.isEmpty) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhotoMetadataReviewPage(candidates: candidates),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法读取所选文件，请确认路径可访问')));
    } finally {
      if (mounted) {
        setState(() {
          _localImporting = false;
          _localPreparationProgress = null;
        });
      }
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
            if (_localPreparationProgress != null)
              PhotoImportProgressCard(progress: _localPreparationProgress!),
            _buildLocalImportPanel(context),
            const SizedBox(height: 16),
            _buildUnavailableSystemPhotoSection(context),
          ],
        ),
      );
    }
    return _withGridZoomShortcuts(
      Scaffold(
        appBar: AppBar(
          leading: _buildBackButton(context),
          title: const Text('导入照片'),
          actions: [
            TextButton(
              onPressed: _picked.isEmpty ||
                      _systemImporting ||
                      _criticalImportFailure != null
                  ? null
                  : _import,
              child: _systemImporting
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 6),
                        Text('导入中...'),
                      ],
                    )
                  : Text('导入(${_picked.length})'),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_systemImportProgress != null)
              PhotoImportProgressCard(
                progress: _systemImportProgress!,
                iCloudHint: true,
              ),
            if (_localPreparationProgress != null)
              PhotoImportProgressCard(progress: _localPreparationProgress!),
            _buildLocalImportPanel(context),
            _buildSystemPhotoSection(context),
            _buildGridDensityBar(context),
            Expanded(child: _buildAssetBrowser(context)),
          ],
        ),
      ),
    );
  }

  Widget _withGridZoomShortcuts(Widget child) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.equal, meta: true):
            _PhotoGridZoomIntent(_PhotoGridZoomAction.zoomIn),
        SingleActivator(LogicalKeyboardKey.add, meta: true):
            _PhotoGridZoomIntent(_PhotoGridZoomAction.zoomIn),
        SingleActivator(LogicalKeyboardKey.minus, meta: true):
            _PhotoGridZoomIntent(_PhotoGridZoomAction.zoomOut),
        SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            _PhotoGridZoomIntent(_PhotoGridZoomAction.reset),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _PhotoGridZoomIntent: CallbackAction<_PhotoGridZoomIntent>(
            onInvoke: (intent) {
              _applyGridZoomIntent(intent.action);
              return null;
            },
          ),
        },
        child: Focus(autofocus: true, child: child),
      ),
    );
  }

  Widget _buildBackButton(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.arrow_back),
      tooltip: '返回',
      onPressed: _systemImporting || _localImporting
          ? null
          : () {
              if (context.canPop()) {
                context.pop();
                return;
              }
              context.go(RouteNames.map);
            },
    );
  }

  Color _selectedChipColor(BuildContext context) {
    return Theme.of(context).chipTheme.selectedColor ??
        Theme.of(context).colorScheme.primaryContainer;
  }

  Color _surfaceAltColor(BuildContext context) {
    return Theme.of(context).colorScheme.surfaceContainerHighest;
  }

  Color _outlineColor(BuildContext context) {
    return Theme.of(context).colorScheme.outline;
  }

  Color _secondaryTextColor(BuildContext context) {
    return Theme.of(context).colorScheme.onSurfaceVariant;
  }

  void _initializeSectionExpansion({required bool hasSystemAlbums}) {
    if (_sectionExpansionInitialized) return;
    _localSectionExpanded = !hasSystemAlbums;
    _systemSectionExpanded = hasSystemAlbums;
    _sectionExpansionInitialized = true;
  }

  void _toggleLocalSection() {
    setState(() => _localSectionExpanded = !_localSectionExpanded);
  }

  void _toggleSystemSection() {
    setState(() => _systemSectionExpanded = !_systemSectionExpanded);
  }

  Widget _buildDateFilterBar(BuildContext context) {
    final years = _yearOptions();
    return Column(
      children: [
        SizedBox(
          height: 42,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: years.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              if (i == 0) {
                return ChoiceChip(
                  label: const Text('全部年份'),
                  selected: _selectedYear == null,
                  onSelected: (_) => _setYearFilter(null),
                  selectedColor: _selectedChipColor(context),
                );
              }
              final year = years[i - 1];
              return ChoiceChip(
                label: Text('$year'),
                selected: _selectedYear == year,
                onSelected: (_) => _setYearFilter(year),
                selectedColor: _selectedChipColor(context),
              );
            },
          ),
        ),
        if (_selectedYear != null)
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: 13,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                if (i == 0) {
                  return ChoiceChip(
                    label: const Text('全部月份'),
                    selected: _selectedMonth == null,
                    onSelected: (_) => _setMonthFilter(null),
                    selectedColor: _selectedChipColor(context),
                  );
                }
                return ChoiceChip(
                  label: Text('$i月'),
                  selected: _selectedMonth == i,
                  onSelected: (_) => _setMonthFilter(i),
                  selectedColor: _selectedChipColor(context),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildSmartFilterBar(BuildContext context) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _buildSmartFilterChip(
            label: '全部照片',
            icon: Icons.grid_view_outlined,
            value: _SmartPhotoFilter.all,
          ),
          const SizedBox(width: 8),
          _buildSmartFilterChip(
            label: '有定位照片',
            icon: Icons.place_outlined,
            value: _SmartPhotoFilter.withLocation,
          ),
          const SizedBox(width: 8),
          _buildSmartFilterChip(
            label: '适合足迹',
            icon: Icons.route_outlined,
            value: _SmartPhotoFilter.footprintReady,
          ),
          const SizedBox(width: 8),
          _buildSmartFilterChip(
            label: '最近旅行照片',
            icon: Icons.flight_takeoff,
            value: _SmartPhotoFilter.recentTravel,
          ),
          const SizedBox(width: 8),
          FilterChip(
            avatar: const Icon(Icons.screenshot_monitor_outlined, size: 16),
            label: const Text('排除截图'),
            selected: _excludeScreenshots,
            selectedColor: _selectedChipColor(context),
            onSelected: _setExcludeScreenshots,
          ),
        ],
      ),
    );
  }

  Widget _buildGridDensityBar(BuildContext context) {
    final currentDensity = _densityForExtent(_photoTileExtent);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Row(
        children: [
          Icon(
            Icons.zoom_out_map_outlined,
            size: 16,
            color: _secondaryTextColor(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SegmentedButton<_PhotoGridDensity>(
              segments: const [
                ButtonSegment<_PhotoGridDensity>(
                  value: _PhotoGridDensity.compact,
                  label: Text('紧凑'),
                  icon: Icon(Icons.view_comfy_alt_outlined, size: 16),
                ),
                ButtonSegment<_PhotoGridDensity>(
                  value: _PhotoGridDensity.standard,
                  label: Text('标准'),
                  icon: Icon(Icons.grid_view_outlined, size: 16),
                ),
                ButtonSegment<_PhotoGridDensity>(
                  value: _PhotoGridDensity.large,
                  label: Text('大图'),
                  icon: Icon(Icons.photo_size_select_large_outlined, size: 16),
                ),
              ],
              selected: {currentDensity},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                _setGridDensity(selection.first);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmartFilterChip({
    required String label,
    required IconData icon,
    required _SmartPhotoFilter value,
  }) {
    return ChoiceChip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      selected: _smartFilter == value,
      selectedColor: _selectedChipColor(context),
      onSelected: (_) => _setSmartFilter(value),
    );
  }

  void _setGridDensity(_PhotoGridDensity density) {
    setState(() {
      _photoTileExtent = _extentForDensity(density);
      _panZoomStartTileExtent = _photoTileExtent;
    });
  }

  void _applyGridZoomIntent(_PhotoGridZoomAction action) {
    switch (action) {
      case _PhotoGridZoomAction.zoomIn:
        _setPhotoTileExtent(_photoTileExtent + _zoomStep);
      case _PhotoGridZoomAction.zoomOut:
        _setPhotoTileExtent(_photoTileExtent - _zoomStep);
      case _PhotoGridZoomAction.reset:
        _setPhotoTileExtent(_standardPhotoTileExtent);
    }
  }

  void _setPhotoTileExtent(double value) {
    setState(() {
      _photoTileExtent = value.clamp(_minPhotoTileExtent, _maxPhotoTileExtent);
      _panZoomStartTileExtent = _photoTileExtent;
    });
  }

  void _handlePanZoomStart(PointerPanZoomStartEvent event) {
    _panZoomStartTileExtent = _photoTileExtent;
  }

  void _handlePanZoomUpdate(PointerPanZoomUpdateEvent event) {
    final scale = event.scale;
    if (scale <= 0) return;
    final nextExtent = _panZoomStartTileExtent * scale;
    final clamped = nextExtent.clamp(_minPhotoTileExtent, _maxPhotoTileExtent);
    if ((clamped - _photoTileExtent).abs() < 0.5) return;
    setState(() => _photoTileExtent = clamped);
  }

  double _extentForDensity(_PhotoGridDensity density) {
    switch (density) {
      case _PhotoGridDensity.compact:
        return _minPhotoTileExtent;
      case _PhotoGridDensity.standard:
        return _standardPhotoTileExtent;
      case _PhotoGridDensity.large:
        return _maxPhotoTileExtent;
    }
  }

  _PhotoGridDensity _densityForExtent(double extent) {
    final compactDistance = (extent - _minPhotoTileExtent).abs();
    final standardDistance = (extent - _standardPhotoTileExtent).abs();
    final largeDistance = (extent - _maxPhotoTileExtent).abs();
    if (compactDistance <= standardDistance &&
        compactDistance <= largeDistance) {
      return _PhotoGridDensity.compact;
    }
    if (largeDistance <= compactDistance && largeDistance <= standardDistance) {
      return _PhotoGridDensity.large;
    }
    return _PhotoGridDensity.standard;
  }

  Future<void> _setYearFilter(int? year) async {
    if (_selectedYear == year && _selectedMonth == null) return;
    final generation = ++_albumLoadGeneration;
    setState(() {
      _selectedYear = year;
      _selectedMonth = null;
    });
    await _loadAlbumFirstPage(_selected, generation: generation);
  }

  Future<void> _setMonthFilter(int? month) async {
    if (_selectedMonth == month) return;
    final generation = ++_albumLoadGeneration;
    setState(() => _selectedMonth = month);
    await _loadAlbumFirstPage(_selected, generation: generation);
  }

  Future<void> _setSmartFilter(_SmartPhotoFilter filter) async {
    if (_smartFilter == filter) return;
    final generation = _albumLoadGeneration;
    setState(() => _smartFilter = filter);
    await _primeAssetFacts(_assets, resolveGpsAsync: _requiresResolvedGpsFacts);
    await _fillFilteredResults(generation: generation);
  }

  Future<void> _setExcludeScreenshots(bool value) async {
    if (_excludeScreenshots == value) return;
    final generation = _albumLoadGeneration;
    setState(() => _excludeScreenshots = value);
    await _fillFilteredResults(generation: generation);
  }

  Widget _buildAssetBrowser(BuildContext context) {
    final visibleAssets = _visibleAssets();
    if (_assets.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '这个相册里没有可读取的照片。',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: _secondaryTextColor(context),
                ),
          ),
        ),
      );
    }
    if (visibleAssets.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.filter_alt_outlined,
                color: _secondaryTextColor(context),
                size: 32,
              ),
              const SizedBox(height: 10),
              Text(
                _emptyFilterMessage(),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: _secondaryTextColor(context),
                    ),
              ),
              if (_hasMoreAssets) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _loadingMore ? null : _loadMoreAssets,
                  icon: const Icon(Icons.expand_more),
                  label: const Text('继续加载并筛选'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final sections = _assetSections(visibleAssets);
    return Listener(
      onPointerPanZoomStart: _handlePanZoomStart,
      onPointerPanZoomUpdate: _handlePanZoomUpdate,
      child: CustomScrollView(
        controller: _assetScrollController,
        slivers: [
          for (final section in sections) ...[
            SliverToBoxAdapter(child: _buildYearHeader(context, section)),
            SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: _photoTileExtent,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => _buildAssetTile(section.assets[i]),
                childCount: section.assets.length,
              ),
            ),
          ],
          SliverToBoxAdapter(child: _buildLoadMoreFooter(context)),
        ],
      ),
    );
  }

  Widget _buildYearHeader(BuildContext context, _PhotoAssetSection section) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Row(
        children: [
          Text(
            section.title,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          Text(
            '${section.assets.length} 张已加载',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _secondaryTextColor(context),
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssetTile(AssetEntity asset) {
    final picked = _picked.contains(asset.id);
    return GestureDetector(
      onTap: () => _toggleAsset(asset),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // photo_manager 3.9+ 不再提供 AssetEntityImage widget。
          FutureBuilder<Uint8List?>(
            future: asset.thumbnailDataWithSize(
              ThumbnailSize.square(_thumbnailRequestSize),
            ),
            builder: (_, snap) {
              if (snap.hasData && snap.data != null) {
                return Image.memory(snap.data!, fit: BoxFit.cover);
              }
              return Container(color: _surfaceAltColor(context));
            },
          ),
          Positioned(
            left: 4,
            right: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                child: Text(
                  _formatAssetDate(asset),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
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
                child: const Icon(Icons.check, size: 16, color: Colors.white),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLoadMoreFooter(BuildContext context) {
    final textStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: _secondaryTextColor(context));
    if (_filterResolving) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(child: Text('正在检查照片定位信息...', style: textStyle)),
      );
    }
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_hasMoreAssets) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton.icon(
            onPressed: _loadMoreAssets,
            icon: const Icon(Icons.expand_more),
            label: Text(_hasAssetRuleFilter ? '加载更多并筛选' : '加载更早照片'),
          ),
        ),
      );
    }
    if (_hasAssetRuleFilter) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(child: Text('已扫描当前筛选范围内可读取的全部照片', style: textStyle)),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(child: Text('已显示当前相册可读取的全部照片', style: textStyle)),
    );
  }

  void _toggleAsset(AssetEntity asset) {
    setState(() {
      if (_picked.contains(asset.id)) {
        _picked.remove(asset.id);
      } else {
        _picked.add(asset.id);
      }
    });
  }

  String _albumName(AssetPathEntity album) {
    if (album.isAll) return '全部照片';
    final subtype = album.albumTypeEx?.darwin?.subtype;
    switch (subtype) {
      case PMDarwinAssetCollectionSubtype.smartAlbumFavorites:
        return '收藏';
      case PMDarwinAssetCollectionSubtype.smartAlbumRecentlyAdded:
        return '最近';
      case PMDarwinAssetCollectionSubtype.smartAlbumScreenshots:
        return '截图';
      default:
        break;
    }
    final name = album.name.trim();
    if (name.isEmpty) return '未命名相册';
    return name;
  }

  IconData _albumIcon(AssetPathEntity album) {
    if (album.isAll) return Icons.photo_library_outlined;
    final subtype = album.albumTypeEx?.darwin?.subtype;
    switch (subtype) {
      case PMDarwinAssetCollectionSubtype.smartAlbumFavorites:
        return Icons.favorite_border;
      case PMDarwinAssetCollectionSubtype.smartAlbumRecentlyAdded:
        return Icons.schedule;
      case PMDarwinAssetCollectionSubtype.smartAlbumScreenshots:
        return Icons.screenshot_monitor_outlined;
      default:
        break;
    }
    final type = album.albumTypeEx?.darwin?.type;
    if (type == PMDarwinAssetCollectionType.smartAlbum) {
      return Icons.auto_awesome_outlined;
    }
    return Icons.photo_album_outlined;
  }

  String _albumSummary() {
    final album = _selected;
    if (album == null) return '请选择相册';
    final count = _selectedAssetCount;
    final loaded = _assets.length;
    final visible = _visibleAssets().length;
    final total = count == null ? '' : '/$count';
    final filter = _filterSummary();
    return '${_albumName(album)} · 显示 $visible · 已扫描 $loaded$total · $filter';
  }

  List<_PhotoAssetSection> _assetSections(List<AssetEntity> assets) {
    final sections = <_PhotoAssetSection>[];
    String? currentTitle;
    var currentAssets = <AssetEntity>[];
    for (final asset in assets) {
      final title = _assetYearLabel(asset);
      if (currentTitle != null && currentTitle != title) {
        sections.add(
          _PhotoAssetSection(title: currentTitle, assets: currentAssets),
        );
        currentAssets = <AssetEntity>[];
      }
      currentTitle = title;
      currentAssets.add(asset);
    }
    if (currentTitle != null) {
      sections.add(
        _PhotoAssetSection(title: currentTitle, assets: currentAssets),
      );
    }
    return sections;
  }

  List<AssetEntity> _visibleAssets() {
    return _assets.where(_passesAssetRules).toList();
  }

  bool _passesAssetRules(AssetEntity asset) {
    final facts = _factsForAsset(asset);
    if (_excludeScreenshots && facts.isScreenshot) return false;
    switch (_smartFilter) {
      case _SmartPhotoFilter.all:
        return true;
      case _SmartPhotoFilter.withLocation:
        return facts.hasGps;
      case _SmartPhotoFilter.footprintReady:
        return facts.hasGps && facts.hasTakenAt && !facts.isScreenshot;
      case _SmartPhotoFilter.recentTravel:
        final takenAt = _validAssetDate(asset);
        if (takenAt == null) return false;
        final cutoff = DateTime.now().subtract(const Duration(days: 730));
        return facts.hasGps &&
            facts.hasTakenAt &&
            !facts.isScreenshot &&
            takenAt.isAfter(cutoff);
    }
  }

  _AssetFilterFacts _factsForAsset(AssetEntity asset) {
    final cached = _assetFacts[asset.id];
    if (cached != null) return cached;
    return _AssetFilterFacts(
      hasGps: PhotoService.instance.getGpsFromAsset(asset) != null,
      gpsResolved: false,
      hasTakenAt: PhotoService.instance.hasValidTakenAt(asset),
      isScreenshot: PhotoService.instance.isScreenshot(asset),
    );
  }

  List<int> _yearOptions() {
    final currentYear = DateTime.now().year;
    final years = <int>{
      for (var offset = 0; offset <= 20; offset++) currentYear - offset,
      for (final asset in _assets)
        if (_validAssetDate(asset) case final DateTime takenAt) takenAt.year,
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    return years;
  }

  String _filterSummary() {
    final parts = <String>[];
    if (_selectedYear == null) {
      parts.add('全部年份');
    } else if (_selectedMonth == null) {
      parts.add('$_selectedYear年');
    } else {
      parts.add('$_selectedYear年$_selectedMonth月');
    }
    switch (_smartFilter) {
      case _SmartPhotoFilter.all:
        break;
      case _SmartPhotoFilter.withLocation:
        parts.add('有定位');
      case _SmartPhotoFilter.footprintReady:
        parts.add('适合足迹');
      case _SmartPhotoFilter.recentTravel:
        parts.add('最近旅行');
    }
    if (_excludeScreenshots) parts.add('排除截图');
    return parts.join(' · ');
  }

  String _emptyFilterMessage() {
    if (_hasMoreAssets) {
      return '当前已扫描照片里没有符合“${_filterSummary()}”的结果，可以继续加载更多历史照片。';
    }
    return '当前相册在“${_filterSummary()}”下没有可显示的照片。';
  }

  String _assetYearLabel(AssetEntity asset) {
    final takenAt = _validAssetDate(asset);
    if (takenAt == null) return '拍摄时间未知';
    return '${takenAt.year}';
  }

  String _formatAssetDate(AssetEntity asset) {
    final takenAt = _validAssetDate(asset);
    if (takenAt == null) return '时间未知';
    return '${takenAt.year}.${_twoDigits(takenAt.month)}.'
        '${_twoDigits(takenAt.day)}';
  }

  DateTime? _validAssetDate(AssetEntity asset) {
    final seconds = asset.createDateSecond;
    if (seconds == null || seconds <= 0) return null;
    return asset.createDateTime;
  }

  String _twoDigits(int value) => value.toString().padLeft(2, '0');

  Widget _buildPhotoLibraryStatusCard(BuildContext context) {
    final permission = _photoLibraryPermission;
    final hasPermissionIssue = permission != null && !permission.hasAccess;
    final textStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: _secondaryTextColor(context));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surfaceAltColor(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _outlineColor(context), width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            hasPermissionIssue
                ? Icons.lock_outline
                : Icons.photo_library_outlined,
            color: _secondaryTextColor(context),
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
                        onPressed: () =>
                            _request(requestPermission: permission.canRequest),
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

  Widget _buildUnavailableSystemPhotoSection(BuildContext context) {
    final permission = _photoLibraryPermission;
    final summary =
        permission != null && !permission.hasAccess ? '需要相册权限' : '暂无可读取照片';
    return PhotoImportCollapsibleSection(
      key: const ValueKey('photo-import-system-section'),
      title: '系统照片',
      summary: summary,
      icon: Icons.photo_library_outlined,
      expanded: _systemSectionExpanded,
      onToggle: _toggleSystemSection,
      margin: EdgeInsets.zero,
      child: _buildPhotoLibraryStatusCard(context),
    );
  }

  Widget _buildLocalImportPanel(BuildContext context) {
    return PhotoImportCollapsibleSection(
      key: const ValueKey('photo-import-local-section'),
      title: '本地照片',
      summary: _localImporting ? '正在读取所选照片' : '文件或文件夹',
      icon: Icons.folder_open_outlined,
      expanded: _localSectionExpanded,
      onToggle: _toggleLocalSection,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '从 Finder、下载、AirDrop、外接硬盘或 iCloud Drive 选择图片，先检查 EXIF 再生成足迹。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _secondaryTextColor(context),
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

  Widget _buildSystemPhotoSection(BuildContext context) {
    return PhotoImportCollapsibleSection(
      key: const ValueKey('photo-import-system-section'),
      title: '系统照片',
      summary: _albumSummary(),
      icon: Icons.photo_library_outlined,
      expanded: _systemSectionExpanded,
      onToggle: _toggleSystemSection,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSystemAlbumDetails(context),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _albums.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final album = _albums[i];
                final selected = album.id == _selected?.id;
                return ChoiceChip(
                  avatar: Icon(_albumIcon(album), size: 16),
                  label: Text(_albumName(album)),
                  selected: selected,
                  onSelected: selected ? null : (_) => _switchAlbum(album),
                  selectedColor: _selectedChipColor(context),
                );
              },
            ),
          ),
          _buildDateFilterBar(context),
          _buildSmartFilterBar(context),
        ],
      ),
    );
  }

  Widget _buildSystemAlbumDetails(BuildContext context) {
    final isLimited = _photoLibraryPermission?.state == PermissionState.limited;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isLimited) ...[
          Row(
            children: [
              const Icon(
                Icons.info_outline,
                size: 14,
                color: AppColors.warning,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '当前是系统相册受限访问，只会显示 macOS 已授权给 Travel Mate 的照片。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _secondaryTextColor(context),
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        Text(
          '选择照片后点右上角导入；向下滚动会继续加载更早照片。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: _secondaryTextColor(context),
              ),
        ),
      ],
    );
  }
}

class _PhotoAssetSection {
  const _PhotoAssetSection({required this.title, required this.assets});

  final String title;
  final List<AssetEntity> assets;
}

class _DateRange {
  const _DateRange({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

class _AssetFilterFacts {
  const _AssetFilterFacts({
    required this.hasGps,
    required this.gpsResolved,
    required this.hasTakenAt,
    required this.isScreenshot,
  });

  final bool hasGps;
  final bool gpsResolved;
  final bool hasTakenAt;
  final bool isScreenshot;

  _AssetFilterFacts copyWith({
    bool? hasGps,
    bool? gpsResolved,
    bool? hasTakenAt,
    bool? isScreenshot,
  }) {
    return _AssetFilterFacts(
      hasGps: hasGps ?? this.hasGps,
      gpsResolved: gpsResolved ?? this.gpsResolved,
      hasTakenAt: hasTakenAt ?? this.hasTakenAt,
      isScreenshot: isScreenshot ?? this.isScreenshot,
    );
  }
}

class _PhotoGridZoomIntent extends Intent {
  const _PhotoGridZoomIntent(this.action);

  final _PhotoGridZoomAction action;
}
