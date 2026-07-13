import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:travel_mate/core/services/photon_geocoding_service.dart';
import 'package:travel_mate/core/services/place_search_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('global Photon search sends no implicit China filter', () async {
    Uri? requested;
    Map<String, String>? requestedHeaders;
    final service = PhotonGeocodingService(
      httpGet: (uri, {headers}) async {
        requested = uri;
        requestedHeaders = headers;
        return _jsonResponse(_unswFeatureCollection);
      },
    );

    final results = await service.search('UNSW Sydney');

    expect(requested?.path, '/api');
    expect(requested?.queryParameters['q'], 'UNSW Sydney');
    expect(requested?.queryParameters, isNot(contains('countrycode')));
    expect(requested.toString().toLowerCase(), isNot(contains('china')));
    expect(requestedHeaders?['User-Agent'], startsWith('TravelMate/'));
    expect(results, hasLength(1));
    expect(results.single.name, 'University of New South Wales');
    expect(results.single.city, 'Sydney');
    expect(results.single.administrativeArea, 'New South Wales');
    expect(results.single.country, 'Australia');
    expect(results.single.countryCode, 'AU');
    expect(results.single.lat, closeTo(-33.9173, 0.0001));
    expect(results.single.lng, closeTo(151.2313, 0.0001));
    expect(results.single.providerLabel, 'Photon · OpenStreetMap');
    expect(results.single.searchTerms, isEmpty);
  });

  test('country city and GPS are provider hints, not hard filters', () async {
    Uri? requested;
    final service = PhotonGeocodingService(
      httpGet: (uri, {headers}) async {
        requested = uri;
        return _jsonResponse(_unswFeatureCollection);
      },
    );

    await service.search(
      'UNSW',
      options: const PlaceSearchOptions(
        scope: PlaceSearchScope.australia,
        cityHint: 'Sydney',
        proximity: PlaceSearchProximity(lat: -33.91, lng: 151.23),
      ),
    );

    final parameters = requested!.queryParameters;
    expect(parameters['q'], contains('UNSW'));
    expect(parameters['q'], contains('Sydney'));
    expect(parameters['q'], contains('Australia'));
    expect(parameters, isNot(contains('countrycode')));
    expect(parameters['lat'], '-33.91');
    expect(parameters['lon'], '151.23');
    expect(parameters['location_bias_scale'], '0.2');
  });

  test('Photon reverse returns structured WGS84 location', () async {
    Uri? requested;
    final service = PhotonGeocodingService(
      httpGet: (uri, {headers}) async {
        requested = uri;
        return _jsonResponse(_unswFeatureCollection);
      },
    );

    final result = await service.reverse(-33.9173, 151.2313);

    expect(requested?.path, '/reverse');
    expect(requested?.queryParameters['lat'], '-33.9173');
    expect(requested?.queryParameters['lon'], '151.2313');
    expect(result?.country, 'Australia');
    expect(result?.administrativeArea, 'New South Wales');
    expect(result?.city, 'Sydney');
    expect(result?.district, 'Kensington');
  });

  test('nearby city lookup uses documented radius and city layer', () async {
    Uri? requested;
    final service = PhotonGeocodingService(
      httpGet: (uri, {headers}) async {
        requested = uri;
        return _jsonResponse(_nearbySydneyCities);
      },
    );

    final results = await service.nearbyCities(
      -33.882758,
      151.325547,
      radiusKm: 150,
    );

    expect(requested?.path, '/reverse');
    expect(requested?.queryParameters['radius'], '150.0');
    expect(requested?.queryParameters['layer'], 'city');
    expect(requested?.queryParameters['distance_sort'], 'true');
    expect(results.map((result) => result.name), ['Manly', 'Sydney']);
    expect(results.last.country, 'Australia');
    expect(results.last.administrativeArea, 'New South Wales');
  });

  test('Photon rate limit and timeout remain actionable provider failures',
      () async {
    final limited = PhotonGeocodingService(
      httpGet: (uri, {headers}) async => http.Response('', 429),
    );
    final slow = PhotonGeocodingService(
      timeout: const Duration(milliseconds: 2),
      httpGet: (uri, {headers}) => Future<http.Response>.delayed(
        const Duration(seconds: 1),
        () => _jsonResponse(_unswFeatureCollection),
      ),
    );

    expect(
      () => limited.search('UNSW Sydney'),
      throwsA(
        isA<PlaceSearchServiceException>()
            .having((error) => error.code, 'code', 'rate_limited'),
      ),
    );
    expect(
      () => slow.search('UNSW Sydney'),
      throwsA(
        isA<PlaceSearchServiceException>()
            .having((error) => error.code, 'code', 'timeout'),
      ),
    );
  });
}

http.Response _jsonResponse(Map<String, Object?> payload) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      200,
      headers: const {'content-type': 'application/geo+json; charset=utf-8'},
    );

const _unswFeatureCollection = <String, Object?>{
  'type': 'FeatureCollection',
  'features': <Object?>[
    <String, Object?>{
      'type': 'Feature',
      'geometry': <String, Object?>{
        'type': 'Point',
        'coordinates': <Object?>[151.2313, -33.9173],
      },
      'properties': <String, Object?>{
        'osm_type': 'W',
        'osm_id': 123456,
        'name': 'University of New South Wales',
        'osm_value': 'university',
        'district': 'Kensington',
        'city': 'Sydney',
        'state': 'New South Wales',
        'country': 'Australia',
        'countrycode': 'AU',
        'street': 'High Street',
        'postcode': '2052',
      },
    },
  ],
};

const _nearbySydneyCities = <String, Object?>{
  'type': 'FeatureCollection',
  'features': <Object?>[
    <String, Object?>{
      'type': 'Feature',
      'geometry': <String, Object?>{
        'type': 'Point',
        'coordinates': <Object?>[151.287, -33.797],
      },
      'properties': <String, Object?>{
        'osm_type': 'R',
        'osm_id': 1,
        'name': 'Manly',
        'osm_value': 'town',
        'state': 'New South Wales',
        'country': 'Australia',
        'countrycode': 'AU',
      },
    },
    <String, Object?>{
      'type': 'Feature',
      'geometry': <String, Object?>{
        'type': 'Point',
        'coordinates': <Object?>[151.2093, -33.8688],
      },
      'properties': <String, Object?>{
        'osm_type': 'R',
        'osm_id': 2,
        'name': 'Sydney',
        'osm_value': 'city',
        'state': 'New South Wales',
        'country': 'Australia',
        'countrycode': 'AU',
      },
    },
  ],
};
