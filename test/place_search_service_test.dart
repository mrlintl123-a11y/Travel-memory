import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/place_search_service.dart';
import 'package:travel_mate/data/models/location_metadata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const service = LocalPlaceSearchService();

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('returns multiple explicit candidates with region and coordinates',
      () async {
    final results = await service.search('东京塔');

    expect(results.length, greaterThanOrEqualTo(2));
    expect(results.first.name, '东京塔');
    expect(results.first.city, '东京');
    expect(results.first.country, '日本');
    expect(results.first.lat, closeTo(35.658581, 0.000001));
    expect(results.first.lng, closeTo(139.745438, 0.000001));
  });

  test('supports Chinese and English aliases without an external API',
      () async {
    expect((await service.search('Sydney Opera House')).single.name, '悉尼歌剧院');
    expect((await service.search('香港中环')).first.name, '香港中环');
    expect(await service.search('不存在的地点'), isEmpty);
  });

  test('normalizes an explicitly GCJ-02 result to database WGS84', () {
    const result = PlaceSearchResult(
      id: 'forbidden-city-online',
      name: '故宫博物院',
      lat: 39.917748748,
      lng: 116.403399477,
      city: '北京市',
      administrativeArea: '北京市',
      district: '东城区',
      country: '中国',
      countryCode: 'CN',
      address: '北京市东城区景山前街4号',
      provider: 'test-online',
      coordinateSystem: CoordinateReferenceSystem.gcj02,
      source: PlaceSearchResultSource.platformOnline,
    );

    final normalized = result.normalizedForDatabase();

    expect(normalized.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(normalized.lat, closeTo(39.916345, 0.00001));
    expect(normalized.lng, closeTo(116.397155, 0.00001));
    expect(normalized.administrativeArea, '北京市');
    expect(normalized.district, '东城区');
    expect(normalized.provider, 'test-online');
    expect(normalized.source, PlaceSearchResultSource.platformOnline);
  });

  test('default service merges online candidates with finite offline fallback',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'online-yulong',
          name: '玉龙雪山',
          lat: 27.0983,
          lng: 100.175,
          city: '丽江市',
          administrativeArea: '云南省',
          country: '中国',
          source: PlaceSearchResultSource.platformOnline,
          provider: 'fake_online',
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: LocalPlaceSearchService(),
    );

    final results = await combined.search('玉龙雪山');

    expect(results, hasLength(1));
    expect(results.single.name, '玉龙雪山');
    expect(results.single.source, PlaceSearchResultSource.platformOnline);
    expect(results.single.provider, 'fake_online');
  });

  test('global is the default and does not add a China country constraint',
      () async {
    const options = PlaceSearchOptions();

    expect(options.scope, PlaceSearchScope.global);
    expect(options.preferredCountryCode, isNull);
    expect(options.preferredCountryName, isNull);
  });

  test('two-character localized country names are not mistaken for ISO codes',
      () {
    const options = PlaceSearchOptions(
      scope: PlaceSearchScope.other,
      otherCountryOrRegion: '英国',
    );

    expect(options.preferredCountryCode, isNull);
    expect(options.preferredCountryName, '英国');
  });

  test('proximity accepts only legal non-zero GPS coordinates', () {
    expect(PlaceSearchProximity.validOrNull(35.0, 139.0), isNotNull);
    expect(PlaceSearchProximity.validOrNull(null, 139.0), isNull);
    expect(PlaceSearchProximity.validOrNull(0, 0), isNull);
    expect(PlaceSearchProximity.validOrNull(91, 139.0), isNull);
    expect(PlaceSearchProximity.validOrNull(double.nan, 139.0), isNull);
  });

  test('default service never exposes invalid provider coordinates', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'invalid-zero',
          name: 'Invalid',
          lat: 0,
          lng: 0,
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    expect(await combined.search('Invalid'), isEmpty);
  });

  test('selected country ranks the match without hiding other countries',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'central-cn',
          name: 'Central Park',
          lat: 31.2,
          lng: 121.4,
          city: '上海',
          country: '中国',
          countryCode: 'CN',
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'central-us',
          name: 'Central Park',
          lat: 40.7829,
          lng: -73.9654,
          city: 'New York',
          administrativeArea: 'New York',
          country: 'United States',
          countryCode: 'US',
          address: 'New York, NY 10024',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    final results = await combined.search(
      'Central Park',
      options: const PlaceSearchOptions(scope: PlaceSearchScope.unitedStates),
    );

    expect(results.first.id, 'central-us');
    expect(results.map((item) => item.id), contains('central-cn'));
  });

  test('existing GPS proximity ranks the nearby same-name candidate first',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'far',
          name: 'Museum',
          lat: 51.5074,
          lng: -0.1278,
          city: 'London',
          country: 'United Kingdom',
          countryCode: 'GB',
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'near',
          name: 'Museum',
          lat: -33.8687,
          lng: 151.2092,
          city: 'Sydney',
          country: 'Australia',
          countryCode: 'AU',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    final results = await combined.search(
      'Museum',
      options: const PlaceSearchOptions(
        proximity: PlaceSearchProximity(lat: -33.87, lng: 151.21),
      ),
    );

    expect(results.first.id, 'near');
  });

  test('free-form country names do not hide localized provider countries',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const service = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'london',
          name: 'Tower Bridge',
          lat: 51.5055,
          lng: -0.0754,
          city: 'London',
          country: 'United Kingdom',
          countryCode: 'GB',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: LocalPlaceSearchService(),
    );

    final results = await service.search(
      'Tower Bridge',
      options: const PlaceSearchOptions(
        scope: PlaceSearchScope.other,
        otherCountryOrRegion: '英国',
      ),
    );

    expect(results.map((item) => item.id), contains('london'));
  });

  test('name match wins first and completeness resolves equal names', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'exact-sparse',
          name: 'Opera House',
          lat: -34,
          lng: 151,
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'partial-complete',
          name: 'Sydney Opera House Precinct',
          lat: -33.85,
          lng: 151.21,
          city: 'Sydney',
          administrativeArea: 'New South Wales',
          country: 'Australia',
          address: 'Bennelong Point',
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'exact-complete',
          name: 'Opera House',
          lat: -33.8567,
          lng: 151.2153,
          city: 'Sydney',
          administrativeArea: 'New South Wales',
          country: 'Australia',
          address: 'Bennelong Point',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    final results = await combined.search('Opera House');

    expect(
      results.map((item) => item.id),
      ['exact-complete', 'exact-sparse', 'partial-complete'],
    );
  });

  test('other country supports a free-form country/region preference',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'paris-fr',
          name: 'Paris',
          lat: 48.8566,
          lng: 2.3522,
          country: 'France',
          countryCode: 'FR',
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'paris-us',
          name: 'Paris',
          lat: 33.6609,
          lng: -95.5555,
          country: 'United States',
          countryCode: 'US',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    final results = await combined.search(
      'Paris',
      options: const PlaceSearchOptions(
        scope: PlaceSearchScope.other,
        otherCountryOrRegion: 'FR',
      ),
    );

    expect(results.first.id, 'paris-fr');
    expect(results.map((item) => item.id), contains('paris-us'));
  });

  test('city hint ranks matching city without excluding other cities',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'museum-melbourne',
          name: 'University Museum',
          lat: -37.8,
          lng: 144.96,
          city: 'Melbourne',
          country: 'Australia',
          countryCode: 'AU',
          source: PlaceSearchResultSource.platformOnline,
        ),
        PlaceSearchResult(
          id: 'museum-sydney',
          name: 'University Museum',
          lat: -33.91,
          lng: 151.23,
          city: 'Sydney',
          country: 'Australia',
          countryCode: 'AU',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([]),
      offline: _FakePlaceSearchService([]),
    );

    final results = await combined.search(
      'University Museum',
      options: const PlaceSearchOptions(cityHint: 'Sydney'),
    );

    expect(results.first.id, 'museum-sydney');
    expect(results.map((item) => item.id), contains('museum-melbourne'));
  });

  test('injected aliases expand centrally without embedding coordinates',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final provider = _CapturingQueriesPlaceSearchService();
    final combined = DefaultPlaceSearchService(
      online: provider,
      openDataOnline: const _FakePlaceSearchService([]),
      offline: const _FakePlaceSearchService([]),
      aliasCatalog: const PlaceSearchAliasCatalog(
        groups: [
          PlaceSearchAliasGroup(
            canonicalName: 'Example Coastal University',
            alternateNames: ['ECU', '示例海岸大学'],
          ),
        ],
      ),
    );

    for (final query in const ['ECU', 'Example Coastal University', '示例海岸大学']) {
      provider.queries.clear();
      await combined.search(query);
      expect(provider.queries, contains('Example Coastal University'));
      expect(provider.queries.length, lessThanOrEqualTo(2));
    }
  });

  test('country preference ranks a generic alias match without hiding peers',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const combined = DefaultPlaceSearchService(
      online: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'china-same-name',
          name: '示例海岸大学',
          lat: 22.54,
          lng: 114.05,
          city: '深圳',
          administrativeArea: '广东省',
          country: '中国',
          countryCode: 'CN',
          address: '深圳市某创新园区',
          poiType: 'commercial',
          source: PlaceSearchResultSource.platformOnline,
        ),
      ]),
      openDataOnline: _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'example-australia',
          name: 'Example Coastal University',
          lat: -33.9,
          lng: 151.2,
          city: 'Sydney',
          administrativeArea: 'New South Wales',
          country: 'Australia',
          countryCode: 'AU',
          address: 'Example Road, Sydney NSW, Australia',
          poiType: 'university',
          source: PlaceSearchResultSource.openStreetMapOnline,
          provider: 'photon_openstreetmap',
        ),
      ]),
      offline: _FakePlaceSearchService([]),
      aliasCatalog: PlaceSearchAliasCatalog(
        groups: [
          PlaceSearchAliasGroup(
            canonicalName: 'Example Coastal University',
            alternateNames: ['ECU', '示例海岸大学'],
          ),
        ],
      ),
    );

    for (final query in const ['ECU', 'Example Coastal University', '示例海岸大学']) {
      final results = await combined.search(
        query,
        options: const PlaceSearchOptions(
          scope: PlaceSearchScope.australia,
        ),
      );
      expect(results.first.id, 'example-australia', reason: query);
      expect(results.first.countryCode, 'AU', reason: query);
      expect(results.map((item) => item.id), contains('china-same-name'));
    }
  });

  test('one online provider failure does not hide the other provider result',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final combined = DefaultPlaceSearchService(
      online: _ThrowingPlaceSearchService(),
      openDataOnline: const _FakePlaceSearchService([
        PlaceSearchResult(
          id: 'provider-success',
          name: 'Example University',
          lat: -33.9,
          lng: 151.2,
          city: 'Sydney',
          country: 'Australia',
          countryCode: 'AU',
          source: PlaceSearchResultSource.openStreetMapOnline,
        ),
      ]),
      offline: const _FakePlaceSearchService([]),
    );

    final results = await combined.search('Example University');

    expect(results.single.id, 'provider-success');
  });

  test('platform search forwards scope, country and GPS hint to the adapter',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? captured;
    messenger.setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      (call) async {
        captured = call;
        return <Object?>[];
      },
    );

    await const PlatformPlaceSearchService().search(
      'Central Park',
      options: const PlaceSearchOptions(
        scope: PlaceSearchScope.unitedStates,
        proximity: PlaceSearchProximity(lat: 40.78, lng: -73.96),
      ),
    );

    expect(captured?.method, 'searchPlaces');
    expect(captured?.arguments, containsPair('scope', 'unitedStates'));
    expect(captured?.arguments, containsPair('countryCode', 'US'));
    expect(captured?.arguments, containsPair('countryName', 'United States'));
    expect(captured?.arguments, containsPair('nearLat', 40.78));
    expect(captured?.arguments, containsPair('nearLng', -73.96));
    expect(
      captured?.arguments,
      containsPair('query', 'Central Park, United States'),
    );

    messenger.setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      null,
    );
  });

  test('global platform proximity performs a supplemental unbounded pass',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      (call) async {
        calls.add(call);
        return <Object?>[];
      },
    );

    await const PlatformPlaceSearchService().search(
      'Example University',
      options: const PlaceSearchOptions(
        proximity: PlaceSearchProximity(lat: 31.2, lng: 121.4),
      ),
    );

    expect(calls, hasLength(2));
    expect(calls.first.arguments, containsPair('nearLat', 31.2));
    expect(calls.last.arguments, isNot(contains('nearLat')));
    expect(calls.last.arguments, containsPair('scope', 'global'));

    messenger.setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      null,
    );
  });

  test('online failure is visible when finite offline directory has no result',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final combined = DefaultPlaceSearchService(
      online: _ThrowingPlaceSearchService(),
      openDataOnline: const _FakePlaceSearchService([]),
      offline: const LocalPlaceSearchService(),
    );

    expect(
      () => combined.search('离线目录没有的真实地点'),
      throwsA(isA<PlaceSearchServiceException>()),
    );
  });

  test('provider GCJ-02 result is normalized once to database WGS84', () {
    const result = PlaceSearchResult(
      id: 'forbidden-city-gcj',
      name: '故宫博物院',
      lat: 39.917751,
      lng: 116.403374,
      coordinateSystem: CoordinateReferenceSystem.gcj02,
      source: PlaceSearchResultSource.platformOnline,
    );

    final normalized = result.normalizedForDatabase();
    final normalizedAgain = normalized.normalizedForDatabase();

    expect(normalized.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(normalized.lat, closeTo(39.91635, 0.0001));
    expect(normalized.lng, closeTo(116.39713, 0.0001));
    expect(normalizedAgain.lat, normalized.lat);
    expect(normalizedAgain.lng, normalized.lng);
  });

  test('production search orchestration has no test-place special branch',
      () async {
    final productionSource = await File(
      'lib/core/services/place_search_service.dart',
    ).readAsString();

    expect(productionSource, isNot(contains('UNSW')));
    expect(productionSource, isNot(contains('University of New South Wales')));
    expect(productionSource, isNot(contains('新南威尔士大学')));
  });
}

class _FakePlaceSearchService implements PlaceSearchService {
  const _FakePlaceSearchService(this.results);

  final List<PlaceSearchResult> results;

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async =>
      results;
}

class _ThrowingPlaceSearchService implements PlaceSearchService {
  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) {
    throw PlatformException(code: 'network', message: 'network unavailable');
  }
}

class _CapturingQueriesPlaceSearchService implements PlaceSearchService {
  final queries = <String>[];

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    queries.add(query);
    return const [];
  }
}
