import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/models/location_metadata.dart';
import 'coordinate_transform_service.dart';
import 'photon_geocoding_service.dart';
import 'place_search_service.dart';

/// Structured address returned for a WGS84 coordinate.
///
/// The model intentionally keeps the administrative levels separate. Callers
/// may render a single address, but grouping must not parse [address].
class ReverseGeocodingResult {
  const ReverseGeocodingResult({
    this.placeName,
    this.city,
    this.region,
    this.country,
    this.address,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.district,
    this.isApproximate = false,
    this.nearbyCityName,
    this.nearbyCityDistanceKm,
    this.provider = 'unknown',
    this.coordinateSystem = CoordinateReferenceSystem.wgs84,
  });

  final String? placeName;
  final String? city;

  /// Legacy region value retained for existing tests and adapters. New
  /// providers should populate [administrativeArea] and [district].
  final String? region;
  final String? country;
  final String? address;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? district;
  final bool isApproximate;
  final String? nearbyCityName;
  final double? nearbyCityDistanceKm;
  final String provider;
  final CoordinateReferenceSystem coordinateSystem;

  String? get effectiveAdministrativeArea =>
      _clean(administrativeArea) ?? _clean(region);

  bool get hasStructuredLocation =>
      _clean(country) != null ||
      _clean(effectiveAdministrativeArea) != null ||
      _clean(city) != null ||
      _clean(district) != null;

  factory ReverseGeocodingResult.fromChannelMap(Map<Object?, Object?> raw) {
    return ReverseGeocodingResult(
      placeName:
          _clean(raw['placeName'] as String?) ?? _clean(raw['name'] as String?),
      city: _clean(raw['city'] as String?),
      region: _clean(raw['administrativeArea'] as String?) ??
          _clean(raw['district'] as String?),
      country: _clean(raw['country'] as String?),
      address: _clean(raw['address'] as String?),
      countryCode: _clean(raw['countryCode'] as String?)?.toUpperCase(),
      administrativeArea: _clean(raw['administrativeArea'] as String?),
      subAdministrativeArea: _clean(raw['subAdministrativeArea'] as String?),
      district: _clean(raw['district'] as String?),
      isApproximate: raw['isApproximate'] == true,
      nearbyCityName: _clean(raw['nearbyCityName'] as String?),
      nearbyCityDistanceKm: (raw['nearbyCityDistanceKm'] as num?)?.toDouble(),
      provider: _clean(raw['provider'] as String?) ?? 'platform_geocoder',
      coordinateSystem: coordinateReferenceSystemFromJson(
        raw['coordinateSystem'],
      ),
    );
  }
}

/// Stable failure categories shared by native adapters, batch maintenance and
/// user-facing diagnostics.
///
/// Provider-specific error strings must never leak into the UI. In particular,
/// Apple reports an empty reverse-geocoding result as `kCLErrorDomain error 8`;
/// callers should receive [noResult] instead of that opaque message.
enum GeocodingFailureKind {
  invalidCoordinates,
  noResult,
  network,
  timeout,
  rateLimited,
  serviceUnavailable,
  networkPermissionMissing,
  permissionDenied,
  coordinateSystem,
  unsupported,
  cancelled,
  unknown,
}

extension GeocodingFailureKindPresentation on GeocodingFailureKind {
  String get stableCode => switch (this) {
        GeocodingFailureKind.invalidCoordinates => 'invalid_coordinates',
        GeocodingFailureKind.noResult => 'no_result',
        GeocodingFailureKind.network => 'network_unavailable',
        GeocodingFailureKind.timeout => 'timeout',
        GeocodingFailureKind.rateLimited => 'rate_limited',
        GeocodingFailureKind.serviceUnavailable => 'service_unavailable',
        GeocodingFailureKind.networkPermissionMissing =>
          'network_permission_missing',
        GeocodingFailureKind.permissionDenied => 'permission_denied',
        GeocodingFailureKind.coordinateSystem => 'coordinate_system',
        GeocodingFailureKind.unsupported => 'unsupported',
        GeocodingFailureKind.cancelled => 'cancelled',
        GeocodingFailureKind.unknown => 'unknown',
      };

