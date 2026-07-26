import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_archive_validator.dart';
import 'package:travel_mate/core/services/backup_manifest.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/business_write_coordinator.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';
import 'package:travel_mate/core/services/secure_managed_file.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/guide.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/guide_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory root;
  late Directory supportDirectory;
  late Directory targetPhotosDirectory;
  late Directory outputDirectory;
  late Directory externalDirectory;
  late Map<String, Box<dynamic>> boxes;
  late Box<dynamic> authBox;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('travel_mate_restore_');
    supportDirectory = await Directory(
      p.join(root.path, 'support'),
    ).create(recursive: true);
    targetPhotosDirectory = await Directory(
      p.join(root.path, 'target_support', 'imported_photos'),
    ).create(recursive: true);
    outputDirectory = await Directory(
      p.join(root.path, 'backups'),
    ).create(recursive: true);
    externalDirectory = await Directory(
      p.join(root.path, 'Finder'),
    ).create(recursive: true);
    Hive.init(p.join(root.path, 'hive'));
    boxes = {
      for (final name in _restoreBoxNames)
        name: await Hive.openBox<dynamic>(name),
    };
    authBox = await Hive.openBox<dynamic>(StorageKeys.boxAuth);
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('normal restore maps photos, preserves session scope, and snapshots',
      () async {
    final photoBytes = Uint8List.fromList([0xff, 0xd8, 1, 2, 3, 0xff, 0xd9]);
    final targetPhoto = File(
      p.join(targetPhotosDirectory.path, 'album', 'lake.jpg'),
    );
    await targetPhoto.parent.create(recursive: true);
    await targetPhoto.writeAsBytes(photoBytes);
    final targetHash = sha256.convert(photoBytes).toString();
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
      trips: {
        'trip-new': {
          'id': 'trip-new',
          'footprintIds': ['footprint-new'],
        },
      },
      footprints: {
        'footprint-new': {
          'id': 'footprint-new',
          'tripId': 'trip-new',
          'photoIds': ['photo-new'],
        },
      },
      photos: {
        'photo-new': {
          'id': 'photo-new',
          'path': targetPhoto.path,
          'tripId': 'trip-new',
          'footprintId': 'footprint-new',
          'contentHash': targetHash,
        },
      },
      guides: {
        'guide-new': {'id': 'guide-new', 'title': 'new guide'},
      },
      settings: {
        'theme': 'dark',
        'backup-date': DateTime.utc(2026, 7, 14),
        'backup-bytes': Uint8List.fromList([4, 2]),
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final externalOriginal = File(
      p.join(externalDirectory.path, 'original.jpg'),
    );
    await externalOriginal.writeAsBytes([9, 9, 9]);
    await authBox.putAll({
      'current_session': {'account': 'live-user'},
      'code_live-user': {'code': '123456'},
    });

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isTrue, reason: result.errorDescription);
    expect(result.restoredPhotoCount, 1);
    expect(await result.rollbackSnapshot!.exists(), isTrue);
    await const BackupArchiveValidator().validate(result.rollbackSnapshot!);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isFalse);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('trip-new'), isTrue);
    final restoredPhoto = Map<String, dynamic>.from(
      boxes[StorageKeys.boxPhotos]!.get('photo-new') as Map,
    );
    final expectedPath = p.join(
      supportDirectory.path,
      'imported_photos',
      'album',
      'lake.jpg',
    );
    expect(restoredPhoto['path'], expectedPath);
    expect(await File(expectedPath).readAsBytes(), photoBytes);
    expect(await oldPhoto.exists(), isFalse);
    expect(await externalOriginal.readAsBytes(), [9, 9, 9]);
    expect(authBox.get('current_session'), {'account': 'live-user'});
    expect(authBox.get('code_live-user'), {'code': '123456'});
    expect(
      boxes[StorageKeys.boxSettings]!.get('backup-date'),
      DateTime.utc(2026, 7, 14),
    );
    expect(boxes[StorageKeys.boxSettings]!.get('backup-bytes'), [4, 2]);
  });

  test('external photo restores as explicit unavailable record and loads',
      () async {
    final externalPhoto = File(
      p.join(externalDirectory.path, 'external-only.jpg'),
    );
    await externalPhoto.writeAsBytes([8, 6, 7, 5]);
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
      photos: {
        'external-photo': {
          'id': 'external-photo',
          'path': externalPhoto.path,
          'sourcePath': externalPhoto.path,
          'source': PhotoSource.localFile.name,
        },
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isTrue, reason: result.errorDescription);
    final photo = PhotoRepository(DatabaseService.instance).getById(
      'external-photo',
    );
    expect(photo, isNotNull);
    expect(photo!.path, isEmpty);
    expect(photo.storageState, PhotoStorageState.externalUnavailable);
    expect(photo.isExternalUnavailable, isTrue);
    expect(await externalPhoto.readAsBytes(), [8, 6, 7, 5]);
  });

  test('integrity rejects Hive key/id mismatch before mutation', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'wrong-key': {'id': 'trip-id'},
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.integrity);
    expect(result.errorDescription, contains('does not equal id'));
    expect(result.rollbackAttempted, isFalse);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('integrity rejects one-way Trip, Footprint, and Photo links', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {
          'id': 'trip-new',
          'footprintIds': ['footprint-new'],
        },
      },
      footprints: {
        'footprint-new': {
          'id': 'footprint-new',
          'tripId': null,
          'photoIds': ['photo-new'],
        },
      },
      photos: {
        'photo-new': {
          'id': 'photo-new',
          'footprintId': null,
        },
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.integrity);
    expect(result.errorDescription, contains('not bidirectional'));
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('post-restore checker rereads Hive and rolls back corruption', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {
          'id': 'trip-new',
          'footprintIds': <String>[],
        },
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      onStage: (stage) async {
        if (stage == RestoreExecutionStage.verification) {
          await boxes[StorageKeys.boxTrips]!.put('unexpected', {
            'id': 'unexpected',
          });
        }
      },
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.verification);
    expect(result.rollbackSucceeded, isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('unexpected'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
  });

  test('empty backup clears portable data and remains a valid schema',
      () async {
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isTrue, reason: result.errorDescription);
    for (final name in _restoreBoxNames.where(
      (name) => name != StorageKeys.boxMetadata,
    )) {
      expect(boxes[name], hasLength(0), reason: name);
    }
    expect(
      boxes[StorageKeys.boxMetadata]!.get(
        StorageKeys.metadataDataSchemaVersion,
      ),
      MigrationService.currentDataSchemaVersion,
    );
    expect(
      await Directory(
        p.join(supportDirectory.path, 'imported_photos'),
      ).list().isEmpty,
      isTrue,
    );
  });

  test('corrupt backup is rejected before live data changes', () async {
    final backup = File(
      p.join(outputDirectory.path, 'corrupt.travelmate-backup'),
    );
    await backup.writeAsBytes([1, 2, 3, 4]);
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.validation);
    expect(result.rollbackAttempted, isFalse);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
  });

  test('archive checksum failure is rejected before snapshot or mutation',
      () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {'id': 'trip-new'},
      },
    );
    final archive = ZipDecoder().decodeBytes(await backup.readAsBytes());
    final trips = archive.find('data/trips.json')!.readBytes()!;
    archive.add(ArchiveFile.bytes('data/trips.json', [...trips, 0x20]));
    await backup.writeAsBytes(_encodeStoredArchive(archive));
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.validation);
    expect(result.errorDescription, contains('checksum mismatch'));
    expect(result.rollbackSnapshot, isNull);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('newer schema is rejected before live data changes', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      schemaVersion: MigrationService.currentDataSchemaVersion + 1,
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.validation);
    expect(result.errorDescription, contains('Unsupported data schema'));
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('schema migration failure restores old Hive data and photos', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      schemaVersion: 0,
      trips: {
        'trip-new': {'id': 'trip-new'},
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final service = _service(
      boxes,
      supportDirectory: supportDirectory,
      migrationRunner: (metadata) async => MigrationResult.failure(
        fromVersion: 0,
        schemaVersion: 0,
        error: StateError('injected migration failure'),
      ),
    );

    final result = await service.restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.migration);
    expect(result.rollbackAttempted, isTrue);
    expect(result.rollbackSucceeded, isTrue);
    expect(result.hiveRollbackSucceeded, isTrue);
    expect(result.photoRollbackSucceeded, isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('trip-new'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
  });

  test('missing private photo is rejected before destructive work', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      photos: {
        'photo-new': {
          'id': 'photo-new',
          'path': 'photos/missing.jpg',
        },
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.validation);
    expect(result.errorDescription, contains('missing private file'));
    expect(result.rollbackAttempted, isFalse);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('simulated insufficient disk space aborts before rollback snapshot',
      () async {
    final backup = await _writeFixtureBackup(outputDirectory);
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      capacityGuard: const _NoSpaceCapacityGuard(),
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.diskCapacity);
    expect(result.errorDescription, contains('No space left'));
    expect(result.rollbackSnapshot, isNull);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
  });

  test('mid-restore failure automatically rolls back every changed scope',
      () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {'id': 'trip-new'},
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final externalOriginal = File(
      p.join(externalDirectory.path, 'keep.jpg'),
    );
    await externalOriginal.writeAsBytes([5, 4, 3]);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      onStage: (stage) async {
        if (stage == RestoreExecutionStage.privatePhotos) {
          throw StateError('injected after Hive replacement');
        }
      },
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.privatePhotos);
    expect(result.rollbackAttempted, isTrue);
    expect(result.rollbackSucceeded, isTrue);
    expect(await result.rollbackSnapshot!.exists(), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('trip-new'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
    expect(await externalOriginal.readAsBytes(), [5, 4, 3]);
  });

  test('Hive write failure restores pre-restore Hive and photos', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {'id': 'trip-new'},
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      afterHiveBoxWrite: (boxName) async {
        if (boxName == StorageKeys.boxTrips) {
          throw StateError('injected Hive write failure');
        }
      },
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.hiveData);
    expect(result.rollbackSucceeded, isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('trip-new'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
  });

  test('photo swap failure restores pre-restore Hive and photo directory',
      () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      trips: {
        'trip-new': {'id': 'trip-new'},
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      duringPhotoSwap: () async {
        throw StateError('injected photo swap failure');
      },
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.privatePhotos);
    expect(result.rollbackSucceeded, isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('trip-new'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
  });

  test('photo rollback continues when Hive rollback reports failure', () async {
    final newPhotoBytes = Uint8List.fromList([1, 2, 3, 4]);
    final newPhoto = File(p.join(targetPhotosDirectory.path, 'new.jpg'));
    await newPhoto.writeAsBytes(newPhotoBytes);
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
      photos: {
        'new-photo': {
          'id': 'new-photo',
          'path': newPhoto.path,
          'contentHash': sha256.convert(newPhotoBytes).toString(),
        },
      },
    );
    final oldPhoto = await _seedLiveState(
      boxes,
      supportDirectory: supportDirectory,
    );
    final before = await _captureRestoreDataState(
      boxes,
      supportDirectory: supportDirectory,
    );

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
      migrationRunner: (metadata) async => MigrationResult.failure(
        fromVersion: 1,
        schemaVersion: 1,
        error: StateError('injected migration failure'),
      ),
      afterHiveRollback: () async {
        throw StateError('injected Hive rollback completion failure');
      },
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.hiveRollbackSucceeded, isFalse);
    expect(result.photoRollbackSucceeded, isTrue);
    expect(result.rollbackSucceeded, isFalse);
    expect(boxes[StorageKeys.boxPhotos]!.containsKey('old-photo'), isTrue);
    expect(boxes[StorageKeys.boxPhotos]!.containsKey('new-photo'), isFalse);
    expect(await oldPhoto.readAsBytes(), [7, 7, 7]);
    expect(
      await File(
        p.join(supportDirectory.path, 'imported_photos', 'new.jpg'),
      ).exists(),
      isFalse,
    );
    expect(
      await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      ),
      equals(before),
    );
  });

  test('photo content checksum mismatch is rejected before mutation', () async {
    final backup = await _writeFixtureBackup(
      outputDirectory,
      photos: {
        'photo-new': {
          'id': 'photo-new',
          'path': 'photos/wrong.jpg',
          'contentHash': List.filled(64, '0').join(),
        },
      },
      privatePhotos: const {
        'photos/wrong.jpg': [1, 3, 5, 7],
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);

    expect(result.isSuccess, isFalse);
    expect(result.failureStage, RestoreExecutionStage.photoStaging);
    expect(result.errorDescription, contains('contentHash'));
    expect(result.rollbackAttempted, isFalse);
    expect(boxes[StorageKeys.boxTrips]!.containsKey('old-trip'), isTrue);
  });

  test('duplicate restore is idempotent for boxes and imported photos',
      () async {
    final bytes = Uint8List.fromList([2, 4, 6, 8, 10]);
    final targetPhoto = File(
      p.join(targetPhotosDirectory.path, 'album', 'repeat.jpg'),
    );
    await targetPhoto.parent.create(recursive: true);
    await targetPhoto.writeAsBytes(bytes);
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
      trips: {
        'trip-repeat': {
          'id': 'trip-repeat',
          'footprintIds': <String>[],
        },
      },
      photos: {
        'photo-repeat': {
          'id': 'photo-repeat',
          'path': targetPhoto.path,
          'tripId': 'trip-repeat',
          'contentHash': sha256.convert(bytes).toString(),
        },
      },
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);
    final service = _service(boxes, supportDirectory: supportDirectory);

    final first = await service.restore(backup);
    final second = await service.restore(backup);

    expect(first.isSuccess, isTrue, reason: first.errorDescription);
    expect(second.isSuccess, isTrue, reason: second.errorDescription);
    expect(boxes[StorageKeys.boxTrips], hasLength(1));
    expect(boxes[StorageKeys.boxPhotos], hasLength(1));
    final imported = Directory(
      p.join(supportDirectory.path, 'imported_photos'),
    );
    final files = await imported
        .list(recursive: true, followLinks: false)
        .where((entity) => entity is File)
        .cast<File>()
        .toList();
    expect(files, hasLength(1));
    expect(await files.single.readAsBytes(), bytes);
    expect(
      (await sha256.bind(files.single.openRead()).first).toString(),
      sha256.convert(bytes).toString(),
    );
  });

  test('restart recovery loads repositories and restored photo path', () async {
    final bytes = Uint8List.fromList([3, 1, 4, 1, 5]);
    final targetPhoto = File(
      p.join(targetPhotosDirectory.path, 'restart.jpg'),
    );
    await targetPhoto.writeAsBytes(bytes);
    final trip = Trip(
      id: 'trip-after-restart',
      title: 'Restart trip',
      startDate: DateTime.utc(2026, 7, 1),
      endDate: DateTime.utc(2026, 7, 2),
    );
    final photo = Photo(
      id: 'photo-after-restart',
      path: targetPhoto.path,
      source: PhotoSource.localFile,
      tripId: trip.id,
      contentHash: sha256.convert(bytes).toString(),
    );
    final backup = await _createTargetBackup(
      outputDirectory: outputDirectory,
      targetPhotosDirectory: targetPhotosDirectory,
      boxes: boxes,
      trips: {trip.id: trip.toJson()},
      photos: {photo.id: photo.toJson()},
      settings: {'first_launch': false},
    );
    await _seedLiveState(boxes, supportDirectory: supportDirectory);

    final result = await _service(
      boxes,
      supportDirectory: supportDirectory,
    ).restore(backup);
    expect(result.isSuccess, isTrue, reason: result.errorDescription);

    await Hive.close();
    Hive.init(p.join(root.path, 'hive'));
    boxes = {
      for (final name in _restoreBoxNames)
        name: await Hive.openBox<dynamic>(name),
    };

    final reopenedTrip = TripRepository(DatabaseService.instance).getById(
      trip.id,
    );
    final reopenedPhoto = PhotoRepository(DatabaseService.instance).getById(
      photo.id,
    );
    expect(reopenedTrip?.title, 'Restart trip');
    expect(reopenedPhoto, isNotNull);
    expect(reopenedPhoto!.storageState, PhotoStorageState.available);
    expect(
      reopenedPhoto.path,
      p.join(supportDirectory.path, 'imported_photos', 'restart.jpg'),
    );
    expect(await File(reopenedPhoto.path).readAsBytes(), bytes);
    expect(boxes[StorageKeys.boxSettings]!.get('first_launch'), isFalse);
    expect(
      boxes[StorageKeys.boxMetadata]!.get(
        StorageKeys.metadataMigrationStatus,
      ),
      MigrationStatus.completed.storedValue,
    );
  });

  test('managed restore roots reject symlinks and traversal', () async {
    final backup = await _writeFixtureBackup(outputDirectory);
    final sentinel = File(p.join(externalDirectory.path, 'sentinel.txt'));
    await sentinel.writeAsString('keep');

    for (final name in const [
      RestoreExecutionService.operationDirectoryName,
      RestoreExecutionService.rollbackDirectoryName,
      'imported_photos',
    ]) {
      final path = p.join(supportDirectory.path, name);
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await Directory(path).delete(recursive: true);
      }
      final link = Link(path);
      await link.create(externalDirectory.path);

      final result = await _service(
        boxes,
        supportDirectory: supportDirectory,
      ).restore(backup);

      expect(result.isSuccess, isFalse, reason: name);
      expect(result.failureStage, RestoreExecutionStage.validation);
      expect(result.errorDescription, contains('symbolic link'));
      expect(await sentinel.readAsString(), 'keep');
      await link.delete();
    }

    final traversal = Directory(
      p.join(supportDirectory.path, '..', p.basename(externalDirectory.path)),
    );
    final traversalResult = await RestoreExecutionService(
      boxes: boxes,
      applicationSupportDirectoryResolver: () async => traversal,
    ).restore(backup);
    expect(traversalResult.isSuccess, isFalse);
    expect(traversalResult.errorDescription, contains('.. segments'));
    expect(await sentinel.readAsString(), 'keep');
  });

  test('real repositories are blocked during restore and resume afterward',
      () async {
    final backup = await _writeFixtureBackup(outputDirectory);
    await _seedLiveState(boxes, supportDirectory: supportDirectory);
    final coordinator = DatabaseService.instance.businessWrites;
    final barrierHeld = Completer<void>();
    final releaseRestore = Completer<void>();
    final service = _service(
      boxes,
      supportDirectory: supportDirectory,
      businessWrites: coordinator,
      onStage: (stage) async {
        if (stage == RestoreExecutionStage.writeSuspension) {
          barrierHeld.complete();
          await releaseRestore.future;
        }
      },
    );
    final restoreFuture = service.restore(backup);
    await barrierHeld.future;

    final tripRepository = TripRepository(DatabaseService.instance);
    final footprintRepository = FootprintRepository(DatabaseService.instance);
    final photoRepository = PhotoRepository(DatabaseService.instance);
    final guideRepository = GuideRepository(DatabaseService.instance);
    await expectLater(
      tripRepository.create(
        Trip(
          id: 'blocked-trip',
          title: 'blocked',
          startDate: DateTime.utc(2026, 7, 1),
          endDate: DateTime.utc(2026, 7, 1),
        ),
      ),
      throwsA(isA<BusinessWritesSuspendedException>()),
    );
    await expectLater(
      footprintRepository.create(
        Footprint(id: 'blocked-footprint', name: 'blocked', lat: 1, lng: 2),
      ),
      throwsA(isA<BusinessWritesSuspendedException>()),
    );
    await expectLater(
      photoRepository.create(
        Photo(id: 'blocked-photo', path: 'https://example.test/blocked.jpg'),
      ),
      throwsA(isA<BusinessWritesSuspendedException>()),
    );
    await expectLater(
      guideRepository.create(
        Guide(id: 'blocked-guide', title: 'blocked', content: 'blocked'),
      ),
      throwsA(isA<BusinessWritesSuspendedException>()),
    );

    releaseRestore.complete();
    final result = await restoreFuture;
    expect(result.isSuccess, isTrue, reason: result.errorDescription);

    await tripRepository.create(
      Trip(
        id: 'resumed-trip',
        title: 'resumed',
        startDate: DateTime.utc(2026, 7, 1),
        endDate: DateTime.utc(2026, 7, 1),
      ),
    );
    await footprintRepository.create(
      Footprint(id: 'resumed-footprint', name: 'resumed', lat: 1, lng: 2),
    );
    await photoRepository.create(
      Photo(id: 'resumed-photo', path: 'https://example.test/resumed.jpg'),
    );
    await guideRepository.create(
      Guide(id: 'resumed-guide', title: 'resumed', content: 'resumed'),
    );
    expect(tripRepository.getById('resumed-trip'), isNotNull);
    expect(footprintRepository.getById('resumed-footprint'), isNotNull);
    expect(photoRepository.getById('resumed-photo'), isNotNull);
    expect(guideRepository.getById('resumed-guide'), isNotNull);
  });

  test('write suspension drains in-flight work and rejects new mutations',
      () async {
    final coordinator = BusinessWriteCoordinator();
    final entered = Completer<void>();
    final release = Completer<void>();
    final write = coordinator.run(() async {
      entered.complete();
      await release.future;
      return 1;
    });
    await entered.future;
    final suspensionFuture = coordinator.suspend();
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.isSuspended, isTrue);
    await expectLater(
      coordinator.run(() async => 2),
      throwsA(isA<BusinessWritesSuspendedException>()),
    );
    release.complete();
    final suspension = await suspensionFuture;
    expect(await write, 1);
    suspension.release();
    expect(await coordinator.run(() async => 3), 3);
  });

  test(
    'prepared Preview and Execution use one managed archive copy',
    () async {
      final preparedPhoto = File(
        p.join(targetPhotosDirectory.path, 'prepared', 'photo.jpg'),
      );
      await preparedPhoto.parent.create(recursive: true);
      final preparedPhotoBytes = [0xff, 0xd8, 4, 5, 6, 0xff, 0xd9];
      await preparedPhoto.writeAsBytes(preparedPhotoBytes, flush: true);
      final backup = await _createTargetBackup(
        outputDirectory: outputDirectory,
        targetPhotosDirectory: targetPhotosDirectory,
        boxes: boxes,
        trips: {
          'prepared-trip': {'id': 'prepared-trip'},
        },
        photos: {
          'prepared-photo': {
            'id': 'prepared-photo',
            'path': preparedPhoto.path,
            'contentHash': sha256.convert(preparedPhotoBytes).toString(),
          },
        },
      );
      final documents = await Directory(
        p.join(externalDirectory.path, 'Documents'),
      ).create();
      final documentsBackup = await backup.rename(
        p.join(documents.path, p.basename(backup.path)),
      );
      final sourceHash =
          sha256.convert(await documentsBackup.readAsBytes()).toString();
      final sourceStat = await documentsBackup.stat();
      await _seedLiveState(boxes, supportDirectory: supportDirectory);
      final operations = ManagedOperationLeaseRegistry();
      final hooks = SecureFileSyscallTestHooks()
        ..deniedOpenPaths[documents.path] = 1;
      final session = await RestorePreviewService(
        applicationSupportDirectoryResolver: () async => supportDirectory,
        businessWrites: BusinessWriteCoordinator(),
        managedOperations: operations,
        secureFiles: SecureManagedFileAccess(testHooks: hooks),
        operationIdFactory: () => 'prepared-restore',
      ).prepareSelectedLeaf(documentsBackup);
      final managedPath = session.managedBackup.path;

      final result = await _service(
        boxes,
        supportDirectory: supportDirectory,
      ).restorePrepared(session);

      expect(result.isSuccess, isTrue, reason: result.errorDescription);
      expect(
        boxes[StorageKeys.boxTrips]!.containsKey('prepared-trip'),
        isTrue,
      );
      final restoredPhoto = Map<String, dynamic>.from(
        boxes[StorageKeys.boxPhotos]!.get('prepared-photo') as Map,
      );
      expect(
        await File(restoredPhoto['path'] as String).readAsBytes(),
        preparedPhotoBytes,
      );
      expect(await File(managedPath).exists(), isFalse);
      expect(operations.snapshotActiveOperations(), isEmpty);
      expect(hooks.openedPaths, isNot(contains(documents.path)));
      final after = await documentsBackup.stat();
      expect(after.size, sourceStat.size);
      expect(after.modified, sourceStat.modified);
      expect(
        sha256.convert(await documentsBackup.readAsBytes()).toString(),
        sourceHash,
      );
    },
    skip: !Platform.isMacOS,
  );

  test(
    'prepared restore rejects managed archive mutation before Hive changes',
    () async {
      final backup = await _createTargetBackup(
        outputDirectory: outputDirectory,
        targetPhotosDirectory: targetPhotosDirectory,
        boxes: boxes,
        trips: {
          'untrusted-trip': {'id': 'untrusted-trip'},
        },
      );
      await _seedLiveState(boxes, supportDirectory: supportDirectory);
      final before = await _captureRestoreDataState(
        boxes,
        supportDirectory: supportDirectory,
      );
      final operations = ManagedOperationLeaseRegistry();
      final session = await RestorePreviewService(
        applicationSupportDirectoryResolver: () async => supportDirectory,
        businessWrites: BusinessWriteCoordinator(),
        managedOperations: operations,
        operationIdFactory: () => 'mutated-prepared-restore',
      ).prepareSelectedLeaf(backup);
      await session.managedBackup.writeAsBytes(
        [0],
        mode: FileMode.append,
        flush: true,
      );

      final result = await _service(
        boxes,
        supportDirectory: supportDirectory,
      ).restorePrepared(session);

      expect(result.isSuccess, isFalse);
      expect(result.failureStage, RestoreExecutionStage.validation);
      expect(result.rollbackAttempted, isFalse);
      expect(
        await _captureRestoreDataState(
          boxes,
          supportDirectory: supportDirectory,
        ),
        before,
      );
      expect(operations.snapshotActiveOperations(), isEmpty);
      expect(await session.operationDirectory.exists(), isFalse);
    },
    skip: !Platform.isMacOS,
  );
}

