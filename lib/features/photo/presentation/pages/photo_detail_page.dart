import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/photo_metadata_management_service.dart';
import '../../../../core/services/coordinate_transform_service.dart';
import '../../../../core/services/place_search_service.dart';
import '../../../../core/services/reverse_geocoding_service.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/location_metadata.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../widgets/place_search_dialog.dart';
import '../widgets/photo_map_picker_dialog.dart';

class PhotoDetailPage extends ConsumerStatefulWidget {
  const PhotoDetailPage({super.key, required this.photoId});

  final String photoId;

  @override
  ConsumerState<PhotoDetailPage> createState() => _PhotoDetailPageState();
}

class _PhotoDetailPageState extends ConsumerState<PhotoDetailPage> {
  final _placeCtrl = TextEditingController();
  final _latCtrl = TextEditingController();
  final _lngCtrl = TextEditingController();
  final _managementService = const PhotoMetadataManagementService();

  bool _editing = false;
  bool _saving = false;
  bool _applyingPlace = false;
  bool _identifyingRegion = false;
  PhotoLocationSource? _locationSource;
  String? _locationCity;
  String? _locationRegion;
  String? _locationCountry;
  String? _locationAddress;
  String? _locationCountryCode;
  String? _locationAdministrativeArea;
  String? _locationSubAdministrativeArea;
  String? _locationDistrict;
  String? _nearbyCityName;
  double? _nearbyCityDistanceKm;
  GeocodingStatus _geocodingStatus = GeocodingStatus.notRequested;
  DateTime? _geocodedAt;
  String? _geocodingProvider;
  CoordinateReferenceSystem _coordinateSystem = CoordinateReferenceSystem.wgs84;
  bool _replaceExtendedLocationMetadata = false;
  TimePrecision _timePrecision = TimePrecision.unknown;
  int? _year;
  int? _month;
  int? _day;
  int? _hour;
  int? _minute;

  @override
  void initState() {
    super.initState();
    final photo = ref.read(photoRepositoryProvider).getById(widget.photoId);
    if (photo != null) _loadPhoto(photo);
    _latCtrl.addListener(_onCoordinatesChanged);
    _lngCtrl.addListener(_onCoordinatesChanged);
  }

  @override
  void dispose() {
    _latCtrl.removeListener(_onCoordinatesChanged);
    _lngCtrl.removeListener(_onCoordinatesChanged);
    _placeCtrl.dispose();
    _latCtrl.dispose();
    _lngCtrl.dispose();
    super.dispose();
  }

  void _loadPhoto(Photo photo) {
    _applyingPlace = true;
    _placeCtrl.text = photo.locationName ?? photo.note ?? '';
    _latCtrl.text = photo.lat?.toStringAsFixed(6) ?? '';
    _lngCtrl.text = photo.lng?.toStringAsFixed(6) ?? '';
    _locationSource = photo.locationSource;
    _locationCity = photo.locationCity;
    _locationRegion = photo.locationRegion;
    _locationCountry = photo.locationCountry;
    _locationAddress = photo.locationAddress;
    _locationCountryCode = photo.locationCountryCode;
    _locationAdministrativeArea = photo.locationAdministrativeArea;
    _locationSubAdministrativeArea = photo.locationSubAdministrativeArea;
    _locationDistrict = photo.locationDistrict;
    _nearbyCityName = photo.nearbyCityName;
    _nearbyCityDistanceKm = photo.nearbyCityDistanceKm;
    _geocodingStatus = photo.geocodingStatus;
    _geocodedAt = photo.geocodedAt;
    _geocodingProvider = photo.geocodingProvider;
    _coordinateSystem = photo.coordinateSystem;
    _replaceExtendedLocationMetadata = false;
    final time = photo.captureTime;
    _timePrecision = time.precision;
    _year = time.year;
    _month = time.month;
    _day = time.day;
    _hour = time.exact?.hour;
    _minute = time.exact?.minute;
    _applyingPlace = false;
  }

