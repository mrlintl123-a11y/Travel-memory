import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/models/location_metadata.dart';
import 'coordinate_transform_service.dart';
import 'offline_place_directory.dart';
import 'photon_geocoding_service.dart';

enum PlaceSearchResultSource {
  platformOnline,
  openStreetMapOnline,
  offlineDirectory,
}

/// Geographic scope explicitly selected by the user.
///
/// [global] is deliberately the default. Travel Mate must not infer a China
/// bias from the UI language or from the user's current network location.
enum PlaceSearchScope {
  global,
  mainlandChina,
  japan,
  australia,
  unitedStates,
  other,
}

extension PlaceSearchScopeLabel on PlaceSearchScope {
  String get label => switch (this) {
        PlaceSearchScope.global => '全球',
        PlaceSearchScope.mainlandChina => '中国大陆',
        PlaceSearchScope.japan => '日本',
        PlaceSearchScope.australia => '澳大利亚',
        PlaceSearchScope.unitedStates => '美国',
        PlaceSearchScope.other => '其他国家 / 地区',
      };

  String? get countryCode => switch (this) {
        PlaceSearchScope.mainlandChina => 'CN',
        PlaceSearchScope.japan => 'JP',
        PlaceSearchScope.australia => 'AU',
        PlaceSearchScope.unitedStates => 'US',
        PlaceSearchScope.global || PlaceSearchScope.other => null,
      };

  String? get providerSearchTerm => switch (this) {
        PlaceSearchScope.mainlandChina => 'China',
        PlaceSearchScope.japan => 'Japan',
        PlaceSearchScope.australia => 'Australia',
        PlaceSearchScope.unitedStates => 'United States',
        PlaceSearchScope.global || PlaceSearchScope.other => null,
      };
}

class PlaceSearchProximity {
  const PlaceSearchProximity({required this.lat, required this.lng});

  static PlaceSearchProximity? validOrNull(double? lat, double? lng) {
    if (lat == null || lng == null || !_validCoordinates(lat, lng)) return null;
    return PlaceSearchProximity(lat: lat, lng: lng);
  }

  final double lat;
  final double lng;

  bool get isValid => _validCoordinates(lat, lng);
}

class PlaceSearchOptions {
  const PlaceSearchOptions({
    this.scope = PlaceSearchScope.global,
    this.proximity,
    this.otherCountryOrRegion,
    this.cityHint,
  });

  final PlaceSearchScope scope;

  /// Existing photo GPS or an explicit map center. It is never inferred from
  /// IP address and is used only to rank candidates returned by the provider.
  final PlaceSearchProximity? proximity;

  /// Free-form country/region hint when [scope] is [PlaceSearchScope.other].
  final String? otherCountryOrRegion;

  /// Optional city preference. Like [proximity], this affects ranking and the
  /// provider query but never acts as an exclusion boundary.
  final String? cityHint;

  String? get preferredCountryCode {
    final preset = scope.countryCode;
    if (preset != null) return preset;
    if (scope != PlaceSearchScope.other) return null;
    final custom = _clean(otherCountryOrRegion);
    return custom != null && RegExp(r'^[A-Za-z]{2}$').hasMatch(custom)
        ? custom.toUpperCase()
        : null;
  }

  String? get preferredCountryName {
    final preset = scope.providerSearchTerm;
    if (preset != null) return preset;
    if (scope != PlaceSearchScope.other) return null;
    final custom = _clean(otherCountryOrRegion);
    if (custom == null || preferredCountryCode != null) return null;
    return custom;
  }

  bool get hasCountryPreference =>
      preferredCountryCode != null || preferredCountryName != null;
}

extension PlaceSearchResultSourceLabel on PlaceSearchResultSource {
  String get label => switch (this) {
        PlaceSearchResultSource.platformOnline => '系统在线地点服务',
        PlaceSearchResultSource.openStreetMapOnline =>
          'Photon 全球地点服务（OpenStreetMap）',
        PlaceSearchResultSource.offlineDirectory => '离线有限目录',
      };
}