RestoreExecutionService _service(
  Map<String, Box<dynamic>> boxes, {
  required Directory supportDirectory,
  BusinessWriteCoordinator? businessWrites,
  RestoreCapacityGuard capacityGuard = const DefaultRestoreCapacityGuard(),
  RestoreMigrationRunner? migrationRunner,
  RestoreStageHook? onStage,
  RestoreHiveBoxWriteHook? afterHiveBoxWrite,
  RestoreFaultHook? duringPhotoSwap,
  RestoreFaultHook? afterHiveRollback,
}) {
  return RestoreExecutionService(
    boxes: boxes,
    applicationSupportDirectoryResolver: () async => supportDirectory,
    businessWrites: businessWrites ?? BusinessWriteCoordinator(),
    capacityGuard: capacityGuard,
    migrationRunner: migrationRunner,
    onStage: onStage,
    afterHiveBoxWrite: afterHiveBoxWrite,
    duringPhotoSwap: duringPhotoSwap,
    afterHiveRollback: afterHiveRollback,
    clock: () => DateTime.utc(2026, 7, 15, 9),
  );
}

Future<File> _seedLiveState(
  Map<String, Box<dynamic>> boxes, {
  required Directory supportDirectory,
}) async {
  await _clearBoxes(boxes);
  await _initializeCurrentMetadata(boxes[StorageKeys.boxMetadata]!);
  final imported = await Directory(
    p.join(supportDirectory.path, 'imported_photos'),
  ).create(recursive: true);
  final oldPhoto = File(p.join(imported.path, 'old.jpg'));
  await oldPhoto.writeAsBytes([7, 7, 7]);
  await boxes[StorageKeys.boxTrips]!.put('old-trip', {'id': 'old-trip'});
  await boxes[StorageKeys.boxPhotos]!.put('old-photo', {
    'id': 'old-photo',
    'path': oldPhoto.path,
  });
  await boxes[StorageKeys.boxSettings]!.put('old-setting', true);
  return oldPhoto;
}

