import 'flexible_time.dart';
import 'location_metadata.dart';

/// 照片来源
enum PhotoSource {
  /// 系统相册导入
  gallery,

  /// 应用内拍摄
  camera,

  /// 网络
  network,

  /// 本地文件选择器导入
  localFile,

  /// 本地文件夹批量导入
  localFolder,
}

/// Whether the photo has a path this installation can render.
enum PhotoStorageState {
  available,

  /// The backup retained the record, but intentionally excluded its external
  /// Finder/Photos path and bytes because they are outside App storage.
  externalUnavailable,
}

/// 照片定位的来源。旧记录可能没有该字段，因此保持可空。
enum PhotoLocationSource {
  /// 系统相册提供的定位。
  systemAsset,

  /// 图片 EXIF 中读取的定位。
  exif,

  /// 用户从地点搜索候选中确认的定位。
  geocoded,

  /// 根据已有 GPS 逆地理编码补全的结构化地点。
  reverseGeocoded,

  /// 合法 GPS 没有精确行政区时，使用最近城市补充的近似地区。
  ///
  /// 该来源只描述地区匹配方式，不会把照片 GPS 改成城市坐标。
  nearbyCity,

  /// 用户手动输入的经纬度。
  manual,

  /// 用户在地图上确认的坐标。
  mapPoint,
}

/// 一张照片
class Photo {
  Photo({
    required this.id,
    required this.path,
    PhotoStorageState? storageState,
    this.lat,
    this.lng,
    this.takenAt,
    this.width,
    this.height,
    this.source = PhotoSource.gallery,
    this.footprintId,
    this.tripId,
    this.note,
    this.locationSource,
    this.assetId,
    this.sourcePath,
    this.originalFileName,
    this.fileSize,
    this.sourceModifiedAt,
    this.contentHash,
    this.importedAt,
    this.locationName,
    this.locationCity,
    this.locationRegion,
    this.locationCountry,
    this.locationAddress,
    this.locationCountryCode,
    this.locationAdministrativeArea,
    this.locationSubAdministrativeArea,
    this.locationDistrict,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    this.geocodingStatus = GeocodingStatus.notRequested,
    this.geocodedAt,
    this.geocodingProvider,
    this.coordinateSystem = CoordinateReferenceSystem.wgs84,
    TimePrecision? timePrecision,
    this.takenYear,
    this.takenMonth,
    this.takenDay,
  })  : storageState = storageState ??
            (path.trim().isEmpty
                ? PhotoStorageState.externalUnavailable
                : PhotoStorageState.available),
        nearbyCityName = locationSource == PhotoLocationSource.nearbyCity
            ? _cleanLocationValue(nearbyCityName)
            : null,
        nearbyCityDistanceKm = locationSource == PhotoLocationSource.nearbyCity
            ? _validNearbyDistance(nearbyCityDistanceKm)
            : null,
        timePrecision = timePrecision ??
            (takenAt == null ? TimePrecision.unknown : TimePrecision.exact);

  final String id;
  final String path;
  final PhotoStorageState storageState;
  final double? lat;
  final double? lng;
  final DateTime? takenAt;
  final int? width;
  final int? height;
  final PhotoSource source;
  final String? footprintId;
  final String? tripId;
  final String? note;
  final PhotoLocationSource? locationSource;
  final String? assetId;
  final String? sourcePath;
  final String? originalFileName;
  final int? fileSize;
  final DateTime? sourceModifiedAt;
  final String? contentHash;
  final DateTime? importedAt;
  final String? locationName;
  final String? locationCity;
  final String? locationRegion;
  final String? locationCountry;
  final String? locationAddress;
  final String? locationCountryCode;
  final String? locationAdministrativeArea;
  final String? locationSubAdministrativeArea;
  final String? locationDistrict;

  /// Nearest-city label used only for an approximate administrative match.
  final String? nearbyCityName;

  /// Great-circle distance from the original GPS to the nearby match.
  final double? nearbyCityDistanceKm;
  final GeocodingStatus geocodingStatus;
  final DateTime? geocodedAt;
  final String? geocodingProvider;
  final CoordinateReferenceSystem coordinateSystem;
  final TimePrecision timePrecision;
  final int? takenYear;
  final int? takenMonth;
  final int? takenDay;

  FlexibleTime get captureTime => FlexibleTime.fromStored(
        precision: timePrecision,
        year: takenYear ?? takenAt?.year,
        month: takenMonth ?? takenAt?.month,
        day: takenDay ?? takenAt?.day,
        exact: takenAt,
      );