  void _onCoordinatesChanged() {
    if (_applyingPlace || !_editing) return;
    _locationSource = PhotoLocationSource.manual;
    _locationCity = null;
    _locationRegion = null;
    _locationCountry = null;
    _locationAddress = null;
    _locationCountryCode = null;
    _locationAdministrativeArea = null;
    _locationSubAdministrativeArea = null;
    _locationDistrict = null;
    _nearbyCityName = null;
    _nearbyCityDistanceKm = null;
    _geocodingStatus = GeocodingStatus.notRequested;
    _geocodedAt = null;
    _geocodingProvider = null;
    _coordinateSystem = CoordinateReferenceSystem.wgs84;
    _replaceExtendedLocationMetadata = true;
    if (mounted) setState(() {});
  }

  Future<void> _searchPlace() async {
    final place = await showPlaceSearchDialog(
      context,
      proximityHint: PlaceSearchProximity.validOrNull(
        double.tryParse(_latCtrl.text.trim()),
        double.tryParse(_lngCtrl.text.trim()),
      ),
    );
    if (place == null || !mounted) return;
    final normalized = place.normalizedForDatabase();
    _applyingPlace = true;
    _placeCtrl.text = normalized.name;
    _latCtrl.text = normalized.lat.toStringAsFixed(6);
    _lngCtrl.text = normalized.lng.toStringAsFixed(6);
    _locationSource = PhotoLocationSource.geocoded;
    _locationCity = normalized.city;
    _locationRegion = normalized.administrativeArea ?? normalized.region;
    _locationCountry = normalized.country;
    _locationAddress = normalized.address;
    _locationCountryCode = normalized.countryCode;
    _locationAdministrativeArea = normalized.administrativeArea;
    _locationSubAdministrativeArea = normalized.subAdministrativeArea;
    _locationDistrict = normalized.district;
    _nearbyCityName = null;
    _nearbyCityDistanceKm = null;
    _geocodingStatus = GeocodingStatus.success;
    _geocodedAt = DateTime.now();
    _geocodingProvider = normalized.provider;
    _coordinateSystem = CoordinateReferenceSystem.wgs84;
    _replaceExtendedLocationMetadata = true;
    _applyingPlace = false;
    setState(() {});
  }

  Future<void> _pickMapPoint() async {
    final coordinates = _parseCoordinates();
    final selection = await showPhotoMapPickerDialog(
      context,
      initialLat: coordinates.error == null ? coordinates.lat : null,
      initialLng: coordinates.error == null ? coordinates.lng : null,
    );
    if (selection == null || !mounted) return;
    final result = selection.location;
    _applyingPlace = true;
    _latCtrl.text = selection.lat.toStringAsFixed(6);
    _lngCtrl.text = selection.lng.toStringAsFixed(6);
    _placeCtrl.text = result?.placeName ?? '';
    _locationSource = PhotoLocationSource.mapPoint;
    _locationCity = result?.city;
    _locationRegion = result?.effectiveAdministrativeArea;
    _locationCountry = result?.country;
    _locationAddress = result?.address;
    _locationCountryCode = result?.countryCode;
    _locationAdministrativeArea = result?.administrativeArea;
    _locationSubAdministrativeArea = result?.subAdministrativeArea;
    _locationDistrict = result?.district;
    _nearbyCityName = null;
    _nearbyCityDistanceKm = null;
    _geocodingStatus = result == null
        ? GeocodingStatus.notRequested
        : result.isApproximate
            ? GeocodingStatus.approximate
            : GeocodingStatus.success;
    _geocodedAt = result == null ? null : selection.confirmedAt;
    _geocodingProvider = result?.provider;
    _coordinateSystem = CoordinateReferenceSystem.wgs84;
    _replaceExtendedLocationMetadata = true;
    _applyingPlace = false;
    setState(() {});
    _showMessage('地图坐标已选择，请点右上角“保存”完成写入');
  }