class PlaceSearchResult {
  const PlaceSearchResult({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.city,
    this.region,
    this.country,
    this.address,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.district,
    this.poiType,
    this.provider = 'travel_mate_offline',
    this.coordinateSystem = CoordinateReferenceSystem.wgs84,
    this.source = PlaceSearchResultSource.offlineDirectory,
    this.searchTerms = const [],
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? city;

  /// Legacy compatibility field. New data should use [administrativeArea] and
  /// [district] separately.
  final String? region;
  final String? country;
  final String? address;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? district;
  final String? poiType;
  final String provider;
  final CoordinateReferenceSystem coordinateSystem;
  final PlaceSearchResultSource source;
  final List<String> searchTerms;

  String get providerLabel => switch (provider) {
        'apple_mapkit' => 'Apple 地图',
        'android_geocoder' => 'Android 系统地点服务',
        'photon_openstreetmap' => 'Photon · OpenStreetMap',
        'travel_mate_offline' => 'Travel Mate 离线目录',
        _ => source.label,
      };

  String? get attributionLabel => provider == 'photon_openstreetmap'
      ? '© OpenStreetMap contributors'
      : null;

  String get areaLabel {
    final parts = <String>[
      if (_clean(country) case final value?) value,
      if (_clean(administrativeArea ?? region) case final value?) value,
      if (_clean(city) case final value?) value,
      if (_clean(district) case final value?) value,
    ];
    return parts.toSet().join(' · ');
  }

  /// Normalizes a provider candidate to Travel Mate's persisted WGS84 standard.
  ///
  /// The caller still has to explicitly invoke this at the service/UI boundary;
  /// no coordinate source is guessed from numeric values.
  PlaceSearchResult normalizedForDatabase({
    CoordinateTransformService transformService =
        const CoordinateTransformService(),
  }) {
    final normalized = transformService.toDatabaseStandard(
      CoordinatePoint(
        lat: lat,
        lng: lng,
        referenceSystem: coordinateSystem,
      ),
    );
    if (normalized.lat == lat &&
        normalized.lng == lng &&
        coordinateSystem == databaseCoordinateReferenceSystem) {
      return this;
    }
    return PlaceSearchResult(
      id: id,
      name: name,
      lat: normalized.lat,
      lng: normalized.lng,
      city: city,
      region: region,
      country: country,
      address: address,
      countryCode: countryCode,
      administrativeArea: administrativeArea,
      subAdministrativeArea: subAdministrativeArea,
      district: district,
      poiType: poiType,
      provider: provider,
      coordinateSystem: databaseCoordinateReferenceSystem,
      source: source,
      searchTerms: searchTerms,
    );
  }

  factory PlaceSearchResult.fromChannelMap(Map<Object?, Object?> raw) {
    final lat = (raw['lat'] as num?)?.toDouble();
    final lng = (raw['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) {
      throw const FormatException('Place result is missing coordinates.');
    }
    final administrativeArea = _clean(raw['administrativeArea'] as String?);
    final district = _clean(raw['district'] as String?);
    return PlaceSearchResult(
      id: _clean(raw['id'] as String?) ?? '$lat,$lng',
      name: _clean(raw['name'] as String?) ??
          _clean(raw['city'] as String?) ??
          '地点',
      lat: lat,
      lng: lng,
      city: _clean(raw['city'] as String?),
      region: administrativeArea ?? district,
      country: _clean(raw['country'] as String?),
      address: _clean(raw['address'] as String?),
      countryCode: _clean(raw['countryCode'] as String?)?.toUpperCase(),
      administrativeArea: administrativeArea,
      subAdministrativeArea: _clean(raw['subAdministrativeArea'] as String?),
      district: district,
      poiType: _clean(raw['poiType'] as String?),
      provider: _clean(raw['provider'] as String?) ?? 'platform_geocoder',
      coordinateSystem: coordinateReferenceSystemFromJson(
        raw['coordinateSystem'],
      ),
      source: PlaceSearchResultSource.platformOnline,
    );
  }
}

/// A maintainable, coordinate-free group of alternate place names.
class PlaceSearchAliasGroup {
  const PlaceSearchAliasGroup({
    required this.canonicalName,
    this.alternateNames = const [],
  });

  final String canonicalName;
  final List<String> alternateNames;

  Iterable<String> get allNames => [canonicalName, ...alternateNames];
}

/// Optional alias catalog supplied by product data or a caller.
///
/// The production default is intentionally empty: Provider results determine
/// real locations, and tests inject their own name-only fixtures.
class PlaceSearchAliasCatalog {
  const PlaceSearchAliasCatalog({this.groups = const []});

  final List<PlaceSearchAliasGroup> groups;

  PlaceSearchAliasGroup? match(String query) {
    final normalized = PlaceSearchQueryExpansion._normalizeCompact(query);
    if (normalized.isEmpty) return null;
    for (final group in groups) {
      if (group.allNames.any(
        (name) =>
            PlaceSearchQueryExpansion._normalizeCompact(name) == normalized,
      )) {
        return group;
      }
    }
    return null;
  }
}

/// Centralized, provider-independent query expansion.
///
/// Alias groups contain names only, never coordinates. This keeps localized
/// UI text independent from provider coverage and avoids one-off page hacks.
class PlaceSearchQueryExpansion {
  const PlaceSearchQueryExpansion._();

  static List<String> expand(
    String query, {
    PlaceSearchAliasCatalog catalog = const PlaceSearchAliasCatalog(),
  }) {
    final original = query.trim();
    if (original.isEmpty) return const [];
    final group = catalog.match(original);
    if (group != null) return _unique([original, ...group.allNames]);
    return [original];
  }

  static String canonical(
    String query, {
    PlaceSearchAliasCatalog catalog = const PlaceSearchAliasCatalog(),
  }) {
    final original = query.trim();
    if (original.isEmpty) return original;
    return catalog.match(original)?.canonicalName ?? original;
  }

  static List<String> _unique(List<String> values) {
    final seen = <String>{};
    return [
      for (final value in values)
        if (seen.add(_normalizeCompact(value))) value,
    ];
  }

  static String _normalizeCompact(String value) => _normalizeForMatching(
        value,
      ).replaceAll(' ', '');
}

/// 可替换的地点检索边界。在线、离线或自托管实现都只需实现该接口。
abstract interface class PlaceSearchService {
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  });
}

class PlaceSearchServiceException implements Exception {
  const PlaceSearchServiceException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

class PlatformPlaceSearchService implements PlaceSearchService {
  const PlatformPlaceSearchService({this.limit = 8});