  String get userMessage => switch (this) {
        GeocodingFailureKind.invalidCoordinates => 'GPS 数据无效，请手动补充地点',
        GeocodingFailureKind.noResult => '未找到该坐标对应的地区',
        GeocodingFailureKind.network => '网络连接失败，请检查网络后重试',
        GeocodingFailureKind.timeout => '地点服务请求超时，请稍后重试',
        GeocodingFailureKind.rateLimited => '请求过于频繁，请稍后重试',
        GeocodingFailureKind.serviceUnavailable => '地点服务暂时不可用，请稍后重试',
        GeocodingFailureKind.networkPermissionMissing =>
          'macOS App 缺少出站网络权限，请安装修复后的版本',
        GeocodingFailureKind.permissionDenied => 'macOS 地点服务权限不可用，请检查系统设置后重试',
        GeocodingFailureKind.coordinateSystem => '坐标系统无法识别，请手动确认坐标',
        GeocodingFailureKind.unsupported => '当前平台没有可用的地点识别服务',
        GeocodingFailureKind.cancelled => '地点识别请求已取消',
        GeocodingFailureKind.unknown => '地点识别失败，请稍后重试',
      };

  /// Automatic retries are restricted to transient provider failures. An empty
  /// result is still manually retryable later, but repeating it immediately is
  /// unlikely to produce a different answer and only increases rate pressure.
  bool get shouldRetryAutomatically => switch (this) {
        GeocodingFailureKind.network ||
        GeocodingFailureKind.timeout ||
        GeocodingFailureKind.rateLimited ||
        GeocodingFailureKind.serviceUnavailable =>
          true,
        _ => false,
      };

  bool get canRetryLater => switch (this) {
        GeocodingFailureKind.invalidCoordinates ||
        GeocodingFailureKind.coordinateSystem ||
        GeocodingFailureKind.networkPermissionMissing ||
        GeocodingFailureKind.unsupported =>
          false,
        _ => true,
      };
}

/// A provider failure that is safe to present as a retryable maintenance
/// result. GPS and existing metadata must remain untouched when this occurs.
class GeocodingServiceException implements Exception {
  const GeocodingServiceException(
    this.message, {
    this.retryable = true,
    this.code,
    this.kind = GeocodingFailureKind.unknown,
    this.providerCode,
    this.provider,
    this.providerDomain,
  });

  factory GeocodingServiceException.forKind(
    GeocodingFailureKind kind, {
    String? providerCode,
    String? provider,
    String? providerDomain,
  }) {
    return GeocodingServiceException(
      kind.userMessage,
      retryable: kind.canRetryLater,
      code: kind.stableCode,
      kind: kind,
      providerCode: providerCode,
      provider: provider,
      providerDomain: providerDomain,
    );
  }

  factory GeocodingServiceException.fromPlatformException(
    PlatformException error,
  ) {
    final kind = classifyGeocodingPlatformFailure(
      code: error.code,
      message: error.message,
      details: error.details,
    );
    final rawDetails = error.details;
    final details = rawDetails is Map
        ? rawDetails.map<String, Object?>(
            (key, value) => MapEntry(key.toString(), value),
          )
        : const <String, Object?>{};
    final provider = _diagnosticToken(details['provider']);
    final providerDomain = _diagnosticToken(details['domain']);
    // Native adapters expose the original provider error number separately
    // from the stable Flutter error code. Keep it for the expanded local
    // diagnostics, but never surface the provider's raw message.
    final nativeCode = _diagnosticToken(details['nativeCode']);
    return GeocodingServiceException.forKind(
      kind,
      providerCode: nativeCode ?? _diagnosticToken(error.code),
      provider: provider,
      providerDomain: providerDomain,
    );
  }

  final String message;
  final bool retryable;
  final String? code;
  final GeocodingFailureKind kind;

  /// Original provider code retained only for local diagnostics. UI and retry
  /// decisions must use [code] and [kind].
  final String? providerCode;
  final String? provider;
  final String? providerDomain;

