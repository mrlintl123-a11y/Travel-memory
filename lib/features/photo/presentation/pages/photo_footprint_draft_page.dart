import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/photo_metadata_management_service.dart';
import '../../../../core/services/place_search_service.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/location_metadata.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../widgets/place_search_dialog.dart';

bool canCreatePhotoFootprint(Photo photo) {
  return canGenerateFootprintFromPhoto(photo);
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
  final Map<String, _PhotoDraftControllers> _draftByPhoto = {};
  final _managementService = const PhotoMetadataManagementService();

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.photoIds);
  }

  @override
  void dispose() {
    for (final draft in _draftByPhoto.values) {
      draft.dispose();
    }
    super.dispose();
  }

  _PhotoDraftControllers _draftFor(Photo photo, int index) {
    return _draftByPhoto.putIfAbsent(
      photo.id,
      () => _PhotoDraftControllers.fromPhoto(
        photo,
        defaultName: _defaultName(photo, index),
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Photo _effectivePhoto(Photo photo, int index) {
    final draft = _draftFor(photo, index);
    final time = draft.takenAt == null
        ? photo.captureTime
        : FlexibleTime.exact(draft.takenAt!);
    final replaceLocation = draft.replacesLocationMetadata;
    return photo.withEditedMetadata(
      lat: draft.hasBothCoordinates ? draft.lat : photo.lat,
      lng: draft.hasBothCoordinates ? draft.lng : photo.lng,
      locationSource: draft.locationSource ?? photo.locationSource,
      locationName: draft.placeName ?? photo.locationName ?? photo.note,
      locationCity: replaceLocation
          ? draft.locationCity
          : draft.locationCity ?? photo.locationCity,
      locationRegion: replaceLocation
          ? draft.locationRegion
          : draft.locationRegion ?? photo.locationRegion,
      locationCountry: replaceLocation
          ? draft.locationCountry
          : draft.locationCountry ?? photo.locationCountry,
      locationAddress: replaceLocation
          ? draft.locationAddress
          : draft.locationAddress ?? photo.locationAddress,
      locationCountryCode: replaceLocation
          ? draft.locationCountryCode
          : draft.locationCountryCode ?? photo.locationCountryCode,
      locationAdministrativeArea: replaceLocation
          ? draft.locationAdministrativeArea
          : draft.locationAdministrativeArea ??
              photo.locationAdministrativeArea,
      locationSubAdministrativeArea: replaceLocation
          ? draft.locationSubAdministrativeArea
          : draft.locationSubAdministrativeArea ??
              photo.locationSubAdministrativeArea,
      locationDistrict: replaceLocation
          ? draft.locationDistrict
          : draft.locationDistrict ?? photo.locationDistrict,
      geocodingStatus:
          replaceLocation ? draft.geocodingStatus : photo.geocodingStatus,
      geocodedAt: replaceLocation ? draft.geocodedAt : photo.geocodedAt,
      geocodingProvider:
          replaceLocation ? draft.geocodingProvider : photo.geocodingProvider,
      coordinateSystem:
          replaceLocation ? draft.coordinateSystem : photo.coordinateSystem,
      replaceExtendedLocationMetadata: replaceLocation,
      captureTime: time,
    );
  }

  Future<void> _createFootprints(List<Photo> photos) async {
    final photoRepo = ref.read(photoRepositoryProvider);
    final footprintRepo = ref.read(footprintRepositoryProvider);
    var created = 0;

    for (var i = 0; i < photos.length; i++) {
      final photo = photos[i];
      final effectivePhoto = _effectivePhoto(photo, i);
      if (!_selected.contains(photo.id) ||
          !canCreatePhotoFootprint(effectivePhoto)) {
        continue;
      }
      final draft = _draftFor(photo, i);
      final name = draft.nameCtrl.text.trim();
      final readyPhoto = effectivePhoto.withEditedMetadata(
        lat: effectivePhoto.lat,
        lng: effectivePhoto.lng,
        locationSource: effectivePhoto.locationSource,
        locationName: name.isEmpty ? _defaultName(photo, i) : name,
        locationCity: effectivePhoto.locationCity,
        locationRegion: effectivePhoto.locationRegion,
        locationCountry: effectivePhoto.locationCountry,
        captureTime: effectivePhoto.captureTime,
      );
      await photoRepo.update(readyPhoto);
      await _managementService.generateFootprint(
        photo: readyPhoto,
        photoRepository: photoRepo,
        footprintRepository: footprintRepo,
      );
      created++;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已生成 $created 个照片足迹')));
    context.go(RouteNames.map);
  }

  Future<void> _searchLocation(Photo photo, int index) async {
    final effectivePhoto = _effectivePhoto(photo, index);
    final place = await showPlaceSearchDialog(
      context,
      proximityHint: PlaceSearchProximity.validOrNull(
        effectivePhoto.lat,
        effectivePhoto.lng,
      ),
    );
    if (place == null || !mounted) return;
    _draftFor(photo, index).applyPlace(place);
  }

  Future<void> _applyBatchLocation(List<Photo> photos) async {
    final targets = <({Photo photo, int index})>[];
    for (var index = 0; index < photos.length; index++) {
      final photo = _effectivePhoto(photos[index], index);
      if (_selected.contains(photo.id) && !photo.hasGps) {
        targets.add((photo: photos[index], index: index));
      }
    }
    if (targets.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已选照片中没有缺少定位的照片')));
      return;
    }
    final place = await showPlaceSearchDialog(context);
    if (place == null || !mounted) return;
    for (final target in targets) {
      _draftFor(target.photo, target.index).applyPlace(place);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photoRepo = ref.watch(photoRepositoryProvider);
    final allPhotos =
        widget.photoIds.map(photoRepo.getById).whereType<Photo>().toList();
    final photos = allPhotos;
    final effectivePhotos = <Photo>[
      for (var i = 0; i < photos.length; i++) _effectivePhoto(photos[i], i),
    ];
    final missingGpsCount =
        effectivePhotos.where((photo) => !photo.hasGps).length;
    final missingTakenAtCount = effectivePhotos
        .where((photo) => photo.captureTime.needsMoreDetail)
        .length;
    final selectedCount = effectivePhotos
        .where(
          (photo) =>
              _selected.contains(photo.id) && canCreatePhotoFootprint(photo),
        )
        .length;
    final selectedMissingGpsCount = effectivePhotos
        .where((photo) => _selected.contains(photo.id) && !photo.hasGps)
        .length;

    if (photos.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('生成足迹')),
        body: EmptyView(
          icon: Icons.add_location_alt_outlined,
          title: '没有可生成足迹的照片',
          subtitle: '导入照片不存在或已被删除',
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
                const Icon(Icons.route_outlined, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '只要确认有效地点坐标即可生成足迹；拍摄时间可以未知或稍后补充。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (selectedMissingGpsCount > 0) ...[
            OutlinedButton.icon(
              onPressed: () => _applyBatchLocation(photos),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text('为已选的 $selectedMissingGpsCount 张照片批量补地点'),
            ),
            const SizedBox(height: 12),
          ],
          if (missingGpsCount > 0) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.divider, width: 0.5),
              ),
              child: Text('有 $missingGpsCount 张照片缺少定位，可手动补充地点。'),
            ),
            const SizedBox(height: 12),
          ],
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
                  const Icon(Icons.schedule_outlined, color: AppColors.warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '有 $missingTakenAtCount 张照片时间未知，仍可生成足迹；不会使用当前时间代替。',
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
              draft: _draftFor(photos[i], i),
              effectivePhoto: effectivePhotos[i],
              onSearchLocation: () => _searchLocation(photos[i], i),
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
    required this.draft,
    required this.effectivePhoto,
    required this.onSearchLocation,
    required this.onSelected,
  });

  final Photo photo;
  final int index;
  final bool selected;
  final _PhotoDraftControllers draft;
  final Photo effectivePhoto;
  final VoidCallback onSearchLocation;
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
                  externalPhotoUnavailable: photo.isExternalUnavailable,
                  width: 92,
                  height: 92,
                  borderRadius: BorderRadius.circular(8),
                ),
                if (effectivePhoto.hasGps)
                  const Positioned(right: 6, bottom: 6, child: _GpsBadge()),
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
                    controller: draft.nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '地点名称',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!effectivePhoto.hasGps)
                    Text(
                      '缺少定位，可手动补充地点',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onSearchLocation,
                      icon: const Icon(Icons.travel_explore),
                      label: const Text('搜索地点并选择候选坐标'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: draft.latCtrl,
                          decoration: const InputDecoration(
                            labelText: '纬度（WGS84）',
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
                          controller: draft.lngCtrl,
                          decoration: const InputDecoration(
                            labelText: '经度（WGS84）',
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
                    controller: draft.takenAtCtrl,
                    decoration: const InputDecoration(
                      labelText: '拍摄时间',
                      hintText: '例如 2026-07-05 14:30',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    canCreatePhotoFootprint(effectivePhoto)
                        ? '已有有效定位，可以生成足迹；拍摄时间可选。'
                        : '必须先补齐有效定位；拍摄时间不再是生成条件。',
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

class _PhotoDraftControllers {
  _PhotoDraftControllers({
    required this.nameCtrl,
    required this.takenAtCtrl,
    required this.latCtrl,
    required this.lngCtrl,
    required VoidCallback onChanged,
    this.locationSource,
  }) : _onChanged = onChanged {
    nameCtrl.addListener(_onChanged);
    takenAtCtrl.addListener(_onChanged);
    latCtrl.addListener(_onCoordinateChanged);
    lngCtrl.addListener(_onCoordinateChanged);
  }

  factory _PhotoDraftControllers.fromPhoto(
    Photo photo, {
    required String defaultName,
    required VoidCallback onChanged,
  }) {
    return _PhotoDraftControllers(
      nameCtrl: TextEditingController(text: defaultName),
      takenAtCtrl: TextEditingController(
        text: photo.takenAt == null ? '' : _formatDateTime(photo.takenAt!),
      ),
      latCtrl: TextEditingController(
        text: photo.lat == null ? '' : photo.lat!.toStringAsFixed(6),
      ),
      lngCtrl: TextEditingController(
        text: photo.lng == null ? '' : photo.lng!.toStringAsFixed(6),
      ),
      locationSource: photo.locationSource,
      onChanged: onChanged,
    );
  }

  final TextEditingController nameCtrl;
  final TextEditingController takenAtCtrl;
  final TextEditingController latCtrl;
  final TextEditingController lngCtrl;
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
  bool replacesLocationMetadata = false;
  bool _applyingPlace = false;

  String? get placeName {
    final value = nameCtrl.text.trim();
    return value.isEmpty ? null : value;
  }

  DateTime? get takenAt => _parseDateTime(takenAtCtrl.text);
  double? get lat => _parseCoordinate(latCtrl.text, min: -90, max: 90);
  double? get lng => _parseCoordinate(lngCtrl.text, min: -180, max: 180);

  bool get hasBothCoordinates {
    final latitude = lat;
    final longitude = lng;
    if (latitude == null || longitude == null) return false;
    return !(latitude == 0 && longitude == 0);
  }

  void applyPlace(PlaceSearchResult place) {
    final normalized = place.normalizedForDatabase();
    _applyingPlace = true;
    nameCtrl.text = normalized.name;
    latCtrl.text = normalized.lat.toStringAsFixed(6);
    lngCtrl.text = normalized.lng.toStringAsFixed(6);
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
    replacesLocationMetadata = true;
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
      replacesLocationMetadata = true;
    }
    _onChanged();
  }

  void dispose() {
    nameCtrl.removeListener(_onChanged);
    takenAtCtrl.removeListener(_onChanged);
    latCtrl.removeListener(_onCoordinateChanged);
    lngCtrl.removeListener(_onCoordinateChanged);
    nameCtrl.dispose();
    takenAtCtrl.dispose();
    latCtrl.dispose();
    lngCtrl.dispose();
  }

  static String _formatDateTime(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  static DateTime? _parseDateTime(String value) {
    final match = RegExp(
      r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{1,2}))?$',
    ).firstMatch(value.trim());
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.tryParse(match.group(4) ?? '0') ?? 0;
    final minute = int.tryParse(match.group(5) ?? '0') ?? 0;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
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