  static const _channel = MethodChannel('travel_mate/geocoding');
  final int limit;

  static bool get isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
  }

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    final normalized = query.trim();
    if (normalized.isEmpty || !isSupported) return const [];
    final providerQuery = _providerQuery(normalized, options);
    final proximity = options.proximity;
    final commonArguments = <String, Object?>{
      'query': providerQuery,
      'limit': limit,
      'scope': options.scope.name,
      if (options.preferredCountryCode case final value?) 'countryCode': value,
      if (options.preferredCountryName case final value?) 'countryName': value,
      if (_clean(options.cityHint) case final value?) 'cityHint': value,
    };
    final raw = <Object?>[
      ...await _invoke(<String, Object?>{
        ...commonArguments,
        if (proximity?.isValid ?? false) ...{
          'nearLat': proximity!.lat,
          'nearLng': proximity.lng,
        },
      }),
    ];

    // MapKit's region is only a hint, but it can still dominate sparse global
    // queries. Run a second global pass without a region so an existing photo
    // coordinate cannot hide a correct overseas candidate.
    if (options.scope == PlaceSearchScope.global &&
        (proximity?.isValid ?? false)) {
      try {
        raw.addAll(await _invoke(commonArguments));
      } on PlatformException {
        // Keep candidates from the proximity pass if this supplemental pass
        // fails. The additional Photon provider can still broaden the result.
      }
    }
    final results = <PlaceSearchResult>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        final providerResult = PlaceSearchResult.fromChannelMap(
          Map<Object?, Object?>.from(item),
        );
        if (!_validCoordinates(providerResult.lat, providerResult.lng)) {
          continue;
        }
        final result = providerResult.normalizedForDatabase();
        final key = '${result.lat.toStringAsFixed(5)}|'
            '${result.lng.toStringAsFixed(5)}|${result.name.toLowerCase()}';
        if (_validCoordinates(result.lat, result.lng) && seen.add(key)) {
          results.add(result);
        }
      } on FormatException {
        // Ignore malformed provider entries and keep the remaining candidates.
      }
    }
    return results;
  }

  Future<List<Object?>> _invoke(Map<String, Object?> arguments) async {
    return await _channel.invokeListMethod<Object?>(
          'searchPlaces',
          arguments,
        ) ??
        const [];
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
      if (country != null &&
          !_normalizeForMatching(query).contains(
            _normalizeForMatching(country),
          ))
        country,
      if (_clean(options.cityHint) case final city?)
        if (!_normalizeForMatching(query).contains(
          _normalizeForMatching(city),
        ))
          city,
    ];
    return additions.isEmpty ? query : '$query, ${additions.join(', ')}';
  }
}

