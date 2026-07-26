import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/business_write_coordinator.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/relationship_mutation_store.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  group('revocable write-scope token', () {
    test('an unawaited Future cannot reuse a completed Zone capability',
        () async {
      final coordinator = BusinessWriteCoordinator();
      final trigger = Completer<void>();
      late Future<void> staleWrite;
      var writes = 0;
      await coordinator.run(() async {
        staleWrite = trigger.future.then(
          (_) => coordinator.run(() async => writes++),
        );
      });

      final suspension = await coordinator.suspend();
      trigger.complete();
      await expectLater(
        staleWrite,
        throwsA(isA<BusinessWritesSuspendedException>()),
      );
      expect(writes, 0);
      suspension.release();
      await coordinator.run(() async => writes++);
      expect(writes, 1);
    });

    test('a Timer callback cannot reuse a completed Zone capability', () async {
      final coordinator = BusinessWriteCoordinator();
      final staleWriteDone = Completer<void>();
      Object? staleWriteError;
      await coordinator.run(() async {
        Timer(
          const Duration(milliseconds: 10),
          () {
            coordinator.run<void>(() async {}).then(
              (_) => staleWriteDone.complete(),
              onError: (Object error, StackTrace _) {
                staleWriteError = error;
                staleWriteDone.complete();
              },
            );
          },
        );
      });

      final suspension = await coordinator.suspend();
      await staleWriteDone.future;
      expect(staleWriteError, isA<BusinessWritesSuspendedException>());
      expect(coordinator.hasActiveWrite, isFalse);
      suspension.release();
    });

    test('destructive suspension inside an active scope is typed', () async {
      final coordinator = BusinessWriteCoordinator();
      await expectLater(
        coordinator.run(() => coordinator.suspend()),
        throwsA(isA<BusinessWriteDestructiveOperationException>()),
      );
      final suspension = await coordinator.suspend();
      suspension.release();
    });
  });

  group('FIFO composite writer queue', () {
    test('serializes lost-update candidates and drains before suspension',
        () async {
      final coordinator = BusinessWriteCoordinator();
      final firstEntered = Completer<void>();
      final releaseFirst = Completer<void>();
      final events = <String>[];
      var value = 0;

      final first = coordinator.runComposite(() async {
        final before = value;
        events.add('first-start');
        firstEntered.complete();
        await releaseFirst.future;
        value = before + 1;
        events.add('first-end');
      });
      await firstEntered.future;
      final second = coordinator.runComposite(() async {
        final before = value;
        events.add('second-start');
        value = before + 1;
        events.add('second-end');
      });
      final suspensionFuture = coordinator.suspend();
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.isSuspended, isTrue);
      await expectLater(
        coordinator.runComposite(() async {}),
        throwsA(isA<BusinessWritesSuspendedException>()),
      );

      releaseFirst.complete();
      await Future.wait([first, second]);
      final suspension = await suspensionFuture;
      expect(value, 2);
      expect(
        events,
        ['first-start', 'first-end', 'second-start', 'second-end'],
      );
      suspension.release();
    });

    test('a failed queued operation does not permanently block the queue',
        () async {
      final coordinator = BusinessWriteCoordinator();
      final first = coordinator.runComposite<void>(
        () async => throw StateError('injected first failure'),
      );
      var secondRan = false;
      final second = coordinator.runComposite(() async => secondRan = true);

      await expectLater(first, throwsStateError);
      await second;
      expect(secondRan, isTrue);
      final suspension = await coordinator.suspend();
      suspension.release();
    });
  });

  group('real relationship repositories', () {
    late Directory root;
    late DatabaseService database;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('composite-fifo-');
      Hive.init(p.join(root.path, 'hive'));
      for (final name in [
        StorageKeys.boxTrips,
        StorageKeys.boxFootprints,
        StorageKeys.boxPhotos,
      ]) {
        await Hive.openBox<dynamic>(name);
      }
      database = DatabaseService.instance;
    });

    tearDown(() async {
      await Hive.close();
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('two Photos concurrently join one Footprint without lost update',
        () async {
      await FootprintRepository(database).create(
        Footprint(id: 'fp', name: 'place', lat: 1, lng: 2),
      );
      await PhotoRepository(database).create(
        Photo(id: 'one', path: 'https://example.test/one'),
      );
      await PhotoRepository(database).create(
        Photo(id: 'two', path: 'https://example.test/two'),
      );
      final entered = Completer<void>();
      final release = Completer<void>();
      final firstRepository = PhotoRepository(
        database,
        onRelationshipMutation: (stage) async {
          if (stage == RelationshipMutationStage.photoPrimaryWritten) {
            entered.complete();
            await release.future;
          }
        },
      );

      final first = firstRepository.moveToFootprint('one', 'fp');
      await entered.future;
      final second = PhotoRepository(database).moveToFootprint('two', 'fp');
      var secondCompleted = false;
      unawaited(second.then((_) => secondCompleted = true));
      await Future<void>.delayed(Duration.zero);
      expect(secondCompleted, isFalse);
      release.complete();
      await Future.wait([first, second]);

      final footprint = FootprintRepository(database).getById('fp')!;
      expect(footprint.photoIds, ['one', 'two']);
      expect(PhotoRepository(database).getById('one')!.footprintId, 'fp');
      expect(PhotoRepository(database).getById('two')!.footprintId, 'fp');
    });

    test('two Footprints concurrently join one Trip without lost update',
        () async {
      await TripRepository(database).create(
        Trip(
          id: 'trip',
          title: 'trip',
          startDate: DateTime(2026, 7, 1),
          endDate: DateTime(2026, 7, 2),
        ),
      );
      await FootprintRepository(database).create(
        Footprint(id: 'one', name: 'one', lat: 1, lng: 2),
      );
      await FootprintRepository(database).create(
        Footprint(id: 'two', name: 'two', lat: 3, lng: 4),
      );
      final entered = Completer<void>();
      final release = Completer<void>();
      final firstRepository = FootprintRepository(
        database,
        onRelationshipMutation: (stage) async {
          if (stage == RelationshipMutationStage.footprintPrimaryWritten) {
            entered.complete();
            await release.future;
          }
        },
      );

      final first = firstRepository.update(
        Footprint(
          id: 'one',
          name: 'one',
          lat: 1,
          lng: 2,
          tripId: 'trip',
        ),
      );
      await entered.future;
      final second = FootprintRepository(database).update(
        Footprint(
          id: 'two',
          name: 'two',
          lat: 3,
          lng: 4,
          tripId: 'trip',
        ),
      );
      release.complete();
      await Future.wait([first, second]);

      expect(
        TripRepository(database).getById('trip')!.footprintIds,
        ['one', 'two'],
      );
      expect(FootprintRepository(database).getById('one')!.tripId, 'trip');
      expect(FootprintRepository(database).getById('two')!.tripId, 'trip');
    });

    test('failed first compensation cannot overwrite second success', () async {
      await FootprintRepository(database).create(
        Footprint(id: 'fp', name: 'place', lat: 1, lng: 2),
      );
      await PhotoRepository(database).create(
        Photo(id: 'one', path: 'https://example.test/one'),
      );
      await PhotoRepository(database).create(
        Photo(id: 'two', path: 'https://example.test/two'),
      );
      final failing = PhotoRepository(
        database,
        onRelationshipMutation: (stage) async {
          if (stage == RelationshipMutationStage.photoPrimaryWritten) {
            throw StateError('injected relationship failure');
          }
        },
      );

      final first = failing.moveToFootprint('one', 'fp');
      final second = PhotoRepository(database).moveToFootprint('two', 'fp');
      await expectLater(first, throwsStateError);
      await second;

      final footprint = FootprintRepository(database).getById('fp')!;
      expect(footprint.photoIds, ['two']);
      expect(PhotoRepository(database).getById('one')!.footprintId, isNull);
      expect(PhotoRepository(database).getById('two')!.footprintId, 'fp');
    });
  });
}
