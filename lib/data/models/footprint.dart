import 'flexible_time.dart';
import 'location_metadata.dart';
import 'photo.dart' show PhotoLocationSource;

/// 足迹类型
enum FootprintType {
  /// 景点
  attraction,

  /// 餐厅
  restaurant,

  /// 酒店
  hotel,

  /// 交通
  transport,

  /// 其他
  other,
}

/// 地图上的一个足迹点
class Footprint {
  Footprint({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.address,
    this.placeName,
    this.city,
    this.region,
    this.country,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.district,
    this.locationSource,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    this.geocodingStatus = GeocodingStatus.notRequested,
    this.geocodedAt,
    this.geocodingProvider,
    this.coordinateSystem = CoordinateReferenceSystem.wgs84,
    this.type = FootprintType.attraction,
    this.note,
    this.photoIds = const [],
    this.rating,
    this.visitedAt,
    this.tripId,
    this.createdAt,
    TimePrecision? timePrecision,
    this.visitedYear,
    this.visitedMonth,
    this.visitedDay,
  })  : nearbyCityName = locationSource == PhotoLocationSource.nearbyCity
            ? _cleanLocationValue(nearbyCityName)
            : null,
        nearbyCityDistanceKm = locationSource == PhotoLocationSource.nearbyCity
            ? _validNearbyDistance(nearbyCityDistanceKm)
            : null,
        timePrecision = timePrecision ??
            (visitedAt == null ? TimePrecision.unknown : TimePrecision.exact);

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? address;
  final String? placeName;
  final String? city;
  final String? region;
  final String? country;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? district;
  final PhotoLocationSource? locationSource;
  final String? nearbyCityName;
  final double? nearbyCityDistanceKm;
  final GeocodingStatus geocodingStatus;
  final DateTime? geocodedAt;
  final String? geocodingProvider;
  final CoordinateReferenceSystem coordinateSystem;
  final FootprintType type;
  final String? note;
  final List<String> photoIds;
  final double? rating;
  final DateTime? visitedAt;
  final String? tripId;
  final DateTime? createdAt;
  final TimePrecision timePrecision;
  final int? visitedYear;
  final int? visitedMonth;
  final int? visitedDay;

  FlexibleTime get visitTime => FlexibleTime.fromStored(
        precision: timePrecision,
        year: visitedYear ?? visitedAt?.year,
        month: visitedMonth ?? visitedAt?.month,
        day: visitedDay ?? visitedAt?.day,
        exact: visitedAt,
      );

  Footprint copyWith({
    String? name,
    double? lat,
    double? lng,
    String? address,
    String? placeName,
    String? city,
    String? region,
    String? country,
    String? countryCode,
    String? administrativeArea,
    String? subAdministrativeArea,
    String? district,
    PhotoLocationSource? locationSource,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    GeocodingStatus? geocodingStatus,
    DateTime? geocodedAt,
    String? geocodingProvider,
    CoordinateReferenceSystem? coordinateSystem,
    FootprintType? type,
    String? note,
    List<String>? photoIds,
    double? rating,
    DateTime? visitedAt,
    String? tripId,
    TimePrecision? timePrecision,
    int? visitedYear,
    int? visitedMonth,
    int? visitedDay,
  }) {
    final nextVisitedAt = visitedAt ?? this.visitedAt;
    final nextPrecision = timePrecision ??
        (visitedAt == null ? this.timePrecision : TimePrecision.exact);
    final nextLocationSource = locationSource ?? this.locationSource;
    return Footprint(
      id: id,
      name: name ?? this.name,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      address: address ?? this.address,
      placeName: placeName ?? this.placeName,
      city: city ?? this.city,
      region: region ?? this.region,
      country: country ?? this.country,
      countryCode: countryCode ?? this.countryCode,
      administrativeArea: administrativeArea ?? this.administrativeArea,
      subAdministrativeArea:
          subAdministrativeArea ?? this.subAdministrativeArea,
      district: district ?? this.district,
      locationSource: nextLocationSource,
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
      type: type ?? this.type,
      note: note ?? this.note,
      photoIds: photoIds ?? this.photoIds,
      rating: rating ?? this.rating,
      visitedAt: nextVisitedAt,
      tripId: tripId ?? this.tripId,
      createdAt: createdAt,
      timePrecision: nextPrecision,
      visitedYear: visitedAt?.year ?? visitedYear ?? this.visitedYear,
      visitedMonth: visitedAt?.month ?? visitedMonth ?? this.visitedMonth,
      visitedDay: visitedAt?.day ?? visitedDay ?? this.visitedDay,
    );
  }