/// Explicit global place search used by the app.
///
/// A user-triggered query merges native POI candidates (MKLocalSearch on
/// Apple platforms) with Photon/OpenStreetMap candidates. The finite offline
/// directory runs only when both online providers return no usable result.
/// Typing alone never performs network requests.
class DefaultPlaceSearchService implements PlaceSearchService {
  const DefaultPlaceSearchService({
    this.online = const PlatformPlaceSearchService(),
    this.openDataOnline = const PhotonGeocodingService(),
    this.offline = const LocalPlaceSearchService(),
    this.timeout = const Duration(seconds: 15),
    this.aliasCatalog = const PlaceSearchAliasCatalog(),
  });

  final PlaceSearchService online;
  final PlaceSearchService openDataOnline;
  final PlaceSearchService offline;
  final Duration timeout;
  final PlaceSearchAliasCatalog aliasCatalog;

  bool get onlineAvailable =>
      _providerEnabled(online) || _providerEnabled(openDataOnline);

  String get modeLabel {
    final platform = _providerEnabled(online);
    final photon = _providerEnabled(openDataOnline);
    if (platform && photon) {
      return '系统在线 POI + Photon 全球搜索（OpenStreetMap）；在线均无结果时才回退离线有限目录';
    }
    if (photon) {
      return 'Photon 全球搜索（OpenStreetMap）；无结果时回退离线有限目录';
    }
    if (platform) return '系统在线 POI 搜索；无结果时回退离线有限目录';
    return '离线有限目录；可继续手动输入经纬度';
  }

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    final expandedQueries = PlaceSearchQueryExpansion.expand(
      query,
      catalog: aliasCatalog,
    );
    if (expandedQueries.isEmpty) return const [];

    final outcomes = await Future.wait([
      if (_providerEnabled(online))
        _searchProvider(online, query, expandedQueries, options),
      if (_providerEnabled(openDataOnline))
        _searchProvider(openDataOnline, query, expandedQueries, options),
    ]);
    final failures = <PlaceSearchServiceException>[
      for (final outcome in outcomes) ...outcome.failures,
    ];
    var merged = _mergeCandidates([
      for (final outcome in outcomes) ...outcome.results,
    ]);

    // The offline directory intentionally does not appear alongside online
    // results: doing so made a ten-item catalog look like global coverage.
    if (merged.isEmpty) {
      final fallback = <PlaceSearchResult>[];
      for (final expandedQuery in expandedQueries) {
        try {
          fallback.addAll(
            await offline
                .search(expandedQuery, options: options)
                .timeout(timeout),
          );
        } on Object {
          // A local fallback failure must not hide the original online error.
        }
      }
      merged = _mergeCandidates(fallback);
    }