  /// Safe, bounded provider diagnostics for the expanded maintenance view.
  /// The raw localized error message is deliberately excluded because it may
  /// contain implementation details that are neither stable nor user-safe.
  String? get providerDiagnostic {
    final parts = <String>[
      if (provider != null) 'provider=$provider',
      if (providerDomain != null) 'domain=$providerDomain',
      if (providerCode != null) 'nativeCode=$providerCode',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  String toString() => message;
}

/// Replaceable reverse-geocoding boundary.
///
/// Online implementations may send only the valid coordinate. They must not
/// receive photos, EXIF files, account data or the device IP from this API.
abstract interface class ReverseGeocodingService {
  bool get requiresNetwork;

  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  });
}

/// Uses the operating system's native geocoder. Apple platforms use
/// `CLGeocoder`; Android uses `Geocoder`. No API key is embedded in the app.
class PlatformReverseGeocodingService implements ReverseGeocodingService {
  const PlatformReverseGeocodingService({
    this.timeout = const Duration(seconds: 15),
  });

  static const _channel = MethodChannel('travel_mate/geocoding');
  // CLGeocoder cancels or throttles overlapping work, even when requests are
  // started by different page/service instances. A process-wide queue keeps
  // every native reverse request strictly serial. The queue waits for the
  // underlying MethodChannel future rather than only the caller timeout, so a
  // timed-out native invocation cannot overlap the next invocation.
  static Future<void> _platformQueueTail = Future<void>.value();
  final Duration timeout;

  static bool get isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
  }

  @override
  bool get requiresNetwork => true;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    if (!isSupported) return null;
    if (!const CoordinateTransformService().isValidCoordinate(lat, lng)) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.invalidCoordinates,
        provider: 'platform_geocoder',
      );
    }
    try {
      final raw = await _enqueuePlatformRequest(
        () async {
          final invocation = _channel.invokeMapMethod<Object?, Object?>(
            'reverseGeocode',
            <String, Object?>{'lat': lat, 'lng': lng},
          );
          // Apple runners own a dedicated CLGeocoder and enforce their own
          // 12-second terminal timeout. Waiting for that terminal callback is
          // what prevents a caller timeout from releasing this queue early and
          // allowing a later request to cancel/overlap it.
          if (defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.iOS) {
            return invocation;
          }
          return invocation.timeout(timeout);
        },
      );
      if (raw == null) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.noResult,
          providerCode: 'empty_result',
        );
      }
      return ReverseGeocodingResult.fromChannelMap(raw);
    } on MissingPluginException catch (error) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.unsupported,
        providerCode: error.runtimeType.toString(),
      );
    } on TimeoutException {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.timeout,
      );
    } on PlatformException catch (error) {
      throw GeocodingServiceException.fromPlatformException(error);
    }
  }

  static Future<T> _enqueuePlatformRequest<T>(Future<T> Function() action) {
    final previous = _platformQueueTail;
    final released = Completer<void>();
    _platformQueueTail = released.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        released.complete();
      }
    }();
  }
}

/// API-key-free structured fallback backed by Photon/OpenStreetMap.
///
/// Only the coordinate is sent. The public endpoint is replaceable or can be
/// disabled through the same dart-defines documented by
/// [PhotonGeocodingService]. It is deliberately unavailable on Web so the
/// existing Web fallback remains unchanged.
class PhotonReverseGeocodingService implements ReverseGeocodingService {
  const PhotonReverseGeocodingService({
    this.photon = const PhotonGeocodingService(),
  });

  final PhotonGeocodingService photon;

  bool get isAvailable => !kIsWeb && photon.isAvailable;

  @override
  bool get requiresNetwork => true;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    if (!isAvailable) return null;
    try {
      final result = await photon.reverse(lat, lng);
      if (result == null) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.noResult,
          provider: PhotonGeocodingService.providerId,
          providerCode: 'empty_result',
          providerDomain: 'Photon',
        );
      }
      return ReverseGeocodingResult(
        placeName: result.name,
        city: result.city,
        region: result.administrativeArea,
        country: result.country,
        address: result.address,
        countryCode: result.countryCode,
        administrativeArea: result.administrativeArea,
        subAdministrativeArea: result.subAdministrativeArea,
        district: result.district,
        provider: PhotonGeocodingService.providerId,
        coordinateSystem: CoordinateReferenceSystem.wgs84,
      );
    } on PlaceSearchServiceException catch (error) {
      final kind = _classifyPhotonFailure(error.code);
      throw GeocodingServiceException.forKind(
        kind,
        provider: PhotonGeocodingService.providerId,
        providerCode: error.code,
        providerDomain: 'Photon',
      );
    }
  }
}

