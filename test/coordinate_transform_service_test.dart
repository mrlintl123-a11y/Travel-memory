import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/coordinate_transform_service.dart';
import 'package:travel_mate/data/models/location_metadata.dart';

void main() {
  const service = CoordinateTransformService();

  test('database standard is explicitly WGS84', () {
    expect(
      databaseCoordinateReferenceSystem,
      CoordinateReferenceSystem.wgs84,
    );
  });

  group('China WGS84 and GCJ-02 round trip', () {
    const anchors = <String,
        ({
      double wgsLat,
      double wgsLng,
      double gcjLat,
      double gcjLng,
    })>{
      '北京故宫': (
        wgsLat: 39.916345,
        wgsLng: 116.397155,
        gcjLat: 39.917748748,
        gcjLng: 116.403399477,
      ),
      '云南丽江古城': (
        wgsLat: 26.872108,
        wgsLng: 100.233025,
        gcjLat: 26.868560386,
        gcjLng: 100.234152959,
      ),
      '云南玉龙雪山': (
        wgsLat: 27.098536,
        wgsLng: 100.173100,
        gcjLat: 27.095129321,
        gcjLng: 100.174330046,
      ),
    };

    for (final entry in anchors.entries) {
      test('${entry.key} converts only at the explicit service boundary', () {
        final wgs84 = CoordinatePoint(
          lat: entry.value.wgsLat,
          lng: entry.value.wgsLng,
          referenceSystem: CoordinateReferenceSystem.wgs84,
        );

        final gcj02 = service.fromDatabaseStandard(
          wgs84,
          target: CoordinateReferenceSystem.gcj02,
        );
        final restored = service.toDatabaseStandard(gcj02);

        expect(gcj02.referenceSystem, CoordinateReferenceSystem.gcj02);
        expect(gcj02.lat, closeTo(entry.value.gcjLat, 0.000001));
        expect(gcj02.lng, closeTo(entry.value.gcjLng, 0.000001));
        expect(
          _distanceInMeters(wgs84, gcj02),
          greaterThan(100),
          reason: '中国境内转换应产生可观测偏移，防止 adapter 漏转换。',
        );
        expect(
          _distanceInMeters(wgs84, restored),
          lessThan(3),
          reason: '往返误差应保持在数米级以内。',
        );
      });
    }
  });

  test('Tokyo and Sydney remain numerically unchanged outside GCJ region', () {
    const locations = <CoordinatePoint>[
      CoordinatePoint(
        lat: 35.658581,
        lng: 139.745438,
        referenceSystem: CoordinateReferenceSystem.wgs84,
      ),
      CoordinatePoint(
        lat: -33.856784,
        lng: 151.215297,
        referenceSystem: CoordinateReferenceSystem.wgs84,
      ),
    ];

    for (final location in locations) {
      expect(
        service.isWithinGcj02ChinaRegion(location.lat, location.lng),
        isFalse,
      );
      final converted = service.transform(
        location,
        target: CoordinateReferenceSystem.gcj02,
      );
      expect(converted.lat, location.lat);
      expect(converted.lng, location.lng);
      expect(converted.referenceSystem, CoordinateReferenceSystem.gcj02);
    }
  });

  test('same-system request is identity and does not double-convert', () {
    const gcj02 = CoordinatePoint(
      lat: 39.917746,
      lng: 116.403399,
      referenceSystem: CoordinateReferenceSystem.gcj02,
    );

    expect(
      service.transform(gcj02, target: CoordinateReferenceSystem.gcj02),
      same(gcj02),
    );
  });

  test('database adapter rejects a coordinate mislabeled as non-WGS84', () {
    const gcj02 = CoordinatePoint(
      lat: 39.917746,
      lng: 116.403399,
      referenceSystem: CoordinateReferenceSystem.gcj02,
    );

    expect(
      () => service.fromDatabaseStandard(
        gcj02,
        target: CoordinateReferenceSystem.gcj02,
      ),
      throwsArgumentError,
    );
  });

  test('zero, out-of-range and non-finite coordinates are rejected', () {
    const invalid = <(double, double)>[
      (0, 0),
      (91, 116),
      (-91, 116),
      (39, 181),
      (39, -181),
      (double.nan, 116),
      (39, double.infinity),
    ];

    for (final coordinate in invalid) {
      expect(
        service.isValidCoordinate(coordinate.$1, coordinate.$2),
        isFalse,
      );
      expect(
        () => service.transform(
          CoordinatePoint(
            lat: coordinate.$1,
            lng: coordinate.$2,
            referenceSystem: CoordinateReferenceSystem.wgs84,
          ),
          target: CoordinateReferenceSystem.gcj02,
        ),
        throwsArgumentError,
      );
    }
  });
}

double _distanceInMeters(CoordinatePoint first, CoordinatePoint second) {
  const radius = 6371008.8;
  final firstLat = first.lat * math.pi / 180;
  final secondLat = second.lat * math.pi / 180;
  final deltaLat = (second.lat - first.lat) * math.pi / 180;
  final deltaLng = (second.lng - first.lng) * math.pi / 180;
  final a = math.sin(deltaLat / 2) * math.sin(deltaLat / 2) +
      math.cos(firstLat) *
          math.cos(secondLat) *
          math.sin(deltaLng / 2) *
          math.sin(deltaLng / 2);
  return radius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}
