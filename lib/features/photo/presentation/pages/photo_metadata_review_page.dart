import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/local_image_import_service.dart';
import '../../../../core/services/photo_import_progress.dart';
import '../../../../core/services/photo_map_point_selection.dart';
import '../../../../core/services/place_search_service.dart';
import '../../../../core/services/private_photo_import_service.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/location_metadata.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../widgets/photo_import_progress_card.dart';
import '../widgets/photo_import_critical_failure_dialog.dart';
import '../widgets/place_search_dialog.dart';
import '../widgets/photo_map_picker_dialog.dart';

class PhotoMetadataReviewPage extends ConsumerStatefulWidget {
  const PhotoMetadataReviewPage({
    super.key,
    required this.candidates,
    this.localImportService = const LocalImageImportService(),
  });

  final List<LocalImageImportCandidate> candidates;
  final LocalImageImportService localImportService;

  @override
  ConsumerState<PhotoMetadataReviewPage> createState() =>
      _PhotoMetadataReviewPageState();
}

class _PhotoMetadataReviewPageState
    extends ConsumerState<PhotoMetadataReviewPage> {
  final Set<String> _footprintPaths = {};
  final Set<String> _expandedPaths = {};
  final Set<String> _locationBatchPaths = {};
  final Map<String, _ManualMetadataControllers> _manualByPath = {};
  bool _confirming = false;
  PhotoImportProgress? _progress;
  PrivatePhotoImportException? _criticalImportFailure;

  @override
  void initState() {
    super.initState();
    _footprintPaths.addAll(
      widget.candidates
          .where((candidate) => _canCreateFootprint(candidate))
          .map((candidate) => candidate.path),
    );
    _locationBatchPaths.addAll(
      widget.candidates
          .where((candidate) => _canImport(candidate) && !candidate.hasGps)
          .map((candidate) => candidate.path),
    );
  }

  @override
  void dispose() {
    for (final manual in _manualByPath.values) {
      manual.dispose();
    }
    super.dispose();
  }

  Future<void> _confirm() async {
    final importable = widget.candidates.where(_canImport).toList();
    final previousCriticalFailure = _criticalImportFailure;
    if (previousCriticalFailure != null) {
      await showPhotoImportCriticalFailureDialog(
        context,
        previousCriticalFailure,
      );
      return;
    }
    if (importable.isEmpty || _confirming) return;

    setState(() {
      _confirming = true;
      _progress = PhotoImportProgress(
        current: 0,
        total: importable.length,
        stage: PhotoImportStage.readingPhotos,
      );
    });
    final repo = ref.read(photoRepositoryProvider);
    final persistence = ref.read(privatePhotoImportServiceProvider);
    final footprintPhotoIds = <String>[];
    var imported = 0;
    var duplicates = 0;
    var missingGps = 0;
    var missingTakenAt = 0;
    final failures = <PhotoImportFailure>[
      for (final candidate in widget.candidates.where(
        (item) => !_canImport(item),
      ))
        PhotoImportFailure(
          fileName: candidate.fileName,
          reason: candidate.reason,
        ),
    ];
    PrivatePhotoImportException? criticalFailure;

    try {
      for (var index = 0; index < importable.length; index++) {
        final candidate = importable[index];
        _setProgress(
          index + 1,
          importable.length,
          PhotoImportStage.readingPhotos,
          candidate.fileName,
        );
        final isReadable =
            await widget.localImportService.isReadableFile(candidate.path);
        if (!isReadable) {
          failures.add(
            PhotoImportFailure(
              fileName: candidate.fileName,
              reason: '文件不可读，可能已移动或 iCloud Drive 尚未下载',
            ),
          );
          continue;
        }

        try {
          final file = File(candidate.path);
          _setProgress(
            index + 1,
            importable.length,
            PhotoImportStage.checkingDuplicate,
            candidate.fileName,
          );
          _setProgress(
            index + 1,
            importable.length,
            PhotoImportStage.copyingPrivateFile,
            candidate.fileName,
          );
          _setProgress(
            index + 1,
            importable.length,
            PhotoImportStage.savingPhoto,
            candidate.fileName,
          );
          final manual = _manualByPath[candidate.path];
          final result = await persistence.importFile(
            source: file,
            preferredFileName: candidate.fileName,
            photoRepository: repo,
            duplicateQuery: PrivatePhotoDuplicateQuery(
              sourcePath: candidate.path,
              takenAt: _effectiveTakenAt(candidate),
              width: candidate.width,
              height: candidate.height,
            ),
            buildPhoto: (facts) => Photo(
              id: '',
              path: facts.storedPath,
              lat: _effectiveLat(candidate),
              lng: _effectiveLng(candidate),
              takenAt: _effectiveTakenAt(candidate),
              width: candidate.width,
              height: candidate.height,
              source: candidate.source,
              note: manual?.placeName,
              locationSource: manual?.locationSource ??
                  (candidate.hasGps ? PhotoLocationSource.exif : null),
              locationName: manual?.placeName,
              locationCity: manual?.locationCity,
              locationRegion: manual?.locationRegion,
              locationCountry: manual?.locationCountry,
              locationAddress: manual?.locationAddress,
              locationCountryCode: manual?.locationCountryCode,
              locationAdministrativeArea: manual?.locationAdministrativeArea,
              locationSubAdministrativeArea:
                  manual?.locationSubAdministrativeArea,
              locationDistrict: manual?.locationDistrict,
              geocodingStatus:
                  manual?.geocodingStatus ?? GeocodingStatus.notRequested,
              geocodedAt: manual?.geocodedAt,
              geocodingProvider: manual?.geocodingProvider,
              coordinateSystem:
                  manual?.coordinateSystem ?? CoordinateReferenceSystem.wgs84,
              sourcePath: facts.sourcePath,
              originalFileName: candidate.fileName,
              fileSize: facts.fileSize,
              sourceModifiedAt: facts.sourceModifiedAt,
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
          if (!photo.hasGps) missingGps++;
          if (photo.captureTime.needsMoreDetail) missingTakenAt++;

          if (_footprintPaths.contains(candidate.path) &&
              _canCreateFootprint(candidate)) {
            footprintPhotoIds.add(photo.id);
          }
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
              fileName: candidate.fileName,
              reason: error.residualPath == null
                  ? '照片保存失败，已回滚新私有文件'
                  : '照片保存失败，且私有文件清理失败：${error.residualPath}',
            ),
          );
        } on FileSystemException {
          failures.add(
            PhotoImportFailure(
              fileName: candidate.fileName,
              reason: '文件不可读或复制失败',
            ),
          );
        } catch (_) {
          failures.add(
            PhotoImportFailure(fileName: candidate.fileName, reason: '照片保存失败'),
          );
        }
      }
      _setProgress(
        importable.length,
        importable.length,
        PhotoImportStage.preparingFootprints,
        null,
      );
    } finally {
      if (mounted) {
        setState(() {
          _confirming = false;
          _progress = null;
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
    if (!mounted || imported == 0) return;
    if (footprintPhotoIds.isEmpty) {
      context.go(RouteNames.photoGallery);
      return;
    }
    await GoRouter.of(
      context,
    ).pushReplacement(RouteNames.photoFootprintDraft, extra: footprintPhotoIds);
  }

  void _setProgress(
    int current,
    int total,
    PhotoImportStage stage,
    String? fileName,
  ) {
    if (!mounted) return;
    setState(() {
      _progress = PhotoImportProgress(
        current: current,
        total: total,
        stage: stage,
        fileName: fileName,
      );
    });
  }

  Future<void> _applyBatchLocation() async {
    if (_locationBatchPaths.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先选择要批量补地点的照片')));
      return;
    }
    final place = await showPlaceSearchDialog(context);
    if (place == null || !mounted) return;
    for (final candidate in widget.candidates.where(
      (item) => _locationBatchPaths.contains(item.path),
    )) {
      _manualFor(candidate).applyPlace(place);
    }
    setState(() {
      _expandedPaths.addAll(_locationBatchPaths);
    });
  }

  Future<void> _applySingleLocation(LocalImageImportCandidate candidate) async {
    final manual = _manualFor(candidate);
    final place = await showPlaceSearchDialog(
      context,
      proximityHint: PlaceSearchProximity.validOrNull(manual.lat, manual.lng),
    );
    if (place == null || !mounted) return;
    manual.applyPlace(place);
    setState(() {
      _expandedPaths.add(candidate.path);
    });
  }

  Future<void> _applySingleMapPoint(
    LocalImageImportCandidate candidate,
  ) async {
    final manual = _manualFor(candidate);
    final selection = await showPhotoMapPickerDialog(
      context,
      initialLat: manual.hasBothCoordinates ? manual.lat : null,
      initialLng: manual.hasBothCoordinates ? manual.lng : null,
    );
    if (selection == null || !mounted) return;
    manual.applyMapPoint(selection);
    setState(() => _expandedPaths.add(candidate.path));
  }

  @override
  Widget build(BuildContext context) {
    final candidates = widget.candidates;
    final importableCount = candidates.where(_canImport).length;
    final readyCount = candidates.where(_canCreateFootprint).length;

    if (candidates.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('检查照片元数据')),
        body: const EmptyView(
          icon: Icons.image_not_supported_outlined,
          title: '没有可检查的图片',
          subtitle: '请选择本地图片文件或包含图片的文件夹',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !_confirming,
        title: const Text('检查照片元数据'),
        actions: [
          TextButton(
            onPressed: importableCount == 0 ||
                    _confirming ||
                    _criticalImportFailure != null
                ? null
                : _confirm,
            child: _confirming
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
                : Text('导入($importableCount)'),
          ),
        ],
      ),
      body: Column(
        children: [
          _SummaryBanner(
            total: candidates.length,
            importable: importableCount,
            ready: readyCount,
            selected: _footprintPaths.length,
            batchSelected: _locationBatchPaths.length,
            onApplyBatchLocation: _confirming ? null : _applyBatchLocation,
          ),
          if (_progress != null) PhotoImportProgressCard(progress: _progress!),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: candidates.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (_, index) {
                final candidate = candidates[index];
                final canCreateFootprint = _canCreateFootprint(candidate);
                return _MetadataCard(
                  candidate: candidate,
                  importable: _canImport(candidate),
                  canCreateFootprint: canCreateFootprint,
                  selectedForFootprint: _footprintPaths.contains(
                    candidate.path,
                  ),
                  expanded: _expandedPaths.contains(candidate.path),
                  manual: _manualByPath[candidate.path],
                  effectiveTakenAt: _effectiveTakenAt(candidate),
                  effectiveLat: _effectiveLat(candidate),
                  effectiveLng: _effectiveLng(candidate),
                  selectedForBatch: _locationBatchPaths.contains(
                    candidate.path,
                  ),
                  onToggleExpanded: _canImport(candidate)
                      ? () {
                          setState(() {
                            if (_expandedPaths.contains(candidate.path)) {
                              _expandedPaths.remove(candidate.path);
                            } else {
                              _expandedPaths.add(candidate.path);
                              _manualFor(candidate);
                            }
                          });
                        }
                      : null,
                  onSelectedForFootprint: canCreateFootprint
                      ? (selected) {
                          setState(() {
                            if (selected) {
                              _footprintPaths.add(candidate.path);
                            } else {
                              _footprintPaths.remove(candidate.path);
                            }
                          });
                        }
                      : null,
                  onBatchSelection: candidate.hasGps || !_canImport(candidate)
                      ? null
                      : (selected) {
                          setState(() {
                            if (selected) {
                              _locationBatchPaths.add(candidate.path);
                            } else {
                              _locationBatchPaths.remove(candidate.path);
                            }
                          });
                        },
                  onSearchPlace: _canImport(candidate)
                      ? () => _applySingleLocation(candidate)
                      : null,
                  onPickMapPoint: _canImport(candidate)
                      ? () => _applySingleMapPoint(candidate)
                      : null,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  bool _canImport(LocalImageImportCandidate candidate) {
    return candidate.status != PhotoMetadataStatus.unreadablePath &&
        candidate.status != PhotoMetadataStatus.unsupportedFormat;
  }

  bool _canCreateFootprint(LocalImageImportCandidate candidate) {
    return _canImport(candidate) &&
        _effectiveLat(candidate) != null &&
        _effectiveLng(candidate) != null;
  }

  DateTime? _effectiveTakenAt(LocalImageImportCandidate candidate) {
    return _manualByPath[candidate.path]?.takenAt ?? candidate.takenAt;
  }

  double? _effectiveLat(LocalImageImportCandidate candidate) {
    final manual = _manualByPath[candidate.path];
    if (manual != null && manual.hasBothCoordinates) {
      return manual.lat;
    }
    return candidate.lat;
  }

  double? _effectiveLng(LocalImageImportCandidate candidate) {
    final manual = _manualByPath[candidate.path];
    if (manual != null && manual.hasBothCoordinates) {
      return manual.lng;
    }
    return candidate.lng;
  }

  _ManualMetadataControllers _manualFor(LocalImageImportCandidate candidate) {
    return _manualByPath.putIfAbsent(
      candidate.path,
      () => _ManualMetadataControllers.fromCandidate(
        candidate,
        onChanged: () {
          if (!mounted) return;
          setState(() {
            if (!_canCreateFootprint(candidate)) {
              _footprintPaths.remove(candidate.path);
            }
          });
        },
      ),
    );
  }
}

class _SummaryBanner extends StatelessWidget {
  const _SummaryBanner({
    required this.total,
    required this.importable,
    required this.ready,
    required this.selected,
    required this.batchSelected,
    required this.onApplyBatchLocation,
  });

  final int total;
  final int importable;
  final int ready;
  final int selected;
  final int batchSelected;
  final VoidCallback? onApplyBatchLocation;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outline, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.fact_check_outlined, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '共 $total 张，$importable 张可导入，$ready 张可生成足迹。'
                  '缺少定位时可搜索地点或手动输入经纬度；拍摄时间可以未知或稍后补充。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(width: 8),
              _CountPill(label: '足迹 $selected'),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: batchSelected == 0 ? null : onApplyBatchLocation,
            icon: const Icon(Icons.add_location_alt_outlined),
            label: Text('为选中的 $batchSelected 张照片批量补地点'),
          ),
        ],
      ),
    );
  }
}

class _MetadataCard extends StatelessWidget {
  const _MetadataCard({
    required this.candidate,
    required this.importable,
    required this.canCreateFootprint,
    required this.selectedForFootprint,
    required this.expanded,
    required this.manual,
    required this.effectiveTakenAt,
    required this.effectiveLat,
    required this.effectiveLng,
    required this.selectedForBatch,
    required this.onToggleExpanded,
    required this.onSelectedForFootprint,
    required this.onBatchSelection,
    required this.onSearchPlace,
    required this.onPickMapPoint,
  });

  final LocalImageImportCandidate candidate;
  final bool importable;
  final bool canCreateFootprint;
  final bool selectedForFootprint;
  final bool expanded;
  final _ManualMetadataControllers? manual;
  final DateTime? effectiveTakenAt;
  final double? effectiveLat;
  final double? effectiveLng;
  final bool selectedForBatch;
  final VoidCallback? onToggleExpanded;
  final ValueChanged<bool>? onSelectedForFootprint;
  final ValueChanged<bool>? onBatchSelection;
  final VoidCallback? onSearchPlace;
  final VoidCallback? onPickMapPoint;

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor(candidate.status);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                TravelImage(
                  filePath: candidate.path,
                  width: 92,
                  height: 92,
                  borderRadius: BorderRadius.circular(8),
                ),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: _StatusDot(color: statusColor),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          candidate.fileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Tooltip(
                        message: canCreateFootprint ? '生成足迹' : '导入照片，不生成足迹',
                        child: Checkbox(
                          value: canCreateFootprint && selectedForFootprint,
                          onChanged: onSelectedForFootprint == null
                              ? null
                              : (value) =>
                                  onSelectedForFootprint!(value ?? false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _MetaChip(
                        icon: Icons.flag_outlined,
                        label: _statusLabel(candidate.status),
                        color: statusColor,
                      ),
                      _MetaChip(
                        icon: Icons.file_download_done_outlined,
                        label: importable ? '可导入照片' : '不可导入',
                        color: importable
                            ? AppColors.success
                            : AppColors.textTertiary,
                      ),
                      _MetaChip(
                        icon: Icons.location_on_outlined,
                        label: effectiveLat != null && effectiveLng != null
                            ? 'GPS 已填写'
                            : '缺少 GPS',
                        color: effectiveLat != null && effectiveLng != null
                            ? AppColors.success
                            : AppColors.warning,
                      ),
                      _MetaChip(
                        icon: Icons.route_outlined,
                        label: canCreateFootprint ? '可生成足迹' : '仅导入照片',
                        color: canCreateFootprint
                            ? AppColors.success
                            : AppColors.textTertiary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (effectiveLat == null || effectiveLng == null) ...[
                    Text(
                      '缺少定位，可手动补充地点',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: selectedForBatch,
                          onChanged: onBatchSelection == null
                              ? null
                              : (value) => onBatchSelection!(value ?? false),
                        ),
                        const Flexible(child: Text('加入批量补地点')),
                      ],
                    ),
                  ],
                  _InfoLine(
                    icon: Icons.schedule_outlined,
                    text: effectiveTakenAt == null
                        ? '拍摄时间：未读取到'
                        : '拍摄时间：${_formatDateTime(effectiveTakenAt!)}',
                  ),
                  const SizedBox(height: 4),
                  _InfoLine(
                    icon: Icons.info_outline,
                    text: importable
                        ? canCreateFootprint
                            ? '这张照片会导入照片库，勾选后可继续生成足迹。'
                            : '这张照片会先导入照片库；补充有效经纬度后可生成足迹。'
                        : '原因：${candidate.reason}',
                  ),
                  if (importable) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: onToggleExpanded,
                        icon: Icon(
                          expanded
                              ? Icons.expand_less
                              : Icons.edit_location_alt_outlined,
                        ),
                        label: Text(expanded ? '收起补充信息' : '补充时间和地点'),
                      ),
                    ),
                    if (expanded && manual != null) ...[
                      const SizedBox(height: 4),
                      _ManualMetadataEditor(
                        manual: manual!,
                        onSearchPlace: onSearchPlace,
                        onPickMapPoint: onPickMapPoint,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatDateTime(DateTime date) {
    return '${AppDateUtils.formatDate(date)} '
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  static String _statusLabel(PhotoMetadataStatus status) {
    return switch (status) {
      PhotoMetadataStatus.ready => '可生成足迹',
      PhotoMetadataStatus.missingGps => '缺少定位',
      PhotoMetadataStatus.missingTakenAt => '缺少拍摄时间',
      PhotoMetadataStatus.insufficientMetadata => '元数据不足',
      PhotoMetadataStatus.unreadablePath => '路径不可读',
      PhotoMetadataStatus.unsupportedFormat => '格式暂不支持',
    };
  }

  static Color _statusColor(PhotoMetadataStatus status) {
    return switch (status) {
      PhotoMetadataStatus.ready => AppColors.success,
      PhotoMetadataStatus.missingGps => AppColors.warning,
      PhotoMetadataStatus.missingTakenAt => AppColors.warning,
      PhotoMetadataStatus.insufficientMetadata => AppColors.info,
      PhotoMetadataStatus.unreadablePath => AppColors.error,
      PhotoMetadataStatus.unsupportedFormat => AppColors.error,
    };
  }
}

class _ManualMetadataEditor extends StatelessWidget {
  const _ManualMetadataEditor({
    required this.manual,
    required this.onSearchPlace,
    required this.onPickMapPoint,
  });

  final _ManualMetadataControllers manual;
  final VoidCallback? onSearchPlace;
  final VoidCallback? onPickMapPoint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outline, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onSearchPlace,
              icon: const Icon(Icons.travel_explore),
              label: const Text('搜索地点并选择候选坐标'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('metadata-review-map-picker'),
              onPressed: onPickMapPoint,
              icon: const Icon(Icons.map_outlined),
              label: const Text('地图选点'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: manual.takenAtCtrl,
            decoration: const InputDecoration(
              labelText: '拍摄时间',
              hintText: '例如 2026-07-05 14:30',
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: manual.latCtrl,
                  decoration: const InputDecoration(
                    labelText: '纬度（WGS84）',
                    hintText: '例如 31.2304',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: manual.lngCtrl,
                  decoration: const InputDecoration(
                    labelText: '经度（WGS84）',
                    hintText: '例如 121.4737',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: manual.placeNameCtrl,
            decoration: const InputDecoration(
              labelText: '地点名称（可选）',
              hintText: '例如 上海外滩',
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '不会自动选择搜索结果。地图选点仅在确认后应用；不填写也会导入照片，所有坐标按 WGS84 保存。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: colors.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.primaryDark,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _ManualMetadataControllers {
  _ManualMetadataControllers({
    required this.takenAtCtrl,
    required this.latCtrl,
    required this.lngCtrl,
    required this.placeNameCtrl,
    required VoidCallback onChanged,
    this.locationSource,
  }) : _onChanged = onChanged {
    takenAtCtrl.addListener(_onChanged);
    latCtrl.addListener(_onCoordinateChanged);
    lngCtrl.addListener(_onCoordinateChanged);
    placeNameCtrl.addListener(_onChanged);
  }

  factory _ManualMetadataControllers.fromCandidate(
    LocalImageImportCandidate candidate, {
    required VoidCallback onChanged,
  }) {
    return _ManualMetadataControllers(
      takenAtCtrl: TextEditingController(
        text: candidate.takenAt == null
            ? ''
            : _formatEditableDateTime(candidate.takenAt!),
      ),
      latCtrl: TextEditingController(
        text: candidate.lat == null ? '' : candidate.lat!.toStringAsFixed(6),
      ),
      lngCtrl: TextEditingController(
        text: candidate.lng == null ? '' : candidate.lng!.toStringAsFixed(6),
      ),
      placeNameCtrl: TextEditingController(),
      onChanged: onChanged,
      locationSource: candidate.hasGps ? PhotoLocationSource.exif : null,
    );
  }

  final TextEditingController takenAtCtrl;
  final TextEditingController latCtrl;
  final TextEditingController lngCtrl;
  final TextEditingController placeNameCtrl;
  final VoidCallback _onChanged;
  PhotoLocationSource? locationSource;
  String? locationCity;
  String? locationRegion;
  String? locationCountry;
  String? locationAddress;
  String? locationCountryCode;
  String? locationAdministrativeArea;
  String? locationSubAdministrativeArea;
  String? locationDistrict;
  GeocodingStatus geocodingStatus = GeocodingStatus.notRequested;
  DateTime? geocodedAt;
  String? geocodingProvider;
  CoordinateReferenceSystem coordinateSystem = CoordinateReferenceSystem.wgs84;
  bool _applyingPlace = false;

  DateTime? get takenAt => _parseEditableDateTime(takenAtCtrl.text);
  double? get lat => _parseCoordinate(latCtrl.text, min: -90, max: 90);
  double? get lng => _parseCoordinate(lngCtrl.text, min: -180, max: 180);
  bool get hasBothCoordinates {
    final latitude = lat;
    final longitude = lng;
    if (latitude == null || longitude == null) return false;
    return !(latitude == 0 && longitude == 0);
  }

  String? get placeName {
    final value = placeNameCtrl.text.trim();
    return value.isEmpty ? null : value;
  }

  void applyPlace(PlaceSearchResult place) {
    final normalized = place.normalizedForDatabase();
    _applyingPlace = true;
    latCtrl.text = normalized.lat.toStringAsFixed(6);
    lngCtrl.text = normalized.lng.toStringAsFixed(6);
    placeNameCtrl.text = normalized.name;
    locationSource = PhotoLocationSource.geocoded;
    locationCity = normalized.city;
    locationRegion = normalized.administrativeArea ?? normalized.region;
    locationCountry = normalized.country;
    locationAddress = normalized.address;
    locationCountryCode = normalized.countryCode;
    locationAdministrativeArea = normalized.administrativeArea;
    locationSubAdministrativeArea = normalized.subAdministrativeArea;
    locationDistrict = normalized.district;
    geocodingStatus = GeocodingStatus.success;
    geocodedAt = DateTime.now();
    geocodingProvider = normalized.provider;
    coordinateSystem = CoordinateReferenceSystem.wgs84;
    _applyingPlace = false;
    _onChanged();
  }

  void applyMapPoint(PhotoMapPointSelection selection) {
    if (!selection.isValid) return;
    final result = selection.location;
    _applyingPlace = true;
    latCtrl.text = selection.lat.toStringAsFixed(6);
    lngCtrl.text = selection.lng.toStringAsFixed(6);
    placeNameCtrl.text = result?.placeName ?? '';
    locationSource = PhotoLocationSource.mapPoint;
    locationCity = result?.city;
    locationRegion = result?.effectiveAdministrativeArea;
    locationCountry = result?.country;
    locationAddress = result?.address;
    locationCountryCode = result?.countryCode;
    locationAdministrativeArea = result?.administrativeArea;
    locationSubAdministrativeArea = result?.subAdministrativeArea;
    locationDistrict = result?.district;
    geocodingStatus = result == null
        ? GeocodingStatus.notRequested
        : result.isApproximate
            ? GeocodingStatus.approximate
            : GeocodingStatus.success;
    geocodedAt = result == null ? null : selection.confirmedAt;
    geocodingProvider = result?.provider;
    coordinateSystem = CoordinateReferenceSystem.wgs84;
    _applyingPlace = false;
    _onChanged();
  }

  void _onCoordinateChanged() {
    if (!_applyingPlace) {
      locationSource = PhotoLocationSource.manual;
      locationCity = null;
      locationRegion = null;
      locationCountry = null;
      locationAddress = null;
      locationCountryCode = null;
      locationAdministrativeArea = null;
      locationSubAdministrativeArea = null;
      locationDistrict = null;
      geocodingStatus = GeocodingStatus.notRequested;
      geocodedAt = null;
      geocodingProvider = null;
      coordinateSystem = CoordinateReferenceSystem.wgs84;
    }
    _onChanged();
  }

  void dispose() {
    takenAtCtrl.removeListener(_onChanged);
    latCtrl.removeListener(_onCoordinateChanged);
    lngCtrl.removeListener(_onCoordinateChanged);
    placeNameCtrl.removeListener(_onChanged);
    takenAtCtrl.dispose();
    latCtrl.dispose();
    lngCtrl.dispose();
    placeNameCtrl.dispose();
  }

  static String _formatEditableDateTime(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  static DateTime? _parseEditableDateTime(String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    final match = RegExp(
      r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{1,2}))?$',
    ).firstMatch(text);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.tryParse(match.group(4) ?? '0') ?? 0;
    final minute = int.tryParse(match.group(5) ?? '0') ?? 0;
    if (month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour > 23 ||
        minute > 59) {
      return null;
    }
    final parsed = DateTime(year, month, day, hour, minute);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  static double? _parseCoordinate(
    String value, {
    required double min,
    required double max,
  }) {
    final coordinate = double.tryParse(value.trim());
    if (coordinate == null || coordinate < min || coordinate > max) {
      return null;
    }
    return coordinate;
  }
}