  Future<void> _identifyRegionFromGps(Photo photo) async {
    if (_identifyingRegion || !photo.hasGps) return;
    setState(() => _identifyingRegion = true);
    final repository = ref.read(photoRepositoryProvider);
    final service = defaultReverseGeocodingService();
    try {
      final point = const CoordinateTransformService().toDatabaseStandard(
        CoordinatePoint(
          lat: photo.lat!,
          lng: photo.lng!,
          referenceSystem: photo.coordinateSystem,
        ),
      );
      final result = await reverseGeocodeIfValid(
        service,
        lat: point.lat,
        lng: point.lng,
      );
      if (result == null ||
          (!result.hasStructuredLocation && !result.isApproximate)) {
        final unavailable = service is UnavailableReverseGeocodingService;
        await repository.update(
          photo.copyWith(
            geocodingStatus: unavailable
                ? GeocodingStatus.unavailable
                : GeocodingStatus.failed,
          ),
        );
        ref.invalidate(photoRepositoryProvider);
        _showMessage(
          unavailable ? '当前平台没有可用的系统地点识别组件' : '没有识别到结构化地区，GPS 已保留，可稍后重试',
        );
        return;
      }
      final geocodedAt = DateTime.now();
      final updated = photo.copyWith(
        lat: point.lat,
        lng: point.lng,
        locationName: _trimmedOrNull(photo.locationName) ?? result.placeName,
        locationCity: _trimmedOrNull(photo.locationCity) ?? result.city,
        locationRegion: _trimmedOrNull(photo.locationRegion) ??
            result.effectiveAdministrativeArea,
        locationCountry:
            _trimmedOrNull(photo.locationCountry) ?? result.country,
        locationAddress:
            _trimmedOrNull(photo.locationAddress) ?? result.address,
        locationCountryCode:
            _trimmedOrNull(photo.locationCountryCode) ?? result.countryCode,
        locationAdministrativeArea:
            _trimmedOrNull(photo.locationAdministrativeArea) ??
                result.administrativeArea,
        locationSubAdministrativeArea:
            _trimmedOrNull(photo.locationSubAdministrativeArea) ??
                result.subAdministrativeArea,
        locationDistrict:
            _trimmedOrNull(photo.locationDistrict) ?? result.district,
        nearbyCityName: result.nearbyCityName,
        nearbyCityDistanceKm: result.nearbyCityDistanceKm,
        locationSource: _sourceForReverseResult(photo.locationSource, result),
        geocodingStatus: result.isApproximate
            ? GeocodingStatus.approximate
            : GeocodingStatus.success,
        geocodedAt: geocodedAt,
        geocodingProvider: result.provider,
        coordinateSystem: CoordinateReferenceSystem.wgs84,
      );
      await repository.update(updated);
      ref.invalidate(photoRepositoryProvider);
      if (!mounted) return;
      _loadPhoto(updated);
      _showMessage(
        result.isApproximate
            ? '已保存近似地区；照片与地图仍使用原始 GPS'
            : '地点信息已补全；关联足迹不会在未确认时自动改变',
      );
    } on GeocodingServiceException catch (error) {
      await repository.update(
        photo.copyWith(
          geocodingStatus: error.retryable
              ? GeocodingStatus.failed
              : GeocodingStatus.unavailable,
        ),
      );
      ref.invalidate(photoRepositoryProvider);
      _showMessage(error.message);
    } catch (_) {
      await repository.update(
        photo.copyWith(geocodingStatus: GeocodingStatus.failed),
      );
      ref.invalidate(photoRepositoryProvider);
      _showMessage('地点识别失败，GPS 已保留，可稍后重试');
    } finally {
      if (mounted) setState(() => _identifyingRegion = false);
    }
  }