Future<File> _createTargetBackup({
  required Directory outputDirectory,
  required Directory targetPhotosDirectory,
  required Map<String, Box<dynamic>> boxes,
  Map<Object, Object?> trips = const {},
  Map<Object, Object?> footprints = const {},
  Map<Object, Object?> photos = const {},
  Map<Object, Object?> guides = const {},
  Map<Object, Object?> settings = const {},
}) async {
  await _clearBoxes(boxes);
  await _initializeCurrentMetadata(boxes[StorageKeys.boxMetadata]!);
  await boxes[StorageKeys.boxTrips]!.putAll(trips);
  await boxes[StorageKeys.boxFootprints]!.putAll(footprints);
  await boxes[StorageKeys.boxPhotos]!.putAll(photos);
  await boxes[StorageKeys.boxGuides]!.putAll(guides);
  await boxes[StorageKeys.boxSettings]!.putAll(settings);
  final file = File(
    p.join(
      outputDirectory.path,
      'target-${DateTime.now().microsecondsSinceEpoch}.travelmate-backup',
    ),
  );
  await BackupService(
    tripsBox: boxes[StorageKeys.boxTrips],
    footprintsBox: boxes[StorageKeys.boxFootprints],
    photosBox: boxes[StorageKeys.boxPhotos],
    guidesBox: boxes[StorageKeys.boxGuides],
    settingsBox: boxes[StorageKeys.boxSettings],
    metadataBox: boxes[StorageKeys.boxMetadata],
    applicationSupportDirectoryResolver: () async =>
        targetPhotosDirectory.parent,
    importedPhotosDirectoryResolver: () async => targetPhotosDirectory,
    clock: () => DateTime.utc(2026, 7, 15, 8, 30),
  ).createBackup(destination: file, appVersion: '0.1.1+2');
  return file;
}