/// Centralized thresholds for approximate, nearby-city classification.
///
/// They affect labels and candidate choice only. The persisted photo and
/// footprint coordinates always remain the original WGS84 GPS.
class NearbyLocationPolicy {
  const NearbyLocationPolicy({
    this.closeCityDistanceKm = 50,
    this.maximumCityDistanceKm = 150,
    this.preferCityWithinExtraKm = 25,
  });

  final double closeCityDistanceKm;
  final double maximumCityDistanceKm;
  final double preferCityWithinExtraKm;

  String cityGroupLabel(String cityName) => '$cityName附近';

  String displayLabel(String cityName, double distanceKm) =>
      distanceKm <= closeCityDistanceKm ? '靠近$cityName' : '$cityName附近区域';
}

class NearbyCityMatch {
  const NearbyCityMatch({
    required this.cityName,
    required this.distanceKm,
    required this.referenceLat,
    required this.referenceLng,
    required this.provider,
    this.country,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
  });

  final String cityName;
  final double distanceKm;
  final double referenceLat;
  final double referenceLng;
  final String provider;
  final String? country;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
}

abstract interface class NearbyCityService {
  bool get requiresNetwork;

  Future<NearbyCityMatch?> findNearbyCity({
    required double lat,
    required double lng,
  });
}

/// Uses Photon's documented radius + city-layer reverse query.
class PhotonNearbyCityService implements NearbyCityService {
  const PhotonNearbyCityService({
    this.photon = const PhotonGeocodingService(),
    this.policy = const NearbyLocationPolicy(),
  });

  final PhotonGeocodingService photon;
  final NearbyLocationPolicy policy;

  bool get isAvailable => !kIsWeb && photon.isAvailable;

  @override
  bool get requiresNetwork => true;

  @override
  Future<NearbyCityMatch?> findNearbyCity({
    required double lat,
    required double lng,
  }) async {
    if (!isAvailable) return null;
    try {
      final raw = await photon.nearbyCities(
        lat,
        lng,
        radiusKm: policy.maximumCityDistanceKm,
      );
      final matches = <({NearbyCityMatch match, int rank})>[];
      for (final item in raw) {
        final name = _clean(item.name);
        if (name == null) continue;
        final distance = distanceKm(lat, lng, item.lat, item.lng);
        if (distance > policy.maximumCityDistanceKm) continue;
        matches.add(
          (
            match: NearbyCityMatch(
              cityName: name,
              distanceKm: distance,
              referenceLat: item.lat,
              referenceLng: item.lng,
              provider: PhotonGeocodingService.providerId,
              country: item.country,
              countryCode: item.countryCode,
              administrativeArea: item.administrativeArea,
              subAdministrativeArea: item.subAdministrativeArea,
            ),
            rank: _populatedPlaceRank(item.poiType),
          ),
        );
      }
      if (matches.isEmpty) return null;
      matches.sort(
        (first, second) => first.match.distanceKm.compareTo(
          second.match.distanceKm,
        ),
      );
      final nearestDistance = matches.first.match.distanceKm;
      final preferred = matches
          .where(
            (entry) =>
                entry.rank == 0 &&
                entry.match.distanceKm <=
                    nearestDistance + policy.preferCityWithinExtraKm,
          )
          .toList()
        ..sort(
          (first, second) => first.match.distanceKm.compareTo(
            second.match.distanceKm,
          ),
        );
      return preferred.isNotEmpty ? preferred.first.match : matches.first.match;
    } on PlaceSearchServiceException catch (error) {
      throw GeocodingServiceException.forKind(
        _classifyPhotonFailure(error.code),
        provider: PhotonGeocodingService.providerId,
        providerCode: error.code,
        providerDomain: 'PhotonNearbyCity',
      );
    }
  }