  bool get hasGps {
    final latitude = lat;
    final longitude = lng;
    if (latitude == null || longitude == null) return false;
    if (latitude == 0 && longitude == 0) return false;
    return latitude.abs() <= 90 && longitude.abs() <= 180;
  }

  bool get isExternalUnavailable =>
      storageState == PhotoStorageState.externalUnavailable;

  Photo copyWith({
    String? path,
    PhotoStorageState? storageState,
    double? lat,
    double? lng,
    DateTime? takenAt,
    int? width,
    int? height,
    PhotoSource? source,
    String? footprintId,
    String? tripId,
    String? note,
    PhotoLocationSource? locationSource,
    String? assetId,
    String? sourcePath,
    String? originalFileName,
    int? fileSize,
    DateTime? sourceModifiedAt,
    String? contentHash,
    DateTime? importedAt,
    String? locationName,
    String? locationCity,
    String? locationRegion,
    String? locationCountry,
    String? locationAddress,
    String? locationCountryCode,
    String? locationAdministrativeArea,
    String? locationSubAdministrativeArea,
    String? locationDistrict,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    GeocodingStatus? geocodingStatus,
    DateTime? geocodedAt,
    String? geocodingProvider,
    CoordinateReferenceSystem? coordinateSystem,
    TimePrecision? timePrecision,
    int? takenYear,
    int? takenMonth,
    int? takenDay,
  }) {
    final nextTakenAt = takenAt ?? this.takenAt;
    final nextPrecision = timePrecision ??
        (takenAt == null ? this.timePrecision : TimePrecision.exact);
    final nextLocationSource = locationSource ?? this.locationSource;
    return Photo(
      id: id,
      path: path ?? this.path,
      storageState: storageState ?? this.storageState,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      takenAt: nextTakenAt,
      width: width ?? this.width,
      height: height ?? this.height,
      source: source ?? this.source,
      footprintId: footprintId ?? this.footprintId,
      tripId: tripId ?? this.tripId,
      note: note ?? this.note,
      locationSource: nextLocationSource,
      assetId: assetId ?? this.assetId,
      sourcePath: sourcePath ?? this.sourcePath,
      originalFileName: originalFileName ?? this.originalFileName,
      fileSize: fileSize ?? this.fileSize,
      sourceModifiedAt: sourceModifiedAt ?? this.sourceModifiedAt,
      contentHash: contentHash ?? this.contentHash,
      importedAt: importedAt ?? this.importedAt,
      locationName: locationName ?? this.locationName,
      locationCity: locationCity ?? this.locationCity,
      locationRegion: locationRegion ?? this.locationRegion,
      locationCountry: locationCountry ?? this.locationCountry,
      locationAddress: locationAddress ?? this.locationAddress,
      locationCountryCode: locationCountryCode ?? this.locationCountryCode,
      locationAdministrativeArea:
          locationAdministrativeArea ?? this.locationAdministrativeArea,
      locationSubAdministrativeArea:
          locationSubAdministrativeArea ?? this.locationSubAdministrativeArea,
      locationDistrict: locationDistrict ?? this.locationDistrict,
      nearbyCityName: nextLocationSource == PhotoLocationSource.nearbyCity
          ? nearbyCityName ?? this.nearbyCityName
          : null,
      nearbyCityDistanceKm: nextLocationSource == PhotoLocationSource.nearbyCity
          ? nearbyCityDistanceKm ?? this.nearbyCityDistanceKm
          : null,
      geocodingStatus: geocodingStatus ?? this.geocodingStatus,
      geocodedAt: geocodedAt ?? this.geocodedAt,
      geocodingProvider: geocodingProvider ?? this.geocodingProvider,
      coordinateSystem: coordinateSystem ?? this.coordinateSystem,
      timePrecision: nextPrecision,
      takenYear: takenAt?.year ?? takenYear ?? this.takenYear,
      takenMonth: takenAt?.month ?? takenMonth ?? this.takenMonth,
      takenDay: takenAt?.day ?? takenDay ?? this.takenDay,
    );
  }