Future<void> _clearBoxes(Map<String, Box<dynamic>> boxes) async {
  for (final box in boxes.values) {
    await box.clear();
  }
}

Future<void> _initializeCurrentMetadata(Box<dynamic> metadata) async {
  await metadata.putAll({
    StorageKeys.metadataDataSchemaVersion:
        MigrationService.currentDataSchemaVersion,
    StorageKeys.metadataBackupFormatVersion:
        MigrationService.currentBackupFormatVersion,
    StorageKeys.metadataMigrationStatus: MigrationStatus.completed.storedValue,
    StorageKeys.metadataLastMigration: {
      'status': MigrationStatus.completed.storedValue,
    },
  });
}

Future<Map<String, Object?>> _captureRestoreDataState(
  Map<String, Box<dynamic>> boxes, {
  required Directory supportDirectory,
}) async {
  final hive = <String, Object?>{
    for (final name in _restoreBoxNames)
      name: <Object?, Object?>{
        for (final key in boxes[name]!.keys)
          _cloneTestValue(key): _cloneTestValue(boxes[name]!.get(key)),
      },
  };
  final photoFiles = <String, Object?>{};
  final importedPhotos = Directory(
    p.join(supportDirectory.path, 'imported_photos'),
  );
  if (await importedPhotos.exists()) {
    await for (final entity in importedPhotos.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) {
        photoFiles[p.relative(entity.path, from: importedPhotos.path)] =
            await entity.readAsBytes();
      }
    }
  }
  return {'hive': hive, 'importedPhotos': photoFiles};
}