    if (merged.isEmpty && failures.isNotEmpty) throw failures.first;
    return _rank(query, merged, options);
  }

  bool _providerEnabled(PlaceSearchService provider) {
    return switch (provider) {
      PlatformPlaceSearchService() => PlatformPlaceSearchService.isSupported,
      PhotonGeocodingService(:final isAvailable) => isAvailable,
      _ => true,
    };
  }

  Future<
      ({
        List<PlaceSearchResult> results,
        List<PlaceSearchServiceException> failures,
      })> _searchProvider(
    PlaceSearchService provider,
    String originalQuery,
    List<String> queries,
    PlaceSearchOptions options,
  ) async {
    final results = <PlaceSearchResult>[];
    final failures = <PlaceSearchServiceException>[];
    final plannedQueries = _providerQueries(
      provider,
      originalQuery,
      queries,
    );
    for (final query in plannedQueries) {
      try {
        final found =
            await provider.search(query, options: options).timeout(timeout);
        results.addAll(found);
        // The canonical alias is intentionally first for Photon. A useful
        // response makes further localized variants redundant and avoids
        // turning one user action into a burst against the public endpoint.
        if (provider is PhotonGeocodingService && found.isNotEmpty) break;
      } on PlaceSearchServiceException catch (error) {
        failures.add(error);
        break;
      } on MissingPluginException {
        failures.add(
          const PlaceSearchServiceException(
            '当前版本没有可用的系统地点搜索组件',
            code: 'missing_plugin',
          ),
        );
        break;
      } on PlatformException catch (error) {
        failures.add(
          PlaceSearchServiceException(
            _clean(error.message) ?? '系统在线地点搜索暂时不可用',
            code: error.code,
          ),
        );
        break;
      } on TimeoutException {
        failures.add(
          const PlaceSearchServiceException(
            '在线地点搜索超时，请检查网络后重试',
            code: 'timeout',
          ),
        );
        break;
      } on Object {
        failures.add(
          const PlaceSearchServiceException(
            '在线地点搜索暂时不可用',
            code: 'unknown',
          ),
        );
        break;
      }
    }
    return (results: results, failures: failures);
  }

  List<String> _providerQueries(
    PlaceSearchService provider,
    String originalQuery,
    List<String> expanded,
  ) {
    if (expanded.length <= 1) return expanded;
    final original = originalQuery.trim();
    final canonical = PlaceSearchQueryExpansion.canonical(
      original,
      catalog: aliasCatalog,
    );
    final ordered = provider is PhotonGeocodingService
        ? <String>[canonical, original]
        : <String>[original, canonical];
    final seen = <String>{};
    return [
      for (final query in ordered)
        if (seen.add(_normalizeForMatching(query))) query,
    ];
  }

  List<PlaceSearchResult> _mergeCandidates(
    Iterable<PlaceSearchResult> candidates,
  ) {
    final byCoordinate = <String, PlaceSearchResult>{};
    for (final candidate in candidates) {
      if (!_validCoordinates(candidate.lat, candidate.lng)) continue;
      final normalized = candidate.normalizedForDatabase();
      // Four decimals is roughly an 11 m cell at the equator. It collapses
      // localized names for the same POI without coalescing a whole campus.
      final key = '${normalized.lat.toStringAsFixed(4)}|'
          '${normalized.lng.toStringAsFixed(4)}';
      final existing = byCoordinate[key];
      if (existing == null ||
          _structuredCompleteness(normalized) >
              _structuredCompleteness(existing)) {
        byCoordinate[key] = normalized;
      }
    }
    return byCoordinate.values.toList(growable: false);
  }

  List<PlaceSearchResult> _rank(
    String query,
    List<PlaceSearchResult> candidates,
    PlaceSearchOptions options,
  ) {
    final queries = PlaceSearchQueryExpansion.expand(
      query,
      catalog: aliasCatalog,
    );
    final indexed = candidates.indexed.toList(growable: false);
    indexed.sort((first, second) {
      final scoreDifference = _scoreCandidate(second.$2, queries, options)
          .compareTo(_scoreCandidate(first.$2, queries, options));
      return scoreDifference != 0
          ? scoreDifference
          : first.$1.compareTo(second.$1);
    });
    return [for (final item in indexed) item.$2];
  }

  double _scoreCandidate(
    PlaceSearchResult candidate,
    List<String> queries,
    PlaceSearchOptions options,
  ) {
    var score = _nameMatchScore(candidate, queries);
    if (_matchesPreferredCountry(candidate, options)) score += 1400;

    final wantedCity = _normalizeForMatching(options.cityHint ?? '');
    if (wantedCity.isNotEmpty) {
      final candidateCity = _normalizeForMatching(candidate.city ?? '');
      final address = _normalizeForMatching(candidate.address ?? '');
      if (candidateCity.isNotEmpty && candidateCity == wantedCity) {
        score += 600;
      } else if (candidateCity.isNotEmpty &&
              (candidateCity.contains(wantedCity) ||
                  wantedCity.contains(candidateCity)) ||
          address.contains(wantedCity)) {
        score += 420;
      }
    }

    final proximity = options.proximity;
    if (proximity?.isValid ?? false) {
      final distance = distanceKm(
        proximity!.lat,
        proximity.lng,
        candidate.lat,
        candidate.lng,
      );
      // Distance resolves otherwise-similar candidates without overwhelming a
      // substantially better name match.
      score += 320 / (1 + distance / 20);
    }

    score += _structuredCompleteness(candidate) * 18;
    score += _structuredGeographyMatchScore(candidate, queries);
    if (_querySuggestsEducation(queries) &&
        _isEducationPoi(candidate.poiType)) {
      score += 180;
    }
    if (candidate.source == PlaceSearchResultSource.platformOnline) score += 6;
    if (candidate.source == PlaceSearchResultSource.openStreetMapOnline) {
      score += 5;
    }
    return score;
  }

  double _nameMatchScore(
    PlaceSearchResult candidate,
    List<String> queries,
  ) {
    final names = <String>[candidate.name, ...candidate.searchTerms]
        .map(_normalizeForMatching)
        .where((value) => value.isNotEmpty);
    var best = 0.0;
    for (final query in queries) {
      final needle = _normalizeForMatching(query);
      if (needle.isEmpty) continue;
      for (final name in names) {
        if (name == needle) {
          best = math.max(best, 1000);
        } else if (name.startsWith(needle) || needle.startsWith(name)) {
          best = math.max(best, 760);
        } else if (name.contains(needle) || needle.contains(name)) {
          best = math.max(best, 580);
        } else {
          final tokens = needle.split(' ').where((item) => item.isNotEmpty);
          final hits = tokens.where(name.contains).length;
          if (hits > 0) best = math.max(best, 260 + hits * 40);
        }
      }
    }
    return best;
  }

  bool _matchesPreferredCountry(
    PlaceSearchResult candidate,
    PlaceSearchOptions options,
  ) {
    final wantedCode = options.preferredCountryCode;
    final candidateCode = _clean(candidate.countryCode)?.toUpperCase();
    if (wantedCode != null && candidateCode != null) {
      return wantedCode == candidateCode;
    }
    final wantedName = _normalizeForMatching(
      [
        options.preferredCountryName,
        switch (wantedCode) {
          'CN' => '中国 china',
          'JP' => '日本 japan',
          'AU' => '澳大利亚 australia',
          'US' => '美国 united states usa',
          _ => null,
        },
      ].whereType<String>().join(' '),
    );
    final country = _normalizeForMatching(candidate.country ?? '');
    if (wantedName.isEmpty || country.isEmpty) return false;
    final aliases = wantedName.split(' ');
    return aliases.any(
      (alias) =>
          alias.length > 1 &&
          (country.contains(alias) || alias.contains(country)),
    );
  }

  double _structuredGeographyMatchScore(
    PlaceSearchResult candidate,
    List<String> queries,
  ) {
    final geography = _normalizeForMatching(
      <String>[
        candidate.country ?? '',
        candidate.administrativeArea ?? candidate.region ?? '',
        candidate.subAdministrativeArea ?? '',
        candidate.city ?? '',
        candidate.district ?? '',
        candidate.address ?? '',
      ].join(' '),
    );
    if (geography.isEmpty) return 0;
    final tokens = queries
        .expand((query) => _normalizeForMatching(query).split(' '))
        .where(
          (token) => token.length >= 3 && !_genericQueryTokens.contains(token),
        )
        .toSet();
    final hits = tokens.where(geography.contains).length;
    return math.min(hits * 45, 270).toDouble();
  }

  int _structuredCompleteness(PlaceSearchResult candidate) => <String?>[
        candidate.name,
        candidate.city,
        candidate.administrativeArea ?? candidate.region,
        candidate.country,
        candidate.address,
        candidate.poiType,
      ].where((value) => _clean(value) != null).length;

  bool _querySuggestsEducation(List<String> queries) {
    final normalized = _normalizeForMatching(queries.join(' '));
    return const ['university', 'college', 'campus', '大学', '学院']
        .any(normalized.contains);
  }

  bool _isEducationPoi(String? poiType) {
    final normalized = _normalizeForMatching(poiType ?? '');
    return const ['university', 'college', 'school'].any(normalized.contains);
  }
}

