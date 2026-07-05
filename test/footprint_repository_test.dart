import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';

void main() {
  late Directory tempDir;
  late FootprintRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('footprint_repository_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
    ]);
    repository = FootprintRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('delete clears the footprint id from linked trips', () async {
    final db = DatabaseService.instance;
    final trip = Trip(
      id: 'trip-1',
      title: '杭州周末',
      startDate: DateTime(2026, 6, 1),
      endDate: DateTime(2026, 6, 2),
      footprintIds: const ['fp-1', 'fp-2'],
    );
    final footprint = Footprint(
      id: 'fp-1',
      name: '西湖',
      lat: 30.242842,
      lng: 120.151506,
      tripId: trip.id,
    );

    await db.trips.put(trip.id, trip.toJson());
    await db.footprints.put(footprint.id, footprint.toJson());

    await repository.delete(footprint.id);

    final storedTrip = Trip.fromJson(
      Map<String, dynamic>.from(db.trips.get(trip.id) as Map),
    );
    expect(storedTrip.footprintIds, const ['fp-2']);
    expect(db.footprints.get(footprint.id), isNull);
  });

  test('delete clears photos referenced by the footprint photo ids', () async {
    final db = DatabaseService.instance;
    final footprint = Footprint(
      id: 'fp-1',
      name: '西湖',
      lat: 30.242842,
      lng: 120.151506,
      tripId: 'trip-1',
      photoIds: const ['photo-from-footprint'],
    );
    final linkedPhoto = Photo(
      id: 'photo-from-footprint',
      path: '/tmp/west-lake.jpg',
      tripId: 'trip-1',
    );
    final untouchedPhoto = Photo(
      id: 'photo-other',
      path: '/tmp/other.jpg',
      footprintId: 'fp-2',
      tripId: 'trip-1',
    );

    await db.footprints.put(footprint.id, footprint.toJson());
    await db.photos.put(linkedPhoto.id, linkedPhoto.toJson());
    await db.photos.put(untouchedPhoto.id, untouchedPhoto.toJson());

    await repository.delete(footprint.id);

    final cleanedPhoto = Photo.fromJson(
      Map<String, dynamic>.from(db.photos.get(linkedPhoto.id) as Map),
    );
    expect(cleanedPhoto.footprintId, isNull);
    expect(cleanedPhoto.tripId, isNull);

    final stillLinkedPhoto = Photo.fromJson(
      Map<String, dynamic>.from(db.photos.get(untouchedPhoto.id) as Map),
    );
    expect(stillLinkedPhoto.footprintId, untouchedPhoto.footprintId);
    expect(stillLinkedPhoto.tripId, untouchedPhoto.tripId);
  });
}