Object? _cloneTestValue(Object? value) {
  if (value is Uint8List) return Uint8List.fromList(value);
  if (value is List) return value.map(_cloneTestValue).toList();
  if (value is Map) {
    return value.map(
      (key, item) => MapEntry(_cloneTestValue(key), _cloneTestValue(item)),
    );
  }
  return value;
}

Future<File> _writeFixtureBackup(
  Directory directory, {
  int schemaVersion = MigrationService.currentDataSchemaVersion,
  Map<Object, Object?> trips = const {},
  Map<Object, Object?> footprints = const {},
  Map<Object, Object?> photos = const {},
  Map<Object, Object?> guides = const {},
  Map<Object, Object?> settings = const {},
  Map<String, List<int>> privatePhotos = const {},
}) async {
  final metadata = <Object, Object?>{
    StorageKeys.metadataDataSchemaVersion: schemaVersion,
    StorageKeys.metadataBackupFormatVersion:
        MigrationService.currentBackupFormatVersion,
  };
  final payload = <String, Uint8List>{
    'data/trips.json': _documentBytes(StorageKeys.boxTrips, trips),
    'data/footprints.json': _documentBytes(
      StorageKeys.boxFootprints,
      footprints,
    ),
    'data/photos.json': _documentBytes(StorageKeys.boxPhotos, photos),
    'data/guides.json': _documentBytes(StorageKeys.boxGuides, guides),
    'data/settings.json': _documentBytes(StorageKeys.boxSettings, settings),
    'data/metadata.json': _documentBytes(StorageKeys.boxMetadata, metadata),
    for (final item in privatePhotos.entries)
      item.key: Uint8List.fromList(item.value),
  };
  var manifest = BackupManifest(
    backupFormatVersion: MigrationService.currentBackupFormatVersion,
    dataSchemaVersion: schemaVersion,
    appVersion: '0.1.1+2',
    createdAt: DateTime.utc(2026, 7, 15, 8, 30),
    tripCount: trips.length,
    footprintCount: footprints.length,
    photoCount: photos.length,
    checksum: 'pending',
  );
  manifest = manifest.copyWithChecksum(
    BackupChecksum.compute(manifest: manifest, payloadEntries: payload),
  );
  final archive = Archive()
    ..add(ArchiveFile.bytes('manifest.json', _jsonBytes(manifest.toJson())))
    ..add(ArchiveFile.directory('data/'))
    ..add(ArchiveFile.directory('photos/'));
  for (final item in payload.entries) {
    archive.add(ArchiveFile.bytes(item.key, item.value));
  }
  final file = File(
    p.join(
      directory.path,
      'fixture-${DateTime.now().microsecondsSinceEpoch}.travelmate-backup',
    ),
  );
  await file.writeAsBytes(_encodeStoredArchive(archive), flush: true);
  return file;
}

List<int> _encodeStoredArchive(Archive archive) {
  for (final entry in archive) {
    entry.compression = CompressionType.none;
  }
  return ZipEncoder().encodeBytes(archive);
}

Uint8List _documentBytes(String box, Map<Object, Object?> entries) {
  return _jsonBytes({
    'box': box,
    'entries': [
      for (final item in entries.entries)
        {'key': item.key, 'value': item.value},
    ],
  });
}

Uint8List _jsonBytes(Object value) => Uint8List.fromList(
      utf8.encode('${jsonEncode(value)}\n'),
    );

class _NoSpaceCapacityGuard implements RestoreCapacityGuard {
  const _NoSpaceCapacityGuard();

  @override
  Future<void> ensureAvailable({
    required Directory workspace,
    required int requiredBytes,
  }) {
    throw const FileSystemException('No space left on device');
  }
}

const _restoreBoxNames = <String>[
  StorageKeys.boxTrips,
  StorageKeys.boxFootprints,
  StorageKeys.boxPhotos,
  StorageKeys.boxGuides,
  StorageKeys.boxSettings,
  StorageKeys.boxMetadata,
];