  Footprint withVisitTime(FlexibleTime time) {
    return Footprint(
      id: id,
      name: name,
      lat: lat,
      lng: lng,
      address: address,
      placeName: placeName,
      city: city,
      region: region,
      country: country,
      countryCode: countryCode,
      administrativeArea: administrativeArea,
      subAdministrativeArea: subAdministrativeArea,
      district: district,
      locationSource: locationSource,
      nearbyCityName: nearbyCityName,
      nearbyCityDistanceKm: nearbyCityDistanceKm,
      geocodingStatus: geocodingStatus,
      geocodedAt: geocodedAt,
      geocodingProvider: geocodingProvider,
      coordinateSystem: coordinateSystem,
      type: type,
      note: note,
      photoIds: photoIds,
      rating: rating,
      visitedAt: time.exact,
      tripId: tripId,
      createdAt: createdAt,
      timePrecision: time.precision,
      visitedYear: time.year,
      visitedMonth: time.month,
      visitedDay: time.day,
    );
  }

  Footprint withPhotoMetadata({
    required double lat,
    required double lng,
    required String? locationName,
    required String? locationAddress,
    required String? city,
    required String? region,
    required String? country,
    required String? countryCode,
    required String? administrativeArea,
    required String? subAdministrativeArea,
    required String? district,
    required PhotoLocationSource? locationSource,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    required GeocodingStatus geocodingStatus,
    required DateTime? geocodedAt,
    required String? geocodingProvider,
    required CoordinateReferenceSystem coordinateSystem,
    required FlexibleTime visitTime,
  }) {
    return Footprint(
      id: id,
      name:
          locationName?.trim().isNotEmpty == true ? locationName!.trim() : name,
      lat: lat,
      lng: lng,
      address: locationAddress,
      placeName: locationName,
      city: city,
      region: region,
      country: country,
      countryCode: countryCode,
      administrativeArea: administrativeArea,
      subAdministrativeArea: subAdministrativeArea,
      district: district,
      locationSource: locationSource,
      nearbyCityName: nearbyCityName,
      nearbyCityDistanceKm: nearbyCityDistanceKm,
      geocodingStatus: geocodingStatus,
      geocodedAt: geocodedAt,
      geocodingProvider: geocodingProvider,
      coordinateSystem: coordinateSystem,
      type: type,
      note: note,
      photoIds: photoIds,
      rating: rating,
      visitedAt: visitTime.exact,
      tripId: tripId,
      createdAt: createdAt,
      timePrecision: visitTime.precision,
      visitedYear: visitTime.year,
      visitedMonth: visitTime.month,
      visitedDay: visitTime.day,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'address': address,
        'placeName': placeName,
        'city': city,
        'region': region,
        'country': country,
        'countryCode': countryCode,
        'administrativeArea': administrativeArea,
        'subAdministrativeArea': subAdministrativeArea,
        'district': district,
        'locationSource': locationSource?.name,
        'nearbyCityName': nearbyCityName,
        'nearbyCityDistanceKm': nearbyCityDistanceKm,
        'geocodingStatus': geocodingStatus.name,
        'geocodedAt': geocodedAt?.toIso8601String(),
        'geocodingProvider': geocodingProvider,
        'coordinateSystem': coordinateSystem.name,
        'type': type.name,
        'note': note,
        'photoIds': photoIds,
        'rating': rating,
        'visitedAt': visitedAt?.toIso8601String(),
        'tripId': tripId,
        'createdAt': createdAt?.toIso8601String(),
        'timePrecision': timePrecision.name,
        'visitedYear': visitedYear,
        'visitedMonth': visitedMonth,
        'visitedDay': visitedDay,
      };

  factory Footprint.fromJson(Map<String, dynamic> json) => Footprint(
        id: json['id'] as String,
        name: json['name'] as String,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        address: json['address'] as String?,
        placeName: json['placeName'] as String?,
        city: json['city'] as String?,
        region: json['region'] as String?,
        country: json['country'] as String?,
        countryCode: json['countryCode'] as String?,
        administrativeArea: json['administrativeArea'] as String?,
        subAdministrativeArea: json['subAdministrativeArea'] as String?,
        district: json['district'] as String?,
        locationSource: _locationSourceFromJson(json['locationSource']),
        nearbyCityName: json['nearbyCityName'] as String?,
        nearbyCityDistanceKm:
            (json['nearbyCityDistanceKm'] as num?)?.toDouble(),
        geocodingStatus: geocodingStatusFromJson(json['geocodingStatus']),
        geocodedAt: _dateTimeFromJson(json['geocodedAt']),
        geocodingProvider: json['geocodingProvider'] as String?,
        coordinateSystem:
            coordinateReferenceSystemFromJson(json['coordinateSystem']),
        type: FootprintType.values.firstWhere(
          (e) => e.name == json['type'],
          orElse: () => FootprintType.other,
        ),
        note: json['note'] as String?,
        photoIds: List<String>.from(json['photoIds'] as List? ?? []),
        rating: (json['rating'] as num?)?.toDouble(),
        visitedAt: json['visitedAt'] != null
            ? DateTime.parse(json['visitedAt'] as String)
            : null,
        tripId: json['tripId'] as String?,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String)
            : null,
        timePrecision: timePrecisionFromJson(json['timePrecision']),
        visitedYear: (json['visitedYear'] as num?)?.toInt(),
        visitedMonth: (json['visitedMonth'] as num?)?.toInt(),
        visitedDay: (json['visitedDay'] as num?)?.toInt(),
      );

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
