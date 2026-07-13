import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:travel_mate/core/services/photon_geocoding_service.dart';
import 'package:travel_mate/core/services/reverse_geocoding_service.dart';
import 'package:travel_mate/data/models/location_metadata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      null,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  test('default reverse geocoder is explicit, offline and unavailable',
      () async {
    const service = UnavailableReverseGeocodingService();

    expect(service.requiresNetwork, isFalse);
    expect(await service.reverse(lat: 35.6, lng: 139.7), isNull);
  });

  test('invalid and zero coordinates never reach a reverse geocoder', () async {
    final service = _FakeReverseGeocodingService();

    expect(
      await reverseGeocodeIfValid(service, lat: 0, lng: 0),
      isNull,
    );
    expect(
      await reverseGeocodeIfValid(service, lat: 91, lng: 0),
      isNull,
    );
    expect(service.calls, 0);
  });

  test('non-finite coordinates never reach a reverse geocoder', () async {
    final service = _FakeReverseGeocodingService();

    expect(
      await reverseGeocodeIfValid(service, lat: double.nan, lng: 116),
      isNull,
    );
    expect(
      await reverseGeocodeIfValid(service, lat: 39, lng: double.infinity),
      isNull,
    );
    expect(service.calls, 0);
  });

  test('valid coordinates can use a future injected implementation', () async {
    final service = _FakeReverseGeocodingService();

    final result = await reverseGeocodeIfValid(
      service,
      lat: 35.658581,
      lng: 139.745438,
    );

    expect(service.calls, 1);
    expect(result?.country, '日本');
    expect(result?.city, '东京');
  });

  test('platform result keeps structured administrative levels', () {
    final result = ReverseGeocodingResult.fromChannelMap({
      'placeName': '玉龙雪山',
      'address': '丽江市玉龙纳西族自治县',
      'country': '中国',
      'countryCode': 'cn',
      'administrativeArea': '云南省',
      'subAdministrativeArea': '丽江市',
      'city': '丽江市',
      'district': '玉龙纳西族自治县',
      'provider': 'test_provider',
      'coordinateSystem': 'wgs84',
    });

    expect(result.placeName, '玉龙雪山');
    expect(result.countryCode, 'CN');
    expect(result.administrativeArea, '云南省');
    expect(result.subAdministrativeArea, '丽江市');
    expect(result.district, '玉龙纳西族自治县');
    expect(result.provider, 'test_provider');
    expect(result.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(result.hasStructuredLocation, isTrue);
  });

  test('Apple kCLErrorDomain error 8 maps to stable no-result diagnosis', () {
    final error = GeocodingServiceException.fromPlatformException(
      PlatformException(
        code: 'reverse_failed',
        message:
            'The operation couldn’t be completed. (kCLErrorDomain error 8.)',
      ),
    );

    expect(error.kind, GeocodingFailureKind.noResult);
    expect(error.code, 'no_result');
    expect(error.message, '未找到该坐标对应的地区');
    expect(error.retryable, isTrue);
    expect(error.providerCode, 'reverse_failed');
    expect(error.kind.shouldRetryAutomatically, isFalse);
  });

  test('stable provider codes map to actionable Chinese failure reasons', () {
    final cases = <String, GeocodingFailureKind>{
      'network_unavailable': GeocodingFailureKind.network,
      'timeout': GeocodingFailureKind.timeout,
      'rate_limited': GeocodingFailureKind.rateLimited,
      'service_unavailable': GeocodingFailureKind.serviceUnavailable,
      'coordinate_system': GeocodingFailureKind.coordinateSystem,
      'invalid_coordinates': GeocodingFailureKind.invalidCoordinates,
      'network_permission_missing':
          GeocodingFailureKind.networkPermissionMissing,
    };

    for (final entry in cases.entries) {
      final error = GeocodingServiceException.fromPlatformException(
        PlatformException(code: entry.key),
      );
      expect(error.kind, entry.value, reason: entry.key);
      expect(error.code, entry.value.stableCode, reason: entry.key);
      expect(error.message, entry.value.userMessage, reason: entry.key);
    }
  });

  test('legacy Apple network error maps to retryable network failure', () {
    final error = GeocodingServiceException.fromPlatformException(
      PlatformException(
        code: 'reverse_failed',
        message:
            'The operation couldn’t be completed. (kCLErrorDomain error 2.)',
      ),
    );

    expect(error.kind, GeocodingFailureKind.network);
    expect(error.message, contains('网络连接失败'));
    expect(error.retryable, isTrue);
    expect(error.kind.shouldRetryAutomatically, isTrue);
  });

  test('platform details retain bounded provider diagnostics', () {
    final error = GeocodingServiceException.fromPlatformException(
      PlatformException(
        code: 'service_unavailable',
        details: const {
          'provider': 'apple_clgeocoder',
          'domain': 'kCLErrorDomain',
          'nativeCode': 8,
          'nativeMessage': 'provider localized message',
        },
      ),
    );

    expect(error.kind, GeocodingFailureKind.noResult);
    expect(error.provider, 'apple_clgeocoder');
    expect(error.providerDomain, 'kCLErrorDomain');
    expect(error.providerCode, '8');
    expect(
      error.providerDiagnostic,
      'provider=apple_clgeocoder · domain=kCLErrorDomain · nativeCode=8',
    );
  });

  test('platform reverse requests are process-wide serial', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final firstResponse = Completer<Map<Object?, Object?>>();
    final secondResponse = Completer<Map<Object?, Object?>>();
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      (call) {
        calls++;
        return calls == 1 ? firstResponse.future : secondResponse.future;
      },
    );
    const service = PlatformReverseGeocodingService();

    final first = service.reverse(lat: 35, lng: 139);
    final second = service.reverse(lat: -33, lng: 151);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);

    firstResponse.complete(_channelResult(country: 'Japan', city: 'Tokyo'));
    expect((await first)?.city, 'Tokyo');
    await Future<void>.delayed(Duration.zero);
    expect(calls, 2);

    secondResponse.complete(
      _channelResult(country: 'Australia', city: 'Sydney'),
    );
    expect((await second)?.city, 'Sydney');
  });

  test('direct platform zero coordinate never reaches MethodChannel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('travel_mate/geocoding'),
      (call) async {
        calls++;
        return _channelResult(country: 'Unexpected', city: 'Unexpected');
      },
    );

    expect(
      () => const PlatformReverseGeocodingService().reverse(lat: 0, lng: 0),
      throwsA(
        isA<GeocodingServiceException>().having(
          (error) => error.kind,
          'kind',
          GeocodingFailureKind.invalidCoordinates,
        ),
      ),
    );
    expect(calls, 0);
  });

  test('native no-result uses structured Photon fallback', () async {
    final primary = _ScriptedReverseGeocodingService((_, __) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.noResult,
        provider: 'apple_clgeocoder',
        providerCode: '8',
      );
    });
    final photon = PhotonReverseGeocodingService(
      photon: PhotonGeocodingService(
        httpGet: (uri, {headers}) async => _photonResponse(),
      ),
    );
    final service = FallbackReverseGeocodingService(
      primary: primary,
      fallback: photon,
    );

    final result = await service.reverse(lat: -33.9173, lng: 151.2313);

    expect(primary.calls, 1);
    expect(result?.provider, PhotonGeocodingService.providerId);
    expect(result?.country, 'Australia');
    expect(result?.administrativeArea, 'New South Wales');
    expect(result?.city, 'Sydney');
  });

  test('native success skips fallback and cancellation never falls through',
      () async {
    final fallback = _ScriptedReverseGeocodingService(
      (_, __) async => const ReverseGeocodingResult(country: 'Fallback'),
    );
    final successful = FallbackReverseGeocodingService(
      primary: _ScriptedReverseGeocodingService(
        (_, __) async => const ReverseGeocodingResult(
          country: 'Japan',
          city: 'Tokyo',
        ),
      ),
      fallback: fallback,
    );
    expect((await successful.reverse(lat: 35, lng: 139))?.city, 'Tokyo');
    expect(fallback.calls, 0);

    final cancelled = FallbackReverseGeocodingService(
      primary: _ScriptedReverseGeocodingService((_, __) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.cancelled,
        );
      }),
      fallback: fallback,
    );
    expect(
      () => cancelled.reverse(lat: 35, lng: 139),
      throwsA(
        isA<GeocodingServiceException>().having(
          (error) => error.kind,
          'kind',
          GeocodingFailureKind.cancelled,
        ),
      ),
    );
    expect(fallback.calls, 0);
  });

  test('Photon reverse classifies timeout and rate limit', () async {
    final limited = PhotonReverseGeocodingService(
      photon: PhotonGeocodingService(
        httpGet: (uri, {headers}) async => http.Response('', 429),
      ),
    );
    final slow = PhotonReverseGeocodingService(
      photon: PhotonGeocodingService(
        timeout: const Duration(milliseconds: 2),
        httpGet: (uri, {headers}) => Future<http.Response>.delayed(
          const Duration(seconds: 1),
          _photonResponse,
        ),
      ),
    );

    expect(
      () => limited.reverse(lat: -33.9, lng: 151.2),
      throwsA(
        isA<GeocodingServiceException>().having(
          (error) => error.kind,
          'kind',
          GeocodingFailureKind.rateLimited,
        ),
      ),
    );
    expect(
      () => slow.reverse(lat: -33.9, lng: 151.2),
      throwsA(
        isA<GeocodingServiceException>().having(
          (error) => error.kind,
          'kind',
          GeocodingFailureKind.timeout,
        ),
      ),
    );
  });

  test('no administrative result becomes a nearby-city approximation',
      () async {
    final exact = _ScriptedReverseGeocodingService((_, __) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.noResult,
        provider: 'apple_clgeocoder',
      );
    });
    final nearby = _FakeNearbyCityService(
      const NearbyCityMatch(
        cityName: 'Sydney',
        distanceKm: 10.9,
        referenceLat: -33.8688,
        referenceLng: 151.2093,
        provider: 'photon_openstreetmap',
        country: 'Australia',
        countryCode: 'AU',
        administrativeArea: 'New South Wales',
      ),
    );
    final service = ApproximateReverseGeocodingService(
      exact: exact,
      nearbyCity: nearby,
    );

    final result = await service.reverse(
      lat: -33.882758,
      lng: 151.325547,
    );

    expect(exact.calls, 1);
    expect(nearby.calls, 1);
    expect(result?.isApproximate, isTrue);
    expect(result?.nearbyCityName, 'Sydney');
    expect(result?.nearbyCityDistanceKm, 10.9);
    expect(result?.city, 'Sydney附近');
    expect(result?.country, 'Australia');
    expect(result?.administrativeArea, 'New South Wales');
  });

  test('no nearby city remains neutral approximation, not a failure', () async {
    final service = ApproximateReverseGeocodingService(
      exact: _ScriptedReverseGeocodingService((_, __) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.noResult,
        );
      }),
      nearbyCity: _FakeNearbyCityService(null),
    );

    final result = await service.reverse(lat: -50, lng: 150);

    expect(result?.isApproximate, isTrue);
    expect(result?.hasStructuredLocation, isFalse);
    expect(result?.nearbyCityName, isNull);
    expect(result?.provider, 'no_administrative_area');
  });

  test('network failure is not disguised as geographic approximation',
      () async {
    final service = ApproximateReverseGeocodingService(
      exact: _ScriptedReverseGeocodingService((_, __) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.network,
        );
      }),
      nearbyCity: _FakeNearbyCityService(null),
    );

    expect(
      () => service.reverse(lat: -33.88, lng: 151.32),
      throwsA(
        isA<GeocodingServiceException>().having(
          (error) => error.kind,
          'kind',
          GeocodingFailureKind.network,
        ),
      ),
    );
  });
}