  Future<void> _save(Photo original, List<Footprint> linked) async {
    if (_saving) return;
    final coordinates = _parseCoordinates();
    if (coordinates.error != null) {
      _showMessage(coordinates.error!);
      return;
    }
    final time = _buildTime();
    if (time == null) return;
    final edited = original.withEditedMetadata(
      lat: coordinates.lat,
      lng: coordinates.lng,
      locationSource: coordinates.lat == null ? null : _locationSource,
      locationName: _trimmedOrNull(_placeCtrl.text),
      locationCity: coordinates.lat == null ? null : _locationCity,
      locationRegion: coordinates.lat == null ? null : _locationRegion,
      locationCountry: coordinates.lat == null ? null : _locationCountry,
      locationAddress: coordinates.lat == null ? null : _locationAddress,
      locationCountryCode:
          coordinates.lat == null ? null : _locationCountryCode,
      locationAdministrativeArea:
          coordinates.lat == null ? null : _locationAdministrativeArea,
      locationSubAdministrativeArea:
          coordinates.lat == null ? null : _locationSubAdministrativeArea,
      locationDistrict: coordinates.lat == null ? null : _locationDistrict,
      nearbyCityName: coordinates.lat == null ? null : _nearbyCityName,
      nearbyCityDistanceKm:
          coordinates.lat == null ? null : _nearbyCityDistanceKm,
      geocodingStatus: coordinates.lat == null
          ? GeocodingStatus.notRequested
          : _geocodingStatus,
      geocodedAt: coordinates.lat == null ? null : _geocodedAt,
      geocodingProvider: coordinates.lat == null ? null : _geocodingProvider,
      coordinateSystem: _coordinateSystem,
      replaceExtendedLocationMetadata:
          _replaceExtendedLocationMetadata || coordinates.lat == null,
      captureTime: time,
    );

    var mode = LinkedPhotoUpdateMode.photoOnly;
    if (linked.isNotEmpty) {
      final choice = await _chooseLinkedUpdate(linked.length);
      if (choice == null || choice == LinkedPhotoUpdateMode.cancel) return;
      mode = choice;
      if (mode == LinkedPhotoUpdateMode.syncFootprints && !edited.hasGps) {
        _showMessage('关联足迹必须保留有效坐标；请选择“仅更新照片信息”或补齐地点。');
        return;
      }
    }

    setState(() => _saving = true);
    try {
      await _managementService.saveMetadata(
        editedPhoto: edited,
        linkedFootprints: linked,
        mode: mode,
        photoRepository: ref.read(photoRepositoryProvider),
        footprintRepository: ref.read(footprintRepositoryProvider),
      );
      ref.invalidate(photoRepositoryProvider);
      ref.invalidate(footprintRepositoryProvider);
      if (!mounted) return;
      setState(() {
        _editing = false;
        _loadPhoto(edited);
      });
      _showMessage(
        mode == LinkedPhotoUpdateMode.syncFootprints
            ? '照片信息和 ${linked.length} 个关联足迹已更新'
            : '照片元数据已保存',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<LinkedPhotoUpdateMode?> _chooseLinkedUpdate(int count) {
    return showDialog<LinkedPhotoUpdateMode>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('这张照片已经关联足迹'),
        content: Text(
          '这张照片关联 $count 个足迹。请选择是否同步修改关联足迹的位置和旅行时间。',
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(LinkedPhotoUpdateMode.cancel),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(LinkedPhotoUpdateMode.photoOnly),
            child: const Text('仅更新照片信息'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(
              LinkedPhotoUpdateMode.syncFootprints,
            ),
            child: const Text('同时更新关联足迹'),
          ),
        ],
      ),
    );
  }

  Future<void> _generateFootprint(Photo photo) async {
    if (!photo.hasGps) {
      _showMessage('请先补充有效拍摄地点');
      return;
    }
    final footprint = await _managementService.generateFootprint(
      photo: photo,
      photoRepository: ref.read(photoRepositoryProvider),
      footprintRepository: ref.read(footprintRepositoryProvider),
    );
    ref.invalidate(photoRepositoryProvider);
    ref.invalidate(footprintRepositoryProvider);
    if (!mounted) return;
    setState(() {});
    _showMessage('足迹已生成：${photo.captureTime.label}');
    await context.push('${RouteNames.footprintDetail}/${footprint.id}');
  }

  FlexibleTime? _buildTime() {
    switch (_timePrecision) {
      case TimePrecision.unknown:
        return const FlexibleTime.unknown();
      case TimePrecision.year:
        if (_year == null) return _timeError('请选择拍摄年份');
        return FlexibleTime.year(_year!);
      case TimePrecision.yearMonth:
        if (_year == null || _month == null) {
          return _timeError('请选择拍摄年份和月份');
        }
        return FlexibleTime.yearMonth(_year!, _month!);
      case TimePrecision.date:
        if (_year == null || _month == null || _day == null) {
          return _timeError('请选择完整拍摄日期');
        }
        final value = FlexibleTime.date(_year!, _month!, _day!);
        if (!value.isKnown) return _timeError('拍摄日期无效');
        return value;
      case TimePrecision.exact:
        if (_year == null ||
            _month == null ||
            _day == null ||
            _hour == null ||
            _minute == null) {
          return _timeError('请选择完整拍摄日期和时间');
        }
        final date = FlexibleTime.date(_year!, _month!, _day!);
        if (!date.isKnown) return _timeError('拍摄日期无效');
        return FlexibleTime.exact(
          DateTime(_year!, _month!, _day!, _hour!, _minute!),
        );
    }
  }

  FlexibleTime? _timeError(String message) {
    _showMessage(message);
    return null;
  }

  ({double? lat, double? lng, String? error}) _parseCoordinates() {
    final latText = _latCtrl.text.trim();
    final lngText = _lngCtrl.text.trim();
    if (latText.isEmpty && lngText.isEmpty) {
      return (lat: null, lng: null, error: null);
    }
    final lat = double.tryParse(latText);
    final lng = double.tryParse(lngText);
    if (lat == null || lng == null) {
      return (lat: null, lng: null, error: '请同时填写有效纬度和经度');
    }
    if (lat.abs() > 90 || lng.abs() > 180 || (lat == 0 && lng == 0)) {
      return (lat: null, lng: null, error: '坐标无效；不能使用 0,0 或越界坐标');
    }
    return (lat: lat, lng: lng, error: null);
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final photo = ref.watch(photoRepositoryProvider).getById(widget.photoId);
    if (photo == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('照片不存在或已被删除')),
      );
    }
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final linked = linkedFootprintsForPhoto(photo, footprints);
    final tripIds = <String>{
      if (photo.tripId != null) photo.tripId!,
      for (final footprint in linked)
        if (footprint.tripId != null) footprint.tripId!,
    };
    final trips = ref
        .watch(tripRepositoryProvider)
        .getAll()
        .where((trip) => tripIds.contains(trip.id))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('照片详情'),
        actions: [
          if (_editing)
            TextButton(
              onPressed: _saving ? null : () => _save(photo, linked),
              child: Text(_saving ? '保存中...' : '保存'),
            )
          else
            IconButton(
              onPressed: () => setState(() => _editing = true),
              tooltip: '编辑元数据',
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          TravelImage(
            filePath: photo.path,
            url: photo.path.startsWith('http') ? photo.path : null,
            externalPhotoUnavailable: photo.isExternalUnavailable,
            height: 360,
            fit: BoxFit.contain,
            borderRadius: BorderRadius.circular(12),
          ),
          const SizedBox(height: 16),
          if (_editing)
            _buildEditor(photo)
          else
            _buildMetadata(photo, linked, trips.map((trip) => trip.title)),
          const SizedBox(height: 16),
          if (!_editing && linked.isEmpty && photo.hasGps)
            FilledButton.icon(
              onPressed: () => _generateFootprint(photo),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text('生成足迹（${photo.captureTime.label}）'),
            ),
          if (!_editing && _needsStructuredRegion(photo)) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _identifyingRegion
                  ? null
                  : () => _identifyRegionFromGps(photo),
              icon: _identifyingRegion
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.public_outlined),
              label: Text(
                _identifyingRegion ? '正在识别地区…' : '重新识别地区',
              ),
            ),
          ],
          if (!_editing && linked.isEmpty && !photo.hasGps)
            FilledButton.icon(
              onPressed: () async {
                setState(() => _editing = true);
                await _searchPlace();
              },
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: const Text('补充拍摄地点'),
            ),
          if (!_editing && linked.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => context.push(
                '${RouteNames.footprintDetail}/${linked.first.id}',
              ),
              icon: const Icon(Icons.route_outlined),
              label: Text('查看关联足迹（${linked.length}）'),
            ),
        ],
      ),
    );
  }

  Widget _buildMetadata(
    Photo photo,
    List<Footprint> linked,
    Iterable<String> tripNames,
  ) {
    final locationName = photo.locationName ?? photo.note;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _DetailRow(
              icon: linked.isEmpty
                  ? Icons.pending_actions_outlined
                  : Icons.route_outlined,
              label: '足迹状态',
              value: linked.isEmpty ? '尚未生成足迹' : '已生成 ${linked.length} 个足迹',
            ),
            _DetailRow(
              icon: Icons.route_outlined,
              label: '关联足迹',
              value: linked.isEmpty
                  ? '未关联'
                  : linked.map((item) => item.name).join('、'),
            ),
            _DetailRow(
              icon: Icons.place_outlined,
              label: '地点',
              value: locationName?.trim().isNotEmpty == true
                  ? locationName!.trim()
                  : '未设置',
            ),
            _DetailRow(
              icon: Icons.pin_drop_outlined,
              label: '坐标',
              value: photo.hasGps
                  ? '${photo.lat!.toStringAsFixed(6)}, '
                      '${photo.lng!.toStringAsFixed(6)}'
                  : '无有效定位',
            ),
            _DetailRow(
              icon: Icons.gps_fixed,
              label: '定位来源',
              value: _locationSourceLabel(photo.locationSource),
            ),
            _DetailRow(
              icon: Icons.public_outlined,
              label: '地区',
              value: _structuredLocationLabel(photo),
            ),
            if (photo.geocodingStatus == GeocodingStatus.approximate) ...[
              const _DetailRow(
                icon: Icons.info_outline,
                label: '定位精度',
                value: '近似地区（地图点仍为原始 GPS）',
              ),
              if (photo.nearbyCityName case final city?)
                _DetailRow(
                  icon: Icons.location_city_outlined,
                  label: '最近城市',
                  value: _nearbyCityLabel(
                    city,
                    photo.nearbyCityDistanceKm,
                  ),
                ),
            ],
            _DetailRow(
              icon: Icons.storage_outlined,
              label: '坐标标准',
              value: photo.coordinateSystem == CoordinateReferenceSystem.wgs84
                  ? 'WGS84（Travel Mate 数据库标准）'
                  : 'GCJ-02（保存前需转换）',
            ),
            _DetailRow(
              icon: Icons.schedule_outlined,
              label: '拍摄时间',
              value: '${_precisionLabel(photo.captureTime.precision)} · '
                  '${photo.captureTime.label}',
            ),
            _DetailRow(
              icon: Icons.photo_library_outlined,
              label: '照片来源',
              value: _photoSourceLabel(photo.source),
            ),
            _DetailRow(
              icon: Icons.luggage_outlined,
              label: '关联行程',
              value: tripNames.isEmpty ? '未关联' : tripNames.join('、'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditor(Photo photo) {
    final coordinates = _parseCoordinates();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('拍摄地点', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _searchPlace,
                  icon: const Icon(Icons.travel_explore),
                  label: const Text('搜索地点并手动选择候选'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('photo-detail-map-picker'),
                  onPressed: _pickMapPoint,
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('地图选点'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _placeCtrl,
                  decoration: const InputDecoration(
                    labelText: '地点名称',
                    hintText: '搜索不到时可手动填写',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _latCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '纬度（WGS84）',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _lngCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: '经度（WGS84）',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '定位来源：${_locationSourceLabel(_locationSource)}。'
                  '地点搜索会优先使用系统在线服务，并回退离线有限目录；'
                  '地图选点和手动坐标均按 WGS84 保存。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (coordinates.lat != null && coordinates.lng != null) ...[
          const SizedBox(height: 12),
          _CoordinateMapPreview(lat: coordinates.lat!, lng: coordinates.lng!),
        ],
        const SizedBox(height: 12),
        _buildTimeEditor(photo),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _saving
              ? null
              : () {
                  setState(() {
                    _editing = false;
                    _loadPhoto(photo);
                  });
                },
          child: const Text('取消编辑'),
        ),
      ],
    );
  }

  Widget _buildTimeEditor(Photo photo) {
    final years = _yearOptions();
    final showYear = _timePrecision != TimePrecision.unknown;
    final showMonth = _timePrecision.index >= TimePrecision.yearMonth.index;
    final showDay = _timePrecision.index >= TimePrecision.date.index;
    final showClock = _timePrecision == TimePrecision.exact;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('拍摄时间', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            DropdownButtonFormField<TimePrecision>(
              key: ValueKey('precision-${_timePrecision.name}'),
              initialValue: _timePrecision,
              decoration: const InputDecoration(labelText: '时间精度'),
              items: [
                for (final precision in TimePrecision.values)
                  DropdownMenuItem(
                    value: precision,
                    child: Text(_precisionLabel(precision)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _timePrecision = value);
              },
            ),
            if (showYear) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                key: ValueKey('year-$_year-${_timePrecision.name}'),
                initialValue: years.contains(_year) ? _year : null,
                decoration: const InputDecoration(labelText: '年份'),
                items: [
                  for (final year in years)
                    DropdownMenuItem(value: year, child: Text('$year年')),
                ],
                onChanged: (value) => setState(() => _year = value),
              ),
            ],
            if (showMonth) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                key: ValueKey('month-$_month-${_timePrecision.name}'),
                initialValue: _month,
                decoration: const InputDecoration(labelText: '月份'),
                items: [
                  for (var month = 1; month <= 12; month++)
                    DropdownMenuItem(value: month, child: Text('$month月')),
                ],
                onChanged: (value) {
                  setState(() {
                    _month = value;
                    if (_day != null && _day! > _daysInSelectedMonth) {
                      _day = null;
                    }
                  });
                },
              ),
            ],
            if (showDay) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                key: ValueKey(
                  'day-$_day-$_year-$_month-${_timePrecision.name}',
                ),
                initialValue:
                    _day != null && _day! <= _daysInSelectedMonth ? _day : null,
                decoration: const InputDecoration(labelText: '日期'),
                items: [
                  for (var day = 1; day <= _daysInSelectedMonth; day++)
                    DropdownMenuItem(value: day, child: Text('$day日')),
                ],
                onChanged: (value) => setState(() => _day = value),
              ),
            ],
            if (showClock) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _pickClockTime,
                icon: const Icon(Icons.schedule_outlined),
                label: Text(
                  _hour == null || _minute == null
                      ? '选择具体时间'
                      : '${_twoDigits(_hour!)}:${_twoDigits(_minute!)}',
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              '不会用当前时间、1 月 1 日或月初日期补齐未知部分。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickClockTime() async {
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour ?? 12, minute: _minute ?? 0),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _hour = selected.hour;
      _minute = selected.minute;
    });
  }

  List<int> _yearOptions() {
    final values = [
      for (var year = DateTime.now().year + 1; year >= 1800; year--) year,
    ];
    if (_year != null && !values.contains(_year)) values.add(_year!);
    values.sort((a, b) => b.compareTo(a));
    return values;
  }

  int get _daysInSelectedMonth {
    if (_year == null || _month == null) return 31;
    return DateTime(_year!, _month! + 1, 0).day;
  }

  static String? _trimmedOrNull(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

class _CoordinateMapPreview extends StatelessWidget {
  const _CoordinateMapPreview({required this.lat, required this.lng});

  final double lat;
  final double lng;

  @override
  Widget build(BuildContext context) {
    final point = LatLng(lat, lng);
    return SizedBox(
      height: 190,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FlutterMap(
          options: MapOptions(
            initialCenter: point,
            initialZoom: 14,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.none,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.travel.mate.travel_mate',
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: point,
                  width: 44,
                  height: 44,
                  child: const Icon(
                    Icons.location_on,
                    size: 40,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const RichAttributionWidget(
              showFlutterMapAttribution: false,
              attributions: [
                TextSourceAttribution('OpenStreetMap contributors'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: 10),
          SizedBox(
            width: 90,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

String _locationSourceLabel(PhotoLocationSource? source) => switch (source) {
      PhotoLocationSource.exif => 'EXIF GPS',
      PhotoLocationSource.systemAsset => '系统相册',
      PhotoLocationSource.manual => '手动输入',
      PhotoLocationSource.geocoded => '地点搜索匹配',
      PhotoLocationSource.nearbyCity => '最近城市近似识别',
      PhotoLocationSource.reverseGeocoded => 'GPS 逆地理编码',
      PhotoLocationSource.mapPoint => '地图选点',
      null => '未设置',
    };

String _structuredLocationLabel(Photo photo) {
  final parts = <String?>[
    photo.locationCountry,
    photo.locationAdministrativeArea ?? photo.locationRegion,
    photo.locationCity,
    photo.locationDistrict,
  ].whereType<String>().where((value) => value.trim().isNotEmpty).toSet();
  if (parts.isNotEmpty) {
    final label = parts.join(' · ');
    return photo.geocodingStatus == GeocodingStatus.approximate
        ? '$label · 近似地区'
        : label;
  }
  final latitude = photo.lat;
  final longitude = photo.lng;
  if (latitude == null && longitude == null) {
    return '照片没有 GPS，可手动补充地点';
  }
  if (latitude == null ||
      longitude == null ||
      !latitude.isFinite ||
      !longitude.isFinite ||
      latitude.abs() > 90 ||
      longitude.abs() > 180 ||
      (latitude == 0 && longitude == 0)) {
    return 'GPS 数据无效，请手动补充地点';
  }
  return switch (photo.geocodingStatus) {
    GeocodingStatus.approximate => photo.nearbyCityName == null
        ? 'GPS 有效，无明确行政区（近似地区）'
        : '${_nearbyCityLabel(photo.nearbyCityName!, photo.nearbyCityDistanceKm)} · 近似地区',
    GeocodingStatus.failed => 'GPS 有效，地区识别失败，可重新识别',
    GeocodingStatus.unavailable => 'GPS 有效，地点服务暂不可用',
    _ => 'GPS 有效，地区尚未识别',
  };
}

bool _needsStructuredRegion(Photo photo) {
  if (!photo.hasGps) return false;
  if (photo.geocodingStatus == GeocodingStatus.approximate) return false;
  final fields = <String?>[
    photo.locationCountry,
    photo.locationAdministrativeArea ?? photo.locationRegion,
    photo.locationCity,
    photo.locationDistrict,
  ]
      .map((value) => value?.trim())
      .whereType<String>()
      .where(
        (value) => value.isNotEmpty,
      )
      .toSet();
  return fields.length < 2;
}

PhotoLocationSource _sourceForReverseResult(
  PhotoLocationSource? current,
  ReverseGeocodingResult result,
) {
  final userConfirmed = current == PhotoLocationSource.manual ||
      current == PhotoLocationSource.mapPoint ||
      current == PhotoLocationSource.geocoded;
  if (userConfirmed) return current!;
  if (result.isApproximate &&
      result.nearbyCityName?.trim().isNotEmpty == true) {
    return PhotoLocationSource.nearbyCity;
  }
  return PhotoLocationSource.reverseGeocoded;
}

String _nearbyCityLabel(String city, double? distanceKm) {
  final distance = distanceKm;
  if (distance == null || !distance.isFinite || distance < 0) {
    return '靠近$city';
  }
  final proximity = const NearbyLocationPolicy().displayLabel(city, distance);
  return '$proximity · 距离约 ${distance.round()} 公里';
}

String _photoSourceLabel(PhotoSource source) => switch (source) {
      PhotoSource.gallery => '系统相册',
      PhotoSource.camera => '应用内拍摄',
      PhotoSource.network => 'Web 示例',
      PhotoSource.localFile => '本地文件',
      PhotoSource.localFolder => '文件夹导入',
    };

String _precisionLabel(TimePrecision precision) => switch (precision) {
      TimePrecision.unknown => '不知道时间',
      TimePrecision.year => '只记得年份',
      TimePrecision.yearMonth => '记得年份和月份',
      TimePrecision.date => '记得具体日期',
      TimePrecision.exact => '记得完整时间',
    };

String _twoDigits(int value) => value.toString().padLeft(2, '0');
