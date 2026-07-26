import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/photo_map_point_selection.dart';
import 'package:travel_mate/core/services/photo_metadata_management_service.dart';
import 'package:travel_mate/core/services/reverse_geocoding_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory tempDirectory;
  late PhotoRepository photoRepository;
  late FootprintRepository footprintRepository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('map_point_photo_');
    Hive.init(tempDirectory.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
    ]);
    photoRepository = PhotoRepository(DatabaseService.instance);
    footprintRepository = FootprintRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDirectory.delete(recursive: true);
  });

  test('confirmed map point persists and can generate a footprint', () async {
    final original = await photoRepository.create(
      Photo(
        id: 'camera-photo',
        path: '/tmp/camera.jpg',
        timePrecision: TimePrecision.unknown,
      ),
    );
    final confirmedAt = DateTime(2026, 7, 13, 12);
    final selection = PhotoMapPointSelection(
      lat: -33.9173,
      lng: 151.2313,
      confirmedAt: confirmedAt,
      location: const ReverseGeocodingResult(
        placeName: '测试候选地点',
        city: 'Sydney',
        administrativeArea: 'New South Wales',
        country: 'Australia',
        provider: 'fake_geocoder',
      ),
    );

    final edited = selection.applyTo(original);
    await photoRepository.update(edited);
    final reloaded = photoRepository.getById(original.id)!;

    expect(reloaded.lat, -33.9173);
    expect(reloaded.lng, 151.2313);
    expect(reloaded.locationSource, PhotoLocationSource.mapPoint);
    expect(reloaded.locationCity, 'Sydney');
    expect(reloaded.geocodedAt, confirmedAt);
    expect(reloaded.captureTime.precision, TimePrecision.unknown);
    expect(canGenerateFootprintFromPhoto(reloaded), isTrue);

    final footprint =
        await const PhotoMetadataManagementService().generateFootprint(
      photo: reloaded,
      photoRepository: photoRepository,
      footprintRepository: footprintRepository,
    );
    expect(footprint.lat, selection.lat);
    expect(footprint.lng, selection.lng);
    expect(footprint.locationSource, PhotoLocationSource.mapPoint);
  });

  test('zero coordinate cannot be applied as a map point', () {
    const invalid = PhotoMapPointSelection(lat: 0, lng: 0);
    expect(invalid.isValid, isFalse);
    expect(
      () => invalid.applyTo(Photo(id: 'photo', path: '/tmp/photo.jpg')),
      throwsArgumentError,
    );
  });
}
