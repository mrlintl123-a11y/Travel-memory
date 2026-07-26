import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/photo_metadata_management_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/location_metadata.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory tempDir;
  late PhotoRepository photoRepository;
  late FootprintRepository footprintRepository;
  const service = PhotoMetadataManagementService();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('photo_metadata_edit_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
    ]);
    photoRepository = PhotoRepository(DatabaseService.instance);
    footprintRepository = FootprintRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<(Photo, Footprint)> seedLinked() async {
    final createdPhoto = await photoRepository.create(
      Photo(
        id: 'photo-1',
        path: '/tmp/photo.jpg',
        lat: 31.2,
        lng: 121.4,
      ),
    );
    final footprint = await footprintRepository.create(
      Footprint(
        id: 'footprint-1',
        name: '旧地点',
        lat: 31.2,
        lng: 121.4,
        photoIds: const ['photo-1'],
      ),
    );
    return (photoRepository.getById(createdPhoto.id)!, footprint);
  }

  test('photo-only edit persists without changing linked footprint', () async {
    final (photo, footprint) = await seedLinked();
    final edited = photo.withEditedMetadata(
      lat: 35.658581,
      lng: 139.745438,
      locationSource: PhotoLocationSource.geocoded,
      locationName: '东京塔',
      locationCity: '东京',
      locationRegion: '港区',
      locationCountry: '日本',
      captureTime: FlexibleTime.year(2019),
    );

    await service.saveMetadata(
      editedPhoto: edited,
      linkedFootprints: [footprint],
      mode: LinkedPhotoUpdateMode.photoOnly,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );

    final storedPhoto = photoRepository.getById(photo.id)!;
    final storedFootprint = footprintRepository.getById(footprint.id)!;
    expect(storedPhoto.locationName, '东京塔');
    expect(storedPhoto.captureTime.label, '2019年');
    expect(storedPhoto.takenAt, isNull);
    expect(storedFootprint.name, '旧地点');
    expect(storedFootprint.lat, 31.2);
  });

  test('confirmed sync updates linked footprint location and partial time',
      () async {
    final (photo, footprint) = await seedLinked();
    final edited = photo.withEditedMetadata(
      lat: 35.658581,
      lng: 139.745438,
      locationSource: PhotoLocationSource.manual,
      locationName: '东京塔',
      locationCity: '东京',
      locationRegion: '港区',
      locationCountry: '日本',
      captureTime: FlexibleTime.yearMonth(2022, 8),
    );

    await service.saveMetadata(
      editedPhoto: edited,
      linkedFootprints: [footprint],
      mode: LinkedPhotoUpdateMode.syncFootprints,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );

    final stored = footprintRepository.getById(footprint.id)!;
    expect(stored.name, '东京塔');
    expect(stored.lat, 35.658581);
    expect(stored.region, '港区');
    expect(stored.visitTime.label, '2022年8月');
    expect(stored.visitedAt, isNull);
  });

  test('confirmed sync copies structured geocoding metadata to footprint',
      () async {
    final (photo, footprint) = await seedLinked();
    final geocodedAt = DateTime.utc(2026, 7, 11, 6);
    final edited = photo.withEditedMetadata(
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
      coordinateSystem: CoordinateReferenceSystem.wgs84,
      captureTime: FlexibleTime.yearMonth(2026, 2),
    );

    await service.saveMetadata(
      editedPhoto: edited,
      linkedFootprints: [footprint],
      mode: LinkedPhotoUpdateMode.syncFootprints,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );

    final stored = footprintRepository.getById(footprint.id)!;
    expect(stored.placeName, '丽江古城');
    expect(stored.address, '云南省丽江市古城区');
    expect(stored.countryCode, 'CN');
    expect(stored.administrativeArea, '云南省');
    expect(stored.subAdministrativeArea, '丽江市');
    expect(stored.district, '古城区');
    expect(stored.locationSource, PhotoLocationSource.reverseGeocoded);
    expect(stored.geocodingStatus, GeocodingStatus.success);
    expect(stored.geocodedAt, geocodedAt);
    expect(stored.geocodingProvider, 'test-provider');
    expect(stored.coordinateSystem, CoordinateReferenceSystem.wgs84);
  });

  test('cancel changes neither photo nor footprint', () async {
    final (photo, footprint) = await seedLinked();
    final edited = photo.withEditedMetadata(
      lat: 1,
      lng: 2,
      locationSource: PhotoLocationSource.manual,
      locationName: '不应保存',
      locationCity: null,
      locationRegion: null,
      locationCountry: null,
      captureTime: FlexibleTime.year(2000),
    );

    await service.saveMetadata(
      editedPhoto: edited,
      linkedFootprints: [footprint],
      mode: LinkedPhotoUpdateMode.cancel,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );

    expect(photoRepository.getById(photo.id)!.locationName, isNull);
    expect(footprintRepository.getById(footprint.id)!.name, '旧地点');
  });

  test('GPS photos generate footprints for unknown, year and year-month time',
      () async {
    final photos = [
      Photo(id: 'unknown', path: '/tmp/u.jpg', lat: 1, lng: 2),
      Photo(
        id: 'year',
        path: '/tmp/y.jpg',
        lat: 3,
        lng: 4,
        timePrecision: TimePrecision.year,
        takenYear: 2019,
      ),
      Photo(
        id: 'month',
        path: '/tmp/m.jpg',
        lat: 5,
        lng: 6,
        timePrecision: TimePrecision.yearMonth,
        takenYear: 2022,
        takenMonth: 8,
      ),
    ];

    final labels = <String>[];
    for (final value in photos) {
      final photo = await photoRepository.create(value);
      final footprint = await service.generateFootprint(
        photo: photo,
        photoRepository: photoRepository,
        footprintRepository: footprintRepository,
      );
      labels.add(footprint.visitTime.label);
      expect(footprint.visitedAt, isNull);
      expect(photoRepository.getById(photo.id)!.footprintId, footprint.id);
    }

    expect(labels, ['时间未知', '2019年', '2022年8月']);
  });

  test('generated footprint preserves photo structured location metadata',
      () async {
    final geocodedAt = DateTime.utc(2026, 7, 11, 7);
    final photo = await photoRepository.create(
      Photo(
        id: 'geocoded-photo',
        path: '/tmp/geocoded.jpg',
        lat: 39.916345,
        lng: 116.397155,
        locationSource: PhotoLocationSource.geocoded,
        locationName: '故宫博物院',
        locationCity: '北京市',
        locationRegion: '北京市',
        locationCountry: '中国',
        locationAddress: '北京市东城区景山前街4号',
        locationCountryCode: 'CN',
        locationAdministrativeArea: '北京市',
        locationSubAdministrativeArea: '北京市',
        locationDistrict: '东城区',
        geocodingStatus: GeocodingStatus.success,
        geocodedAt: geocodedAt,
        geocodingProvider: 'offline-test',
      ),
    );

    final footprint = await service.generateFootprint(
      photo: photo,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );
    final stored = footprintRepository.getById(footprint.id)!;

    expect(stored.placeName, '故宫博物院');
    expect(stored.address, '北京市东城区景山前街4号');
    expect(stored.countryCode, 'CN');
    expect(stored.administrativeArea, '北京市');
    expect(stored.subAdministrativeArea, '北京市');
    expect(stored.district, '东城区');
    expect(stored.locationSource, PhotoLocationSource.geocoded);
    expect(stored.geocodingStatus, GeocodingStatus.success);
    expect(stored.geocodedAt, geocodedAt);
    expect(stored.geocodingProvider, 'offline-test');
    expect(stored.coordinateSystem, CoordinateReferenceSystem.wgs84);
  });

  test('generated footprint preserves nearby-city approximation and GPS',
      () async {
    final photo = await photoRepository.create(
      Photo(
        id: 'offshore-generated-photo',
        path: '/tmp/offshore.jpg',
        lat: -33.882758,
        lng: 151.325547,
        locationCity: 'Sydney附近',
        locationCountry: 'Australia',
        locationAdministrativeArea: 'New South Wales',
        locationSource: PhotoLocationSource.nearbyCity,
        geocodingStatus: GeocodingStatus.approximate,
        nearbyCityName: 'Sydney',
        nearbyCityDistanceKm: 10.9,
      ),
    );

    expect(photo.nearbyCityName, 'Sydney');
    final footprint = await service.generateFootprint(
      photo: photo,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );
    final stored = footprintRepository.getById(footprint.id)!;

    expect(stored.lat, -33.882758);
    expect(stored.lng, 151.325547);
    expect(stored.city, 'Sydney附近');
    expect(stored.locationSource, PhotoLocationSource.nearbyCity);
    expect(stored.geocodingStatus, GeocodingStatus.approximate);
    expect(stored.nearbyCityName, 'Sydney');
    expect(stored.nearbyCityDistanceKm, 10.9);
  });

  test('missing, zero and out-of-range GPS cannot generate footprint', () {
    expect(
      canGenerateFootprintFromPhoto(Photo(id: 'none', path: '/tmp/a.jpg')),
      isFalse,
    );
    expect(
      canGenerateFootprintFromPhoto(
        Photo(id: 'zero', path: '/tmp/a.jpg', lat: 0, lng: 0),
      ),
      isFalse,
    );
    expect(
      canGenerateFootprintFromPhoto(
        Photo(id: 'bad', path: '/tmp/a.jpg', lat: 91, lng: 0),
      ),
      isFalse,
    );
  });
}