  int _populatedPlaceRank(String? poiType) => switch (poiType?.toLowerCase()) {
        'city' => 0,
        'town' => 1,
        'village' || 'locality' => 2,
        'suburb' || 'district' => 3,
        _ => 4,
      };
}

/// Converts a successful-but-empty exact lookup into a neutral approximate
/// result, optionally enriched by the nearest city. Network/provider failures
/// remain failures and are never disguised as geographic approximation.
class ApproximateReverseGeocodingService implements ReverseGeocodingService {
  const ApproximateReverseGeocodingService({
    required this.exact,
    required this.nearbyCity,
    this.policy = const NearbyLocationPolicy(),
  });

  final ReverseGeocodingService exact;
  final NearbyCityService nearbyCity;
  final NearbyLocationPolicy policy;

  @override
  bool get requiresNetwork =>
      exact.requiresNetwork || nearbyCity.requiresNetwork;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    ReverseGeocodingResult? partial;
    try {
      partial = await exact.reverse(lat: lat, lng: lng);
      if (partial != null && _hasAdministrativeLocation(partial)) {
        return partial;
      }
    } on GeocodingServiceException catch (error) {
      if (error.kind != GeocodingFailureKind.noResult) rethrow;
    }

    NearbyCityMatch? match;
    try {
      match = await nearbyCity.findNearbyCity(lat: lat, lng: lng);
    } on GeocodingServiceException {
      // A country-only exact result is still a successful approximate region.
      // If no exact metadata exists, keep the provider failure actionable.
      if (partial == null || !partial.hasStructuredLocation) rethrow;
    }

    if (match != null) {
      return ReverseGeocodingResult(
        placeName: partial?.placeName,
        city: policy.cityGroupLabel(match.cityName),
        region: partial?.region ?? match.administrativeArea,
        country: partial?.country ?? match.country,
        address: partial?.address,
        countryCode: partial?.countryCode ?? match.countryCode,
        administrativeArea:
            partial?.administrativeArea ?? match.administrativeArea,
        subAdministrativeArea:
            partial?.subAdministrativeArea ?? match.subAdministrativeArea,
        district: partial?.district,
        isApproximate: true,
        nearbyCityName: match.cityName,
        nearbyCityDistanceKm: match.distanceKm,
        provider: '${match.provider}_nearby_city',
      );
    }

    return ReverseGeocodingResult(
      placeName: partial?.placeName,
      city: partial?.city,
      region: partial?.region,
      country: partial?.country,
      address: partial?.address,
      countryCode: partial?.countryCode,
      administrativeArea: partial?.administrativeArea,
      subAdministrativeArea: partial?.subAdministrativeArea,
      district: partial?.district,
      isApproximate: true,
      provider: partial?.provider ?? 'no_administrative_area',
    );
  }

  bool _hasAdministrativeLocation(ReverseGeocodingResult result) =>
      _clean(result.city) != null ||
      _clean(result.effectiveAdministrativeArea) != null ||
      _clean(result.subAdministrativeArea) != null ||
      _clean(result.district) != null;
}

/// Tries the native geocoder first and uses the open-data provider only when
/// the native service cannot produce a structured result.
///
/// Invalid coordinates and explicit cancellation are not forwarded. This
/// avoids unnecessary network traffic and preserves user intent.
class FallbackReverseGeocodingService implements ReverseGeocodingService {
  const FallbackReverseGeocodingService({
    required this.primary,
    required this.fallback,
  });

  final ReverseGeocodingService primary;
  final ReverseGeocodingService fallback;

