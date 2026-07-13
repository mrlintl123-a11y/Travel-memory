import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/location_metadata.dart';
import 'package:travel_mate/data/models/photo.dart';

void main() {
  test('legacy photo maps default to WGS84 and not-requested geocoding', () {
    final photo = Photo.fromJson({
      'id': 'legacy-photo',
      'path': '/tmp/legacy.jpg',
      'lat': 39.916345,
      'lng': 116.397155,
      'source': 'gallery',
    });

    expect(photo.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(photo.geocodingStatus, GeocodingStatus.notRequested);
    expect(photo.locationAddress, isNull);
    expect(photo.locationCountryCode, isNull);
    expect(photo.locationAdministrativeArea, isNull);
    expect(photo.locationSubAdministrativeArea, isNull);
    expect(photo.locationDistrict, isNull);
    expect(photo.nearbyCityName, isNull);
    expect(photo.nearbyCityDistanceKm, isNull);
    expect(photo.geocodedAt, isNull);
    expect(photo.geocodingProvider, isNull);
  });

  test('photo structured location metadata survives JSON round trip', () {
    final geocodedAt = DateTime.utc(2026, 7, 11, 4, 30);
    final photo = Photo(
      id: 'structured-photo',
      path: '/tmp/structured.jpg',
      lat: 26.872108,
      lng: 100.233025,
      locationSource: PhotoLocationSource.reverseGeocoded,
      locationName: '丽江古城',
      locationCity: '丽江市',
      locationRegion: '云南省',
      locationCountry: '中国',
      locationAddress: '云南省丽江市古城区',
      locationCountryCode: 'CN',
      locationAdministrativeArea: '云南省',
      locationSubAdministrativeArea: '丽江市',
      locationDistrict: '古城区',
      geocodingStatus: GeocodingStatus.success,
      geocodedAt: geocodedAt,
      geocodingProvider: 'test-provider',
      coordinateSystem: CoordinateReferenceSystem.gcj02,
    );

    final decoded = Photo.fromJson(photo.toJson());

    expect(decoded.locationSource, PhotoLocationSource.reverseGeocoded);
    expect(decoded.locationAddress, '云南省丽江市古城区');
    expect(decoded.locationCountryCode, 'CN');
    expect(decoded.locationAdministrativeArea, '云南省');
    expect(decoded.locationSubAdministrativeArea, '丽江市');
    expect(decoded.locationDistrict, '古城区');
    expect(decoded.geocodingStatus, GeocodingStatus.success);
    expect(decoded.geocodedAt, geocodedAt);
    expect(decoded.geocodingProvider, 'test-provider');
    expect(decoded.coordinateSystem, CoordinateReferenceSystem.gcj02);
  });

  test('legacy footprint maps preserve fields with safe location defaults', () {
    final footprint = Footprint.fromJson({
      'id': 'legacy-footprint',
      'name': '旧足迹',
      'lat': 35.658581,
      'lng': 139.745438,
      'type': 'attraction',
    });

    expect(footprint.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(footprint.geocodingStatus, GeocodingStatus.notRequested);
    expect(footprint.placeName, isNull);
    expect(footprint.locationSource, isNull);
    expect(footprint.countryCode, isNull);
    expect(footprint.administrativeArea, isNull);
    expect(footprint.subAdministrativeArea, isNull);
    expect(footprint.district, isNull);
    expect(footprint.nearbyCityName, isNull);
    expect(footprint.nearbyCityDistanceKm, isNull);
  });

  test('footprint structured location metadata survives JSON round trip', () {
    final geocodedAt = DateTime.utc(2026, 7, 11, 5);
    final footprint = Footprint(
      id: 'structured-footprint',
      name: '故宫博物院',
      lat: 39.916345,
      lng: 116.397155,
      address: '北京市东城区景山前街4号',
      placeName: '故宫博物院',
      city: '北京市',
      region: '北京市',
      country: '中国',
      countryCode: 'CN',
      administrativeArea: '北京市',
      subAdministrativeArea: '北京市',
      district: '东城区',
      locationSource: PhotoLocationSource.geocoded,
      geocodingStatus: GeocodingStatus.success,
      geocodedAt: geocodedAt,
      geocodingProvider: 'test-provider',
      coordinateSystem: CoordinateReferenceSystem.wgs84,
    );

    final decoded = Footprint.fromJson(footprint.toJson());

    expect(decoded.placeName, '故宫博物院');
    expect(decoded.address, '北京市东城区景山前街4号');
    expect(decoded.countryCode, 'CN');
    expect(decoded.administrativeArea, '北京市');
    expect(decoded.subAdministrativeArea, '北京市');
    expect(decoded.district, '东城区');
    expect(decoded.locationSource, PhotoLocationSource.geocoded);
    expect(decoded.geocodingStatus, GeocodingStatus.success);
    expect(decoded.geocodedAt, geocodedAt);
    expect(decoded.geocodingProvider, 'test-provider');
    expect(decoded.coordinateSystem, CoordinateReferenceSystem.wgs84);
  });

  test('unknown persisted enum values use compatibility defaults', () {
    final photo = Photo.fromJson({
      'id': 'future-photo',
      'path': '/tmp/future.jpg',
      'source': 'gallery',
      'coordinateSystem': 'future-crs',
      'geocodingStatus': 'future-status',
    });

    expect(photo.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(photo.geocodingStatus, GeocodingStatus.notRequested);
  });

  test('photo approximate nearby-city metadata survives JSON round trip', () {
    final photo = Photo(
      id: 'offshore-photo',
      path: '/tmp/offshore.jpg',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      locationCity: 'Sydney',
      locationAdministrativeArea: 'New South Wales',
      locationCountry: 'Australia',
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );

    final decoded = Photo.fromJson(photo.toJson());

    expect(decoded.lat, -33.882758);
    expect(decoded.lng, 151.325547);
    expect(decoded.locationSource, PhotoLocationSource.nearbyCity);
    expect(decoded.nearbyCityName, 'Sydney');
    expect(decoded.nearbyCityDistanceKm, closeTo(3.703, 0.0001));
    expect(decoded.geocodingStatus, GeocodingStatus.approximate);
  });

  test('footprint approximate nearby-city metadata survives JSON round trip',
      () {
    final footprint = Footprint(
      id: 'offshore-footprint',
      name: '照片足迹',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      city: 'Sydney',
      administrativeArea: 'New South Wales',
      country: 'Australia',
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );

    final decoded = Footprint.fromJson(footprint.toJson());

    expect(decoded.lat, -33.882758);
    expect(decoded.lng, 151.325547);
    expect(decoded.locationSource, PhotoLocationSource.nearbyCity);
    expect(decoded.nearbyCityName, 'Sydney');
    expect(decoded.nearbyCityDistanceKm, closeTo(3.703, 0.0001));
    expect(decoded.geocodingStatus, GeocodingStatus.approximate);
  });

  test('nearby metadata is discarded for non-nearby location sources', () {
    final photo = Photo(
      id: 'nearby-photo',
      path: '/tmp/nearby.jpg',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );
    final footprint = Footprint(
      id: 'nearby-footprint',
      name: '照片足迹',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );

    final manuallyEditedPhoto = photo.withEditedMetadata(
      lat: 39.916345,
      lng: 116.397155,
      locationSource: PhotoLocationSource.geocoded,
      locationName: '故宫博物院',
      locationCity: '北京市',
      locationRegion: '北京市',
      locationCountry: '中国',
      replaceExtendedLocationMetadata: true,
      geocodingStatus: GeocodingStatus.success,
      captureTime: photo.captureTime,
    );
    final manuallyEditedFootprint = footprint.copyWith(
      locationSource: PhotoLocationSource.mapPoint,
      geocodingStatus: GeocodingStatus.success,
    );

    expect(manuallyEditedPhoto.nearbyCityName, isNull);
    expect(manuallyEditedPhoto.nearbyCityDistanceKm, isNull);
    expect(manuallyEditedFootprint.nearbyCityName, isNull);
    expect(manuallyEditedFootprint.nearbyCityDistanceKm, isNull);

    final inconsistentPhoto = Photo(
      id: 'inconsistent-photo',
      path: '/tmp/inconsistent.jpg',
      locationSource: PhotoLocationSource.manual,
      nearbyCityName: 'Should not persist',
      nearbyCityDistanceKm: 1,
    );
    expect(inconsistentPhoto.nearbyCityName, isNull);
    expect(inconsistentPhoto.nearbyCityDistanceKm, isNull);
  });

  test('nearby metadata survives unrelated time and status edits', () {
    final photo = Photo(
      id: 'nearby-preserved-photo',
      path: '/tmp/nearby-preserved.jpg',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );
    final footprint = Footprint(
      id: 'nearby-preserved-footprint',
      name: '照片足迹',
      lat: -33.882758,
      lng: 151.325547,
      locationSource: PhotoLocationSource.nearbyCity,
      nearbyCityName: 'Sydney',
      nearbyCityDistanceKm: 3.703,
      geocodingStatus: GeocodingStatus.approximate,
    );

    expect(
      photo.copyWith(takenYear: 2024).nearbyCityName,
      'Sydney',
    );
    expect(
      footprint.copyWith(visitedYear: 2024).nearbyCityDistanceKm,
      closeTo(3.703, 0.0001),
    );
  });

  test('confirmed place replaces stale structured location metadata', () {
    final original = Photo(
      id: 'old-place',
      path: '/tmp/old-place.jpg',
      lat: 39.916345,
      lng: 116.397155,
      locationSource: PhotoLocationSource.reverseGeocoded,
      locationName: '故宫博物院',
      locationCity: '北京市',
      locationRegion: '北京市',
      locationCountry: '中国',
      locationAddress: '旧地址',
      locationCountryCode: 'CN',
      locationAdministrativeArea: '北京市',
      locationSubAdministrativeArea: '旧二级区域',
      locationDistrict: '东城区',
      geocodingStatus: GeocodingStatus.success,
      geocodedAt: DateTime.utc(2025),
      geocodingProvider: 'old-provider',
      coordinateSystem: CoordinateReferenceSystem.wgs84,
    );
    final confirmedAt = DateTime.utc(2026, 7, 11);

    final edited = original.withEditedMetadata(
      lat: 26.872108,
      lng: 100.233025,
      locationSource: PhotoLocationSource.geocoded,
      locationName: '丽江古城',
      locationCity: '丽江市',
      locationRegion: '云南省',
      locationCountry: '中国',
      locationAddress: '云南省丽江市古城区',
      locationCountryCode: 'CN',
      locationAdministrativeArea: '云南省',
      locationSubAdministrativeArea: null,
      locationDistrict: '古城区',
      geocodingStatus: GeocodingStatus.success,
      geocodedAt: confirmedAt,
      geocodingProvider: 'platform-geocoder',
      coordinateSystem: CoordinateReferenceSystem.wgs84,
      replaceExtendedLocationMetadata: true,
      captureTime: original.captureTime,
    );

    expect(edited.locationName, '丽江古城');
    expect(edited.locationAdministrativeArea, '云南省');
    expect(edited.locationSubAdministrativeArea, isNull);
    expect(edited.locationDistrict, '古城区');
    expect(edited.locationAddress, '云南省丽江市古城区');
    expect(edited.geocodedAt, confirmedAt);
    expect(edited.geocodingProvider, 'platform-geocoder');
    expect(edited.coordinateSystem, CoordinateReferenceSystem.wgs84);
  });
}
