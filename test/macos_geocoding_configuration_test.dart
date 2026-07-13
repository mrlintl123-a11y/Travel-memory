import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('macOS sandbox network configuration', () {
    test('debug and release may make outbound geocoding requests', () async {
      final debug = await File(
        'macos/Runner/DebugProfile.entitlements',
      ).readAsString();
      final release = await File(
        'macos/Runner/Release.entitlements',
      ).readAsString();

      expect(
        _hasTrueEntitlement(debug, 'com.apple.security.network.client'),
        isTrue,
      );
      expect(
        _hasTrueEntitlement(release, 'com.apple.security.network.client'),
        isTrue,
      );
      expect(
        release,
        isNot(contains('com.apple.security.network.server')),
        reason: 'Release only needs outbound network access.',
      );
    });
  });

  group('Apple native geocoding adapter', () {
    for (final path in <String>[
      'macos/Runner/MainFlutterWindow.swift',
      'ios/Runner/AppDelegate.swift',
    ]) {
      test('$path isolates and terminates each reverse request', () async {
        final source = await File(path).readAsString();

        expect(source, contains('private final class ReverseGeocodingRequest'));
        expect(source, contains('let geocoder = CLGeocoder()'));
        expect(source, isNot(contains('private let geocoder = CLGeocoder()')));
        expect(source, contains('request.startTimeout()'));
        expect(source, contains('TimeInterval = 12'));
        expect(source, contains('geocoder.cancelGeocode()'));
        expect(source, contains('guard !didFinish else { return nil }'));
        expect(source, contains('code: "timeout"'));
      });

      test('$path uses locale fallback without a nearby POI substitute',
          () async {
        final source = await File(path).readAsString();

        expect(source, contains('localeIdentifier: "zh_CN"'));
        expect(source, contains('localeIdentifier: "en_US"'));
        expect(source, contains('code: "no_result"'));
        expect(source, isNot(contains('MKLocalPointsOfInterestRequest')));
        expect(source, isNot(contains('apple_mapkit_nearby')));
      });

      test('$path keeps MKLocalSearch and provider diagnostics', () async {
        final source = await File(path).readAsString();

        expect(source, contains('let request = MKLocalSearch.Request()'));
        expect(source, contains('private final class PlaceSearchRequest'));
        expect(
          source,
          contains('let search = MKLocalSearch(request: request)'),
        );
        expect(source, contains('searchRequest.startTimeout()'));
        expect(source, contains('search.cancel()'));
        expect(source, contains('native_search_timeout'));
        expect(
          source,
          contains('case .directionsNotFound, .placemarkNotFound:'),
        );
        expect(source, contains('"provider": provider'));
        expect(source, contains('"domain": native.domain'));
        expect(source, contains('"nativeCode": native.code'));
        expect(source, contains('"nativeMessage":'));
      });
    }
  });
}

bool _hasTrueEntitlement(String source, String key) {
  return RegExp(
    '<key>\\s*${RegExp.escape(key)}\\s*</key>\\s*<true\\s*/>',
    multiLine: true,
  ).hasMatch(source);
}