  @override
  bool get requiresNetwork =>
      primary.requiresNetwork || fallback.requiresNetwork;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    if (!const CoordinateTransformService().isValidCoordinate(lat, lng)) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.invalidCoordinates,
      );
    }
    try {
      final result = await primary.reverse(lat: lat, lng: lng);
      if (result != null && result.hasStructuredLocation) return result;
    } on GeocodingServiceException catch (error) {
      if (!_shouldUseFallback(error.kind)) rethrow;
    }
    return fallback.reverse(lat: lat, lng: lng);
  }

  bool _shouldUseFallback(GeocodingFailureKind kind) => switch (kind) {
        GeocodingFailureKind.noResult ||
        GeocodingFailureKind.network ||
        GeocodingFailureKind.timeout ||
        GeocodingFailureKind.rateLimited ||
        GeocodingFailureKind.serviceUnavailable ||
        GeocodingFailureKind.permissionDenied ||
        GeocodingFailureKind.unsupported ||
        GeocodingFailureKind.unknown =>
          true,
        GeocodingFailureKind.invalidCoordinates ||
        GeocodingFailureKind.networkPermissionMissing ||
        GeocodingFailureKind.coordinateSystem ||
        GeocodingFailureKind.cancelled =>
          false,
      };
}

/// Explicit fallback for Web and platforms without a native implementation.
class UnavailableReverseGeocodingService implements ReverseGeocodingService {
  const UnavailableReverseGeocodingService();

  @override
  bool get requiresNetwork => false;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    return null;
  }
}

ReverseGeocodingService defaultReverseGeocodingService() {
  if (PlatformReverseGeocodingService.isSupported) {
    const photon = PhotonReverseGeocodingService();
    if (photon.isAvailable) {
      return const ApproximateReverseGeocodingService(
        exact: FallbackReverseGeocodingService(
          primary: PlatformReverseGeocodingService(),
          fallback: photon,
        ),
        nearbyCity: PhotonNearbyCityService(),
      );
    }
    return const PlatformReverseGeocodingService();
  }
  return const UnavailableReverseGeocodingService();
}

Future<ReverseGeocodingResult?> reverseGeocodeIfValid(
  ReverseGeocodingService service, {
  required double lat,
  required double lng,
}) {
  if (!const CoordinateTransformService().isValidCoordinate(lat, lng)) {
    return Future<ReverseGeocodingResult?>.value();
  }
  return service.reverse(lat: lat, lng: lng);
}