class _FakeReverseGeocodingService implements ReverseGeocodingService {
  int calls = 0;

  @override
  bool get requiresNetwork => true;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    calls++;
    return const ReverseGeocodingResult(
      placeName: '东京塔',
      city: '东京',
      region: '东京都',
      country: '日本',
    );
  }
}

class _ScriptedReverseGeocodingService implements ReverseGeocodingService {
  _ScriptedReverseGeocodingService(this.handler);

  final FutureOr<ReverseGeocodingResult?> Function(double lat, double lng)
      handler;
  int calls = 0;

  @override
  bool get requiresNetwork => true;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    calls++;
    return handler(lat, lng);
  }
}

class _FakeNearbyCityService implements NearbyCityService {
  _FakeNearbyCityService(this.result);

  final NearbyCityMatch? result;
  int calls = 0;

  @override
  bool get requiresNetwork => true;

  @override
  Future<NearbyCityMatch?> findNearbyCity({
    required double lat,
    required double lng,
  }) async {
    calls++;
    return result;
  }
}

Map<Object?, Object?> _channelResult({
  required String country,
  required String city,
}) =>
    <Object?, Object?>{
      'placeName': city,
      'country': country,
      'city': city,
      'provider': 'apple_clgeocoder',
      'coordinateSystem': 'wgs84',
    };

http.Response _photonResponse() => http.Response.bytes(
      utf8.encode(
        jsonEncode(
          const {
            'type': 'FeatureCollection',
            'features': [
              {
                'type': 'Feature',
                'geometry': {
                  'type': 'Point',
                  'coordinates': [151.2313, -33.9173],
                },
                'properties': {
                  'osm_type': 'W',
                  'osm_id': 123,
                  'name': 'University of New South Wales',
                  'country': 'Australia',
                  'countrycode': 'AU',
                  'state': 'New South Wales',
                  'city': 'Sydney',
                  'district': 'Kensington',
                  'osm_value': 'university',
                },
              },
            ],
          },
        ),
      ),
      200,
      headers: const {'content-type': 'application/geo+json; charset=utf-8'},
    );