  Photo withCaptureTime(FlexibleTime time) {
    return withEditedMetadata(
      lat: lat,
      lng: lng,
      locationSource: locationSource,
      locationName: locationName,
      locationCity: locationCity,
      locationRegion: locationRegion,
      locationCountry: locationCountry,
      locationAddress: locationAddress,
      locationCountryCode: locationCountryCode,
      locationAdministrativeArea: locationAdministrativeArea,
      locationSubAdministrativeArea: locationSubAdministrativeArea,
      locationDistrict: locationDistrict,
      nearbyCityName: nearbyCityName,
      nearbyCityDistanceKm: nearbyCityDistanceKm,
      geocodingStatus: geocodingStatus,
      geocodedAt: geocodedAt,
      geocodingProvider: geocodingProvider,
      coordinateSystem: coordinateSystem,
      captureTime: time,
    );
  }

  Photo withEditedMetadata({
    required double? lat,
    required double? lng,
    required PhotoLocationSource? locationSource,
    required String? locationName,
    required String? locationCity,
    required String? locationRegion,
    required String? locationCountry,
    String? locationAddress,
    String? locationCountryCode,
    String? locationAdministrativeArea,
    String? locationSubAdministrativeArea,
    String? locationDistrict,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    GeocodingStatus? geocodingStatus,
    DateTime? geocodedAt,
    String? geocodingProvider,
    CoordinateReferenceSystem? coordinateSystem,
    bool replaceExtendedLocationMetadata = false,
    required FlexibleTime captureTime,
  }) {
    return Photo(
      id: id,
      path: path,
      storageState: storageState,
      lat: lat,
      lng: lng,
      takenAt: captureTime.exact,
      width: width,
      height: height,
      source: source,
      footprintId: footprintId,
      tripId: tripId,
      note: note,
      locationSource: locationSource,
      assetId: assetId,
      sourcePath: sourcePath,
      originalFileName: originalFileName,
      fileSize: fileSize,
      sourceModifiedAt: sourceModifiedAt,
      contentHash: contentHash,
      importedAt: importedAt,
      locationName: locationName,
      locationCity: locationCity,
      locationRegion: locationRegion,
      locationCountry: locationCountry,
      locationAddress: replaceExtendedLocationMetadata
          ? locationAddress
          : locationAddress ?? this.locationAddress,
      locationCountryCode: replaceExtendedLocationMetadata
          ? locationCountryCode
          : locationCountryCode ?? this.locationCountryCode,
      locationAdministrativeArea: replaceExtendedLocationMetadata
          ? locationAdministrativeArea
          : locationAdministrativeArea ?? this.locationAdministrativeArea,
      locationSubAdministrativeArea: replaceExtendedLocationMetadata
          ? locationSubAdministrativeArea
          : locationSubAdministrativeArea ?? this.locationSubAdministrativeArea,
      locationDistrict: replaceExtendedLocationMetadata
          ? locationDistrict
          : locationDistrict ?? this.locationDistrict,
      nearbyCityName: locationSource == PhotoLocationSource.nearbyCity
          ? nearbyCityName ??
              (replaceExtendedLocationMetadata ? null : this.nearbyCityName)
          : null,
      nearbyCityDistanceKm: locationSource == PhotoLocationSource.nearbyCity
          ? nearbyCityDistanceKm ??
              (replaceExtendedLocationMetadata
                  ? null
                  : this.nearbyCityDistanceKm)
          : null,
      geocodingStatus: replaceExtendedLocationMetadata
          ? geocodingStatus ?? GeocodingStatus.notRequested
          : geocodingStatus ?? this.geocodingStatus,
      geocodedAt: replaceExtendedLocationMetadata
          ? geocodedAt
          : geocodedAt ?? this.geocodedAt,
      geocodingProvider: replaceExtendedLocationMetadata
          ? geocodingProvider
          : geocodingProvider ?? this.geocodingProvider,
      coordinateSystem: replaceExtendedLocationMetadata
          ? coordinateSystem ?? CoordinateReferenceSystem.wgs84
          : coordinateSystem ?? this.coordinateSystem,
      timePrecision: captureTime.precision,
      takenYear: captureTime.year,
      takenMonth: captureTime.month,
      takenDay: captureTime.day,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': isExternalUnavailable && path.isEmpty ? null : path,
        'storageState': storageState.name,
        'lat': lat,
        'lng': lng,
        'takenAt': takenAt?.toIso8601String(),
        'width': width,
        'height': height,
        'source': source.name,
        'footprintId': footprintId,
        'tripId': tripId,
        'note': note,
        'locationSource': locationSource?.name,
        'assetId': assetId,
        'sourcePath': sourcePath,
        'originalFileName': originalFileName,
        'fileSize': fileSize,
        'sourceModifiedAt': sourceModifiedAt?.toIso8601String(),
        'contentHash': contentHash,
        'importedAt': importedAt?.toIso8601String(),
        'locationName': locationName,
        'locationCity': locationCity,
        'locationRegion': locationRegion,
        'locationCountry': locationCountry,
        'locationAddress': locationAddress,
        'locationCountryCode': locationCountryCode,
        'locationAdministrativeArea': locationAdministrativeArea,
        'locationSubAdministrativeArea': locationSubAdministrativeArea,
        'locationDistrict': locationDistrict,
        'nearbyCityName': nearbyCityName,
        'nearbyCityDistanceKm': nearbyCityDistanceKm,
        'geocodingStatus': geocodingStatus.name,
        'geocodedAt': geocodedAt?.toIso8601String(),
        'geocodingProvider': geocodingProvider,
        'coordinateSystem': coordinateSystem.name,
        'timePrecision': timePrecision.name,
        'takenYear': takenYear,
        'takenMonth': takenMonth,
        'takenDay': takenDay,
      };

  factory Photo.fromJson(Map<String, dynamic> json) {
    final rawPath = json['path'];
    final path = rawPath is String ? rawPath : '';
    return Photo(
      id: json['id'] as String,
      path: path,
      storageState: _storageStateFromJson(json['storageState']) ??
          (path.trim().isEmpty
              ? PhotoStorageState.externalUnavailable
              : PhotoStorageState.available),
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
      takenAt: json['takenAt'] != null
          ? DateTime.parse(json['takenAt'] as String)
          : null,
      width: json['width'] as int?,
      height: json['height'] as int?,
      source: PhotoSource.values.firstWhere(
        (e) => e.name == json['source'],
        orElse: () => PhotoSource.gallery,
      ),
      footprintId: json['footprintId'] as String?,
      tripId: json['tripId'] as String?,
      note: json['note'] as String?,
      locationSource: _locationSourceFromJson(json['locationSource']),
      assetId: json['assetId'] as String?,
      sourcePath: json['sourcePath'] as String?,
      originalFileName: json['originalFileName'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt(),
      sourceModifiedAt: _dateTimeFromJson(json['sourceModifiedAt']),
      contentHash: json['contentHash'] as String?,
      importedAt: _dateTimeFromJson(json['importedAt']),
      locationName: json['locationName'] as String?,
      locationCity: json['locationCity'] as String?,
      locationRegion: json['locationRegion'] as String?,
      locationCountry: json['locationCountry'] as String?,
      locationAddress: json['locationAddress'] as String?,
      locationCountryCode: json['locationCountryCode'] as String?,
      locationAdministrativeArea: json['locationAdministrativeArea'] as String?,
      locationSubAdministrativeArea:
          json['locationSubAdministrativeArea'] as String?,
      locationDistrict: json['locationDistrict'] as String?,
      nearbyCityName: json['nearbyCityName'] as String?,
      nearbyCityDistanceKm: (json['nearbyCityDistanceKm'] as num?)?.toDouble(),
      geocodingStatus: geocodingStatusFromJson(json['geocodingStatus']),
      geocodedAt: _dateTimeFromJson(json['geocodedAt']),
      geocodingProvider: json['geocodingProvider'] as String?,
      coordinateSystem:
          coordinateReferenceSystemFromJson(json['coordinateSystem']),
      timePrecision: timePrecisionFromJson(json['timePrecision']),
      takenYear: (json['takenYear'] as num?)?.toInt(),
      takenMonth: (json['takenMonth'] as num?)?.toInt(),
      takenDay: (json['takenDay'] as num?)?.toInt(),
    );
  }

  static PhotoStorageState? _storageStateFromJson(Object? value) {
    if (value is! String) return null;
    for (final state in PhotoStorageState.values) {
      if (state.name == value) return state;
    }
    return null;
  }

  static PhotoLocationSource? _locationSourceFromJson(Object? value) {
    if (value is! String) return null;
    for (final source in PhotoLocationSource.values) {
      if (source.name == value) return source;
    }
    return null;
  }

  static DateTime? _dateTimeFromJson(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }
}

String? _cleanLocationValue(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

double? _validNearbyDistance(double? value) {
  return value != null && value.isFinite && value >= 0 ? value : null;
}
