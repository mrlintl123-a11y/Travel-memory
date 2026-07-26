import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/relationship_mutation_store.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory root;
  late DatabaseService database;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('relationship_consistency_');
    Hive.init(p.join(root.path, 'hive'));
    for (final name in StorageKeys.managedBoxNames) {
      await Hive.openBox<dynamic>(name);
    }
    database = DatabaseService.instance;
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('create, move, and delete keep every reverse relationship consistent',
      () async {
    final trips = TripRepository(database);
    final footprints = FootprintRepository(database);
    final photos = PhotoRepository(database);

    await photos.create(_photo('photo-1'));
    await footprints.create(
      _footprint('footprint-1', photoIds: const ['photo-1']),
    );
    expect(photos.getById('photo-1')!.footprintId, 'footprint-1');
    expect(photos.getById('photo-1')!.tripId, isNull);

    await trips.create(
      _trip('trip-1', footprintIds: const ['footprint-1']),
    );
    expect(footprints.getById('footprint-1')!.tripId, 'trip-1');
    expect(photos.getById('photo-1')!.tripId, 'trip-1');

    await footprints.create(_footprint('footprint-2', tripId: 'trip-1'));
    await photos.moveToFootprint('photo-1', 'footprint-2');
    expect(footprints.getById('footprint-1')!.photoIds, isEmpty);
    expect(footprints.getById('footprint-2')!.photoIds, ['photo-1']);
    expect(photos.getById('photo-1')!.footprintId, 'footprint-2');
    expect(photos.getById('photo-1')!.tripId, 'trip-1');

    await photos.delete('photo-1');
    expect(photos.getById('photo-1'), isNull);
    expect(footprints.getById('footprint-2')!.photoIds, isEmpty);

    await photos.create(_photo('photo-2'));
    await footprints.update(
      footprints.getById('footprint-2')!.copyWith(photoIds: const ['photo-2']),
    );
    await footprints.delete('footprint-2');
    expect(footprints.getById('footprint-2'), isNull);
    expect(trips.getById('trip-1')!.footprintIds, ['footprint-1']);
    expect(photos.getById('photo-2')!.footprintId, isNull);
    expect(photos.getById('photo-2')!.tripId, isNull);

    await photos.create(_photo('photo-3'));
    await footprints.update(
      footprints.getById('footprint-1')!.copyWith(photoIds: const ['photo-3']),
    );
    await trips.delete('trip-1');
    expect(trips.getById('trip-1'), isNull);
    expect(footprints.getById('footprint-1')!.tripId, isNull);
    expect(photos.getById('photo-3')!.tripId, isNull);
    expect(photos.getById('photo-3')!.footprintId, 'footprint-1');
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('Photo second-stage failure compensates record and Footprint link',
      () async {
    final footprints = FootprintRepository(database);
    await footprints.create(_footprint('footprint-1'));
    final photos = PhotoRepository(
      database,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.photoPrimaryWritten) {
          throw StateError('injected reverse-link failure');
        }
      },
    );

    await expectLater(
      photos.create(_photo('photo-1', footprintId: 'footprint-1')),
      throwsStateError,
    );

    expect(database.photos.get('photo-1'), isNull);
    expect(footprints.getById('footprint-1')!.photoIds, isEmpty);
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('Footprint and Trip second-stage failures restore pre-operation data',
      () async {
    await PhotoRepository(database).create(_photo('photo-1'));
    final failingFootprints = FootprintRepository(
      database,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.footprintPrimaryWritten) {
          throw StateError('injected photo reverse-link failure');
        }
      },
    );
    await expectLater(
      failingFootprints.create(
        _footprint('footprint-1', photoIds: const ['photo-1']),
      ),
      throwsStateError,
    );
    expect(database.footprints.get('footprint-1'), isNull);
    expect(PhotoRepository(database).getById('photo-1')!.footprintId, isNull);

    await FootprintRepository(database).create(_footprint('footprint-2'));
    final failingTrips = TripRepository(
      database,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.tripPrimaryWritten) {
          throw StateError('injected Footprint reverse-link failure');
        }
      },
    );
    await expectLater(
      failingTrips.create(
        _trip('trip-1', footprintIds: const ['footprint-2']),
      ),
      throwsStateError,
    );
    expect(database.trips.get('trip-1'), isNull);
    expect(
      FootprintRepository(database).getById('footprint-2')!.tripId,
      isNull,
    );
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('deep compensation restores keys, list order, nulls, and empty values',
      () async {
    final expectedTrip = <String, dynamic>{
      'id': 'trip',
      'title': 'trip',
      'startDate': '2026-07-01T00:00:00.000',
      'endDate': '2026-07-02T00:00:00.000',
      'footprintIds': <String>['fp-two', 'fp-one'],
      'nullableMarker': null,
    };
    final expectedFootprintOne = <String, dynamic>{
      'id': 'fp-one',
      'name': 'one',
      'lat': 1.0,
      'lng': 2.0,
      'tripId': 'trip',
      'photoIds': <String>['photo'],
    };
    final expectedFootprintTwo = <String, dynamic>{
      'id': 'fp-two',
      'name': 'two',
      'lat': 3.0,
      'lng': 4.0,
      'tripId': 'trip',
      'photoIds': <String>[],
    };
    final expectedPhoto = <String, dynamic>{
      'id': 'photo',
      'path': 'https://example.test/photo.jpg',
      'tripId': 'trip',
      'footprintId': 'fp-one',
      'nullableMarker': null,
      'emptyMarker': <Object?>[],
    };
    await database.trips.put('trip', expectedTrip);
    await database.footprints.putAll({
      'fp-two': expectedFootprintTwo,
      'fp-one': expectedFootprintOne,
    });
    await database.photos.put('photo', expectedPhoto);

    await expectLater(
      database.runCompositeBusinessWrite<void>(() async {
        final changedTrip = Map<String, dynamic>.from(
          database.trips.get('trip') as Map,
        )..['footprintIds'] = <String>['fp-one'];
        await database.trips.put('trip', changedTrip);
        await database.trips.put('unexpected-key', {
          'id': 'unexpected-key',
          'footprintIds': <String>[],
        });
        await database.footprints.clear();
        await database.photos.put('photo', {
          'id': 'photo',
          'path': 'https://example.test/changed.jpg',
          'footprintId': null,
          'tripId': null,
        });
        throw StateError('force deep compensation');
      }),
      throwsStateError,
    );

    expect(database.trips.keys.toList(), ['trip']);
    expect(database.footprints.keys, unorderedEquals(['fp-two', 'fp-one']));
    expect(database.photos.keys.toList(), ['photo']);
    expect(database.trips.get('trip'), expectedTrip);
    expect(database.footprints.get('fp-one'), expectedFootprintOne);
    expect(database.footprints.get('fp-two'), expectedFootprintTwo);
    expect(database.photos.get('photo'), expectedPhoto);
  });
}

Photo _photo(String id, {String? footprintId}) => Photo(
      id: id,
      path: 'https://example.test/$id.jpg',
      source: PhotoSource.network,
      footprintId: footprintId,
    );

Footprint _footprint(
  String id, {
  String? tripId,
  List<String> photoIds = const [],
}) =>
    Footprint(
      id: id,
      name: id,
      lat: 30,
      lng: 120,
      tripId: tripId,
      photoIds: photoIds,
    );

Trip _trip(String id, {List<String> footprintIds = const []}) => Trip(
      id: id,
      title: id,
      startDate: DateTime(2026, 7, 1),
      endDate: DateTime(2026, 7, 2),
      footprintIds: footprintIds,
    );
