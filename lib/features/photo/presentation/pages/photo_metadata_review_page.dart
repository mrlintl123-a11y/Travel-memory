import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/imported_photo_storage_service.dart';
import '../../../../core/services/local_image_import_service.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';

class PhotoMetadataReviewPage extends ConsumerStatefulWidget {
  const PhotoMetadataReviewPage({
    super.key,
    required this.candidates,
  });

  final List<LocalImageImportCandidate> candidates;

  @override
  ConsumerState<PhotoMetadataReviewPage> createState() =>
      _PhotoMetadataReviewPageState();
}

class _PhotoMetadataReviewPageState
    extends ConsumerState<PhotoMetadataReviewPage> {
  final _service = const LocalImageImportService();
  final _photoStorage = const ImportedPhotoStorageService();
  final Set<String> _footprintPaths = {};
  final Set<String> _expandedPaths = {};
  final Map<String, _ManualMetadataControllers> _manualByPath = {};
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    _footprintPaths.addAll(
      widget.candidates
          .where((candidate) => _canCreateFootprint(candidate))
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
    if (importable.isEmpty || _confirming) return;

    setState(() => _confirming = true);
    final repo = ref.read(photoRepositoryProvider);
    final footprintPhotoIds = <String>[];
    var imported = 0;
    var skippedUnreadable = 0;

    for (final candidate in importable) {
      final isReadable = await _service.isReadableFile(candidate.path);
      if (!isReadable) {
        skippedUnreadable++;
        continue;
      }

      late final String storedPath;
      try {
        storedPath = await _photoStorage.importFilePath(
          candidate.path,
          preferredFileName: candidate.fileName,
        );
      } catch (_) {
        skippedUnreadable++;
        continue;
      }

      final photo = await repo.create(
        Photo(
          id: '',
          path: storedPath,
          lat: _effectiveLat(candidate),
          lng: _effectiveLng(candidate),
          takenAt: _effectiveTakenAt(candidate),
          width: candidate.width,
          height: candidate.height,
          source: candidate.source,
          note: _manualByPath[candidate.path]?.placeName,
        ),
      );
      imported++;

      if (_footprintPaths.contains(candidate.path) &&
          _canCreateFootprint(candidate)) {
        footprintPhotoIds.add(photo.id);
      }
    }

    if (!mounted) return;
    setState(() => _confirming = false);

    if (imported == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            skippedUnreadable > 0 ? '选中的照片路径已不可读，请重新选择文件。' : '没有可导入的照片。',
          ),
        ),
      );
      return;
    }

    final skippedText = skippedUnreadable > 0 ? '，跳过 $skippedUnreadable 张' : '';
    if (footprintPhotoIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 $imported 张照片$skippedText，暂未生成足迹')),
      );
      context.go(RouteNames.photoGallery);
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已导入 $imported 张照片$skippedText，'
          '${footprintPhotoIds.length} 张可继续生成足迹',
        ),
      ),
    );
    await GoRouter.of(context).pushReplacement(
      RouteNames.photoFootprintDraft,
      extra: footprintPhotoIds,
    );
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
        title: const Text('检查照片元数据'),
        actions: [
          TextButton(
            onPressed: importableCount == 0 || _confirming ? null : _confirm,
            child: Text(_confirming ? '导入中...' : '导入($importableCount)'),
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
          ),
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
                  selectedForFootprint:
                      _footprintPaths.contains(candidate.path),
                  expanded: _expandedPaths.contains(candidate.path),
                  manual: _manualByPath[candidate.path],
                  effectiveTakenAt: _effectiveTakenAt(candidate),
                  effectiveLat: _effectiveLat(candidate),
                  effectiveLng: _effectiveLng(candidate),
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
        _effectiveTakenAt(candidate) != null &&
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
  });

  final int total;
  final int importable;
  final int ready;
  final int selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.memoryMapTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Row(
        children: [
          const Icon(Icons.fact_check_outlined, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '共 $total 张，$importable 张可导入，$ready 张可生成足迹。'
              '元数据不足的照片会先进入照片库，可补充时间和经纬度后再生成足迹。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          _CountPill(label: '足迹 $selected'),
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
    required this.onToggleExpanded,
    required this.onSelectedForFootprint,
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
  final VoidCallback? onToggleExpanded;
  final ValueChanged<bool>? onSelectedForFootprint;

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
                          style:
                              Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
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
                            : '这张照片会先导入照片库；补充拍摄时间和经纬度后可生成足迹。'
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
                      _ManualMetadataEditor(manual: manual!),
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
  const _ManualMetadataEditor({required this.manual});

  final _ManualMetadataControllers manual;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                    labelText: '纬度',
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
                    labelText: '经度',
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
            '不填写也会导入照片；补齐拍摄时间、纬度和经度后可勾选生成足迹。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: AppColors.textTertiary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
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
  }) : _onChanged = onChanged {
    takenAtCtrl.addListener(_onChanged);
    latCtrl.addListener(_onChanged);
    lngCtrl.addListener(_onChanged);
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
    );
  }

  final TextEditingController takenAtCtrl;
  final TextEditingController latCtrl;
  final TextEditingController lngCtrl;
  final TextEditingController placeNameCtrl;
  final VoidCallback _onChanged;

  DateTime? get takenAt => _parseEditableDateTime(takenAtCtrl.text);
  double? get lat => _parseCoordinate(latCtrl.text, min: -90, max: 90);
  double? get lng => _parseCoordinate(lngCtrl.text, min: -180, max: 180);
  bool get hasBothCoordinates => lat != null && lng != null;

  String? get placeName {
    final value = placeNameCtrl.text.trim();
    return value.isEmpty ? null : value;
  }

  void dispose() {
    takenAtCtrl.removeListener(_onChanged);
    latCtrl.removeListener(_onChanged);
    lngCtrl.removeListener(_onChanged);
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
    return DateTime(year, month, day, hour, minute);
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