/// Maps both the new stable native codes and legacy provider messages.
///
/// Supporting legacy messages is important for already-built native runners:
/// older Apple adapters returned only `reverse_failed` plus a localized
/// `kCLErrorDomain error N` message.
GeocodingFailureKind classifyGeocodingPlatformFailure({
  required String code,
  String? message,
  Object? details,
}) {
  final normalizedCode = _normalizeErrorText(code);
  final detailMap = details is Map
      ? details.map<String, Object?>(
          (key, value) => MapEntry(key.toString(), value),
        )
      : const <String, Object?>{};
  final nativeDomain = _normalizeErrorText(
    detailMap['domain']?.toString() ?? '',
  );
  final nativeCode = int.tryParse(
    detailMap['nativeCode']?.toString() ?? '',
  );
  final haystack = _normalizeErrorText(
    '$code ${message ?? ''} ${details ?? ''}',
  );

  // Older native runners may still report a generic Flutter code while
  // supplying the original NSError details. Interpret the documented native
  // code without relying on a localized message.
  if (nativeDomain.contains('kclerrordomain')) {
    if (nativeCode == 1) return GeocodingFailureKind.permissionDenied;
    if (nativeCode == 2) return GeocodingFailureKind.network;
    if (nativeCode == 8) return GeocodingFailureKind.noResult;
    if (nativeCode == 10) return GeocodingFailureKind.cancelled;
  }
  if (nativeDomain.contains('nsurlerrordomain')) {
    if (nativeCode == -1001) return GeocodingFailureKind.timeout;
    if (const {-1003, -1004, -1005, -1006, -1009}.contains(nativeCode)) {
      return GeocodingFailureKind.network;
    }
  }

  if (_matchesAny(normalizedCode, const [
        'invalid_arguments',
        'invalid_coordinates',
        'coordinate_invalid',
      ]) ||
      haystack.contains('invalid coordinate')) {
    return GeocodingFailureKind.invalidCoordinates;
  }
  if (_matchesAny(normalizedCode, const [
        'no_result',
        'not_found',
        'geocode_found_no_result',
        'geocodefoundnoresult',
        'kcl_error_8',
      ]) ||
      haystack.contains('kclerrordomain error 8') ||
      haystack.contains('geocodefoundnoresult') ||
      haystack.contains('no placemark')) {
    return GeocodingFailureKind.noResult;
  }
  if (_matchesAny(normalizedCode, const [
        'timeout',
        'timed_out',
        'request_timeout',
      ]) ||
      haystack.contains('timed out') ||
      haystack.contains('timeout')) {
    return GeocodingFailureKind.timeout;
  }
  if (_matchesAny(normalizedCode, const [
        'rate_limited',
        'too_many_requests',
        'quota_exceeded',
      ]) ||
      haystack.contains('too many requests') ||
      haystack.contains('rate limit') ||
      haystack.contains('quota exceeded')) {
    return GeocodingFailureKind.rateLimited;
  }
  if (_matchesAny(normalizedCode, const [
        'network',
        'network_error',
        'network_unavailable',
        'not_connected',
        'kcl_error_2',
      ]) ||
      haystack.contains('kclerrordomain error 2') ||
      haystack.contains('network connection') ||
      haystack.contains('not connected') ||
      haystack.contains('internet connection')) {
    return GeocodingFailureKind.network;
  }
  if (_matchesAny(normalizedCode, const [
        'coordinate_system',
        'unsupported_coordinate_system',
        'crs_mismatch',
      ]) ||
      haystack.contains('coordinate system') ||
      haystack.contains('wgs84') && haystack.contains('gcj')) {
    return GeocodingFailureKind.coordinateSystem;
  }
  if (_matchesAny(normalizedCode, const [
        'cancelled',
        'canceled',
        'request_cancelled',
        'geocode_canceled',
        'kcl_error_10',
      ]) ||
      haystack.contains('kclerrordomain error 10')) {
    return GeocodingFailureKind.cancelled;
  }
  if (_matchesAny(normalizedCode, const [
        'network_permission_missing',
        'missing_network_entitlement',
      ]) ||
      haystack.contains('network entitlement')) {
    return GeocodingFailureKind.networkPermissionMissing;
  }
  if (_matchesAny(normalizedCode, const [
    'permission_denied',
    'location_permission_denied',
  ])) {
    return GeocodingFailureKind.permissionDenied;
  }
  if (_matchesAny(normalizedCode, const [
    'missing_plugin',
    'not_implemented',
    'unsupported',
  ])) {
    return GeocodingFailureKind.unsupported;
  }
  if (_matchesAny(normalizedCode, const [
        'unavailable',
        'service_unavailable',
        'temporarily_unavailable',
        'partial_result',
      ]) ||
      haystack.contains('temporarily unavailable') ||
      haystack.contains('service unavailable')) {
    return GeocodingFailureKind.serviceUnavailable;
  }
  return GeocodingFailureKind.unknown;
}

String _normalizeErrorText(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_');
}

bool _matchesAny(String value, List<String> candidates) {
  return candidates.any((candidate) => value == candidate);
}

GeocodingFailureKind _classifyPhotonFailure(String? code) {
  final normalized = _normalizeErrorText(code ?? '');
  if (normalized == 'invalid_coordinates') {
    return GeocodingFailureKind.invalidCoordinates;
  }
  if (normalized == 'no_result' || normalized == 'http_404') {
    return GeocodingFailureKind.noResult;
  }
  if (normalized == 'network_unavailable') {
    return GeocodingFailureKind.network;
  }
  if (normalized == 'timeout') return GeocodingFailureKind.timeout;
  if (normalized == 'rate_limited' || normalized == 'http_429') {
    return GeocodingFailureKind.rateLimited;
  }
  if (normalized == 'invalid_response' ||
      RegExp(r'^http_5\d\d$').hasMatch(normalized)) {
    return GeocodingFailureKind.serviceUnavailable;
  }
  return GeocodingFailureKind.unknown;
}

String? _clean(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

String? _diagnosticToken(Object? value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty) return null;
  final singleLine = text.replaceAll(RegExp(r'[\r\n\t]+'), ' ');
  return singleLine.length <= 96 ? singleLine : singleLine.substring(0, 96);
}