const _genericQueryTokens = <String>{
  'the',
  'and',
  'of',
  'university',
  'college',
  'campus',
  'school',
};

/// 不需要 API key、不会上传照片或 EXIF 的有限离线地点目录。
class LocalPlaceSearchService implements PlaceSearchService {
  const LocalPlaceSearchService();

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    return offlinePlaceDirectory.where((record) {
      final haystack = <String>[
        record.name,
        record.city ?? '',
        record.administrativeArea ?? record.region ?? '',
        record.district ?? '',
        record.country ?? '',
        record.address ?? '',
        ...record.searchTerms,
      ].join(' ').toLowerCase();
      return haystack.contains(normalized);
    }).map((record) {
      return PlaceSearchResult(
        id: record.id,
        name: record.name,
        lat: record.lat,
        lng: record.lng,
        city: record.city,
        region: record.region,
        country: record.country,
        address: record.address,
        countryCode: record.countryCode,
        administrativeArea: record.administrativeArea,
        subAdministrativeArea: record.subAdministrativeArea,
        district: record.district,
        poiType: record.poiType,
        provider: 'travel_mate_offline',
        source: PlaceSearchResultSource.offlineDirectory,
        searchTerms: record.searchTerms,
      );
    }).toList(growable: false);
  }
}

String? _clean(String? value) {
  final normalized = value?.trim();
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

String _normalizeForMatching(String value) => _foldCommonUnicodeWidth(value)
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Generic width folding for common full-width Latin letters, digits and
/// spaces. It is intentionally place-agnostic and contains no POI aliases.
String _foldCommonUnicodeWidth(String value) {
  return String.fromCharCodes(
    value.runes.map((codePoint) {
      if (codePoint == 0x3000) return 0x20;
      if (codePoint >= 0xFF01 && codePoint <= 0xFF5E) {
        return codePoint - 0xFEE0;
      }
      return codePoint;
    }),
  );
}

double distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const radiusKm = 6371.0088;
  final firstLat = lat1 * math.pi / 180;
  final secondLat = lat2 * math.pi / 180;
  final latitudeDelta = (lat2 - lat1) * math.pi / 180;
  final longitudeDelta = (lng2 - lng1) * math.pi / 180;
  final haversine = math.sin(latitudeDelta / 2) * math.sin(latitudeDelta / 2) +
      math.cos(firstLat) *
          math.cos(secondLat) *
          math.sin(longitudeDelta / 2) *
          math.sin(longitudeDelta / 2);
  return radiusKm *
      2 *
      math.atan2(math.sqrt(haversine), math.sqrt(1 - haversine));
}
