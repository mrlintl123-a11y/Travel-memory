import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../data/models/location_metadata.dart';
import 'place_search_service.dart';

typedef PhotonHttpGet = Future<http.Response> Function(
  Uri uri, {
  Map<String, String>? headers,
});

/// Structured Photon result shared by forward search and reverse geocoding.
///
/// Photon is backed by OpenStreetMap data. Travel Mate sends only the explicit
/// search text or the coordinate being resolved; no photo, EXIF blob, account
/// data, IP-derived location, or API key is sent by this service.
class PhotonGeocodingResult {
  const PhotonGeocodingResult({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.address,
    this.country,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.city,
    this.district,
    this.poiType,
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? address;
  final String? country;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? city;
  final String? district;
  final String? poiType;

  PlaceSearchResult toPlaceSearchResult({
    List<String> searchTerms = const [],
  }) {
    return PlaceSearchResult(
      id: id,
      name: name,
      lat: lat,
      lng: lng,
      address: address,
      country: country,
      countryCode: countryCode,
      administrativeArea: administrativeArea,
      subAdministrativeArea: subAdministrativeArea,
      city: city,
      district: district,
      region: administrativeArea,
      poiType: poiType,
      provider: PhotonGeocodingService.providerId,
      coordinateSystem: CoordinateReferenceSystem.wgs84,
      source: PlaceSearchResultSource.openStreetMapOnline,
      searchTerms: searchTerms,
    );
  }
}

/// API-key-free OpenStreetMap/Photon provider.
///
/// The public endpoint can be replaced for a self-hosted Photon instance:
///
/// ```text
/// --dart-define=TRAVEL_MATE_PHOTON_ENDPOINT=https://photon.example.com
/// ```
///
/// It can be disabled without a code change:
///
/// ```text
/// --dart-define=TRAVEL_MATE_PHOTON_ENABLED=false
/// ```
///
/// The endpoint is deliberately not a secret. No API key is embedded here.
class PhotonGeocodingService implements PlaceSearchService {
  const PhotonGeocodingService({
    this.endpoint = configuredEndpoint,
    this.enabled = configuredEnabled,
    this.limit = 12,
    this.timeout = const Duration(seconds: 12),
    this.httpGet,
  });

  static const providerId = 'photon_openstreetmap';
  static const configuredEndpoint = String.fromEnvironment(
    'TRAVEL_MATE_PHOTON_ENDPOINT',
    defaultValue: 'https://photon.komoot.io',
  );
  static const configuredEnabled = bool.fromEnvironment(
    'TRAVEL_MATE_PHOTON_ENABLED',
    defaultValue: true,
  );
  static final Map<String, _PhotonCacheEntry> _successCache = {};
  static const _successCacheTtl = Duration(minutes: 10);

  final String endpoint;
  final bool enabled;
  final int limit;
  final Duration timeout;
  final PhotonHttpGet? httpGet;

  bool get isAvailable => !kIsWeb && enabled && endpoint.trim().isNotEmpty;

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    final normalized = query.trim();
    if (normalized.isEmpty || !isAvailable) return const [];

    final proximity = options.proximity;
    final providerQuery = _providerQuery(normalized, options);
    final uri = _uri(
      'api',
      <String, String>{
        'q': providerQuery,
        'limit': limit.clamp(1, 50).toString(),
        // English produces stable country/state/city fields while query
        // expansion keeps localized user input searchable.
        'lang': 'en',
        if (proximity?.isValid ?? false) ...{
          'lat': proximity!.lat.toString(),
          'lon': proximity.lng.toString(),
          // Keep proximity as a ranking hint rather than a hard boundary.
          'location_bias_scale': '0.2',
        },
      },
    );
    final payload = await _requestJson(uri);
    return _parseFeatures(payload)
        // A provider query is not an alias of every returned candidate. Using
        // it as one would give unrelated results a false exact-name score.
        .map((item) => item.toPlaceSearchResult())
        .toList(growable: false);
  }

  /// Low-level structured reverse lookup used by the replaceable reverse
  /// geocoding abstraction. It does not depend on that abstraction, avoiding a
  /// service cycle and keeping Photon optional.
  Future<PhotonGeocodingResult?> reverse(double lat, double lng) async {
    if (!isAvailable) return null;
    if (!_validCoordinates(lat, lng)) {
      throw const PlaceSearchServiceException(
        '坐标无效，未发送地点识别请求',
        code: 'invalid_coordinates',
      );
    }
    final uri = _uri(
      'reverse',
      <String, String>{
        'lat': lat.toString(),
        'lon': lng.toString(),
        'lang': 'en',
      },
    );
    final payload = await _requestJson(uri);
    final candidates = _parseFeatures(payload);
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Finds nearby populated places without changing the original coordinate.
  ///
  /// Photon documents [radiusKm] in kilometres and supports filtering reverse
  /// results by the `city` layer. Callers must still calculate and display the
  /// distance from the original GPS so the result is never presented as an
  /// exact shooting location.
  Future<List<PhotonGeocodingResult>> nearbyCities(
    double lat,
    double lng, {
    double radiusKm = 150,
    int resultLimit = 12,
  }) async {
    if (!isAvailable) return const [];
    if (!_validCoordinates(lat, lng)) {
      throw const PlaceSearchServiceException(
        '坐标无效，未发送最近城市查询',
        code: 'invalid_coordinates',
      );
    }
    final normalizedRadius = radiusKm.clamp(1, 5000).toString();
    final uri = _uri(
      'reverse',
      <String, String>{
        'lat': lat.toString(),
        'lon': lng.toString(),
        'radius': normalizedRadius,
        'limit': resultLimit.clamp(1, 50).toString(),
        'layer': 'city',
        'distance_sort': 'true',
        'lang': 'en',
      },
    );
    return _parseFeatures(await _requestJson(uri));
  }

  Future<Map<String, Object?>> _requestJson(Uri uri) async {
    final cacheKey = uri.toString();
    if (httpGet == null) {
      final cached = _successCache[cacheKey];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.payload;
      }
      if (cached != null) _successCache.remove(cacheKey);
    }
    try {
      final response = await (httpGet ?? http.get)(
        uri,
        headers: const {
          'Accept': 'application/geo+json, application/json',
          'Accept-Language': 'en',
          'User-Agent': 'TravelMate/0.1.1',
        },
      ).timeout(timeout);
      if (response.statusCode == 429) {
        throw const PlaceSearchServiceException(
          '开放地点服务请求过多，请稍后重试',
          code: 'rate_limited',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PlaceSearchServiceException(
          '开放地点服务暂时不可用（HTTP ${response.statusCode}）',
          code: 'http_${response.statusCode}',
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) {
        throw const PlaceSearchServiceException(
          '开放地点服务返回了无法识别的数据',
          code: 'invalid_response',
        );
      }
      final payload = Map<String, Object?>.from(decoded);
      if (httpGet == null) {
        _successCache[cacheKey] = _PhotonCacheEntry(
          payload: payload,
          expiresAt: DateTime.now().add(_successCacheTtl),
        );
      }
      return payload;
    } on TimeoutException {
      throw const PlaceSearchServiceException(
        '开放地点搜索请求超时',
        code: 'timeout',
      );
    } on http.ClientException {
      throw const PlaceSearchServiceException(
        '无法连接开放地点服务，请检查网络',
        code: 'network_unavailable',
      );
    } on FormatException {
      throw const PlaceSearchServiceException(
        '开放地点服务返回了无法识别的数据',
        code: 'invalid_response',
      );
    }
  }

  List<PhotonGeocodingResult> _parseFeatures(Map<String, Object?> payload) {
    final rawFeatures = payload['features'];
    if (rawFeatures is! List) return const [];
    final results = <PhotonGeocodingResult>[];
    for (final rawFeature in rawFeatures) {
      if (rawFeature is! Map) continue;
      final feature = Map<String, Object?>.from(rawFeature);
      final rawProperties = feature['properties'];
      final rawGeometry = feature['geometry'];
      if (rawProperties is! Map || rawGeometry is! Map) continue;
      final properties = Map<String, Object?>.from(rawProperties);
      final geometry = Map<String, Object?>.from(rawGeometry);
      final coordinates = geometry['coordinates'];
      if (coordinates is! List || coordinates.length < 2) continue;
      final lng = (coordinates[0] as num?)?.toDouble();
      final lat = (coordinates[1] as num?)?.toDouble();
      if (lat == null || lng == null || !_validCoordinates(lat, lng)) continue;

      final country = _string(properties['country']);
      final state = _string(properties['state']);
      final county = _string(properties['county']);
      final city = _string(properties['city']) ??
          _string(properties['locality']) ??
          _string(properties['town']) ??
          _string(properties['village']);
      final district = _string(properties['district']);
      final street = _string(properties['street']);
      final houseNumber = _string(properties['housenumber']);
      final postcode = _string(properties['postcode']);
      final name = _string(properties['name']) ??
          street ??
          district ??
          city ??
          state ??
          country ??
          '地点';
      final osmType = _string(properties['osm_type']) ?? 'feature';
      final osmId = _string(properties['osm_id']) ?? '$lat,$lng';
      final addressParts = <String>[
        if (street != null)
          [if (houseNumber != null) houseNumber, street].join(' '),
        if (district != null && district != name) district,
        if (city != null && city != district && city != name) city,
        if (state != null && state != city && state != name) state,
        if (postcode != null) postcode,
        if (country != null && country != name) country,
      ];
      results.add(
        PhotonGeocodingResult(
          id: 'photon:$osmType:$osmId',
          name: name,
          lat: lat,
          lng: lng,
          address: addressParts.isEmpty ? null : addressParts.join(', '),
          country: country,
          countryCode: _string(properties['countrycode'])?.toUpperCase(),
          administrativeArea: state,
          subAdministrativeArea: county,
          city: city,
          district: district,
          poiType:
              _string(properties['osm_value']) ?? _string(properties['type']),
        ),
      );
    }
    return results;
  }

  Uri _uri(String operation, Map<String, String> query) {
    final configured = endpoint.trim();
    final parsed = Uri.parse(configured);
    var basePath = parsed.path.replaceFirst(RegExp(r'/(api|reverse)/?$'), '');
    basePath = basePath.replaceFirst(RegExp(r'/$'), '');
    return parsed.replace(
      path: '$basePath/$operation',
      queryParameters: query,
      fragment: '',
    );
  }

  String _providerQuery(String query, PlaceSearchOptions options) {
    final country = options.preferredCountryName ??
        switch (options.preferredCountryCode) {
          'CN' => 'China',
          'JP' => 'Japan',
          'AU' => 'Australia',
          'US' => 'United States',
          _ => null,
        };
    final additions = <String>[
      if (_string(options.cityHint) case final city?) city,
      if (_string(country) case final value?) value,
    ];
    if (additions.isEmpty) return query;
    final normalizedQuery = query.toLowerCase();
    final missing = additions.where(
      (value) => !normalizedQuery.contains(value.toLowerCase()),
    );
    return missing.isEmpty ? query : '$query, ${missing.join(', ')}';
  }
}

class _PhotonCacheEntry {
  const _PhotonCacheEntry({required this.payload, required this.expiresAt});

  final Map<String, Object?> payload;
  final DateTime expiresAt;
}

String? _string(Object? value) {
  final normalized = value?.toString().trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

bool _validCoordinates(double lat, double lng) {
  return lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180 &&
      !(lat == 0 && lng == 0);
}
