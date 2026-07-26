import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_reader.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/data_reset_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/imported_photo_storage_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/private_photo_import_service.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_integrity_checker.dart';
import 'package:travel_mate/core/services/trip_suggestion_review_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/relationship_mutation_store.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory root;
  late Directory support;
  late Directory importedPhotos;
  late Directory output;
  late DatabaseService database;
  late Map<String, Box<dynamic>> boxes;
  late BackupService Function() backupService;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('backup_snapshot_race_');
    support = await Directory(p.join(root.path, 'support')).create();
    importedPhotos = Directory(p.join(support.path, 'imported_photos'));
    output = await Directory(p.join(root.path, 'output')).create();
    Hive.init(p.join(root.path, 'hive'));
    for (final name in StorageKeys.managedBoxNames) {
      await Hive.openBox<dynamic>(name);
    }
    database = DatabaseService.instance;
    boxes = {
      for (final name in _backupBoxNames) name: Hive.box<dynamic>(name),
    };
    await boxes[StorageKeys.boxMetadata]!.putAll({
      StorageKeys.metadataDataSchemaVersion:
          MigrationService.currentDataSchemaVersion,
      StorageKeys.metadataBackupFormatVersion:
          MigrationService.currentBackupFormatVersion,
      StorageKeys.metadataMigrationStatus:
          MigrationStatus.completed.storedValue,
      StorageKeys.metadataLastMigration: {
        'status': MigrationStatus.completed.storedValue,
      },
    });
    backupService = () => BackupService(
          tripsBox: boxes[StorageKeys.boxTrips],
          footprintsBox: boxes[StorageKeys.boxFootprints],
          photosBox: boxes[StorageKeys.boxPhotos],
          guidesBox: boxes[StorageKeys.boxGuides],
          settingsBox: boxes[StorageKeys.boxSettings],
          metadataBox: boxes[StorageKeys.boxMetadata],
          applicationSupportDirectoryResolver: () async => support,
          importedPhotosDirectoryResolver: () async => importedPhotos,
          businessWrites: database.businessWrites,
        );
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('A: Backup waits across Footprint primary write and Photo reverse link',
      () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    await PhotoRepository(database).create(_photo('photo-1'));
    final footprints = FootprintRepository(
      database,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.footprintPrimaryWritten) {
          entered.complete();
          await release.future;
        }
      },
    );
    final relationFuture = footprints.create(
      _footprint('footprint-1', photoIds: const ['photo-1']),
    );
    await entered.future;

    final destination = _destination(output, 'footprint-photo');
    var backupCompleted = false;
    final backupFuture = backupService().createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    unawaited(backupFuture.then((_) => backupCompleted = true));
    await _waitFor(() => database.businessWrites.isSuspended);

    expect(database.businessWrites.isSuspended, isTrue);
    expect(backupCompleted, isFalse);
    expect(await destination.exists(), isFalse);
    final midPhoto = PhotoRepository(database).getById('photo-1')!;
    expect(midPhoto.footprintId, isNull);

    release.complete();
    await relationFuture;
    await backupFuture;

    final read = await const BackupReader().read(destination);
    _validateReadPayload(read);
    final footprint = _record(read.data.footprints, 'footprint-1');
    final photo = _record(read.data.photos, 'photo-1');
    expect(footprint['photoIds'], ['photo-1']);
    expect(photo['footprintId'], 'footprint-1');
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test(
      'B: Backup waits across suggestion Trip write and Footprint reverse link',
      () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    await FootprintRepository(database).create(_footprint('footprint-1'));
    final trips = TripRepository(
      database,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.tripPrimaryWritten) {
          entered.complete();
          await release.future;
        }
      },
    );
    final relationFuture =
        const TripSuggestionCommitService().createConfirmedTrip(
      confirmation: TripSuggestionConfirmation(
        title: 'reviewed trip',
        footprintIds: const ['footprint-1'],
        startDate: DateTime(2026, 7, 1),
        endDate: DateTime(2026, 7, 2),
        destinations: const ['reviewed destination'],
        usedExplicitDateRange: true,
      ),
      tripRepository: trips,
    );
    await entered.future;

    final destination = _destination(output, 'trip-footprint');
    var backupCompleted = false;
    final backupFuture = backupService().createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    unawaited(backupFuture.then((_) => backupCompleted = true));
    await _waitFor(() => database.businessWrites.isSuspended);

    expect(database.businessWrites.isSuspended, isTrue);
    expect(backupCompleted, isFalse);
    expect(await destination.exists(), isFalse);
    expect(
      FootprintRepository(database).getById('footprint-1')!.tripId,
      isNull,
    );

    release.complete();
    final createdTrip = await relationFuture;
    await backupFuture;

    final read = await const BackupReader().read(destination);
    _validateReadPayload(read);
    final trip = _record(read.data.trips, createdTrip.id);
    final footprint = _record(read.data.footprints, 'footprint-1');
    expect(trip['footprintIds'], ['footprint-1']);
    expect(footprint['tripId'], createdTrip.id);
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('C: Backup waits between private copy and Photo record creation',
      () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final source = File(p.join(root.path, 'Finder', 'source.jpg'));
    await source.create(recursive: true);
    await source.writeAsBytes([1, 3, 5, 7, 9]);
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
    );
    final importer = PrivatePhotoImportService(
      databaseService: database,
      photoStorage: storage,
      onStage: (stage) async {
        if (stage == PrivatePhotoImportStage.privateFileCopied) {
          entered.complete();
          await release.future;
        }
      },
    );
    final importFuture = importer.importFile(
      source: source,
      preferredFileName: 'source.jpg',
      photoRepository: PhotoRepository(database, photoStorage: storage),
      duplicateQuery: PrivatePhotoDuplicateQuery(sourcePath: source.path),
      buildPhoto: (facts) => Photo(
        id: 'photo-1',
        path: facts.storedPath,
        source: PhotoSource.localFile,
        sourcePath: facts.sourcePath,
        fileSize: facts.fileSize,
        sourceModifiedAt: facts.sourceModifiedAt,
        contentHash: facts.contentHash,
      ),
    );
    await entered.future;

    expect(importedPhotos.listSync(), hasLength(1));
    expect(database.photos.get('photo-1'), isNull);
    final destination = _destination(output, 'private-import');
    var backupCompleted = false;
    final backupFuture = backupService().createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    unawaited(backupFuture.then((_) => backupCompleted = true));
    await _waitFor(() => database.businessWrites.isSuspended);

    expect(database.businessWrites.isSuspended, isTrue);
    expect(backupCompleted, isFalse);
    expect(await destination.exists(), isFalse);

    release.complete();
    final imported = await importFuture;
    expect(imported.isDuplicate, isFalse);
    await backupFuture;

    final read = await const BackupReader().read(destination);
    _validateReadPayload(read);
    expect(read.data.photos, hasLength(1));
    expect(read.privatePhotos, hasLength(1));
    expect(read.privatePhotos.single.sizeBytes, 5);
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test(
      'D/E: failed Photo create removes the copy, compensates Hive, and releases all operations',
      () async {
    await FootprintRepository(database).create(_footprint('footprint-1'));
    final source = File(p.join(root.path, 'Finder', 'failure.jpg'));
    await source.create(recursive: true);
    await source.writeAsBytes([2, 4, 6, 8]);
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
    );
    final failingPhotos = PhotoRepository(
      database,
      photoStorage: storage,
      onRelationshipMutation: (stage) async {
        if (stage == RelationshipMutationStage.photoPrimaryWritten) {
          throw StateError('injected PhotoRepository create failure');
        }
      },
    );
    final importer = PrivatePhotoImportService(
      databaseService: database,
      photoStorage: storage,
    );

    await expectLater(
      importer.importFile(
        source: source,
        preferredFileName: 'failure.jpg',
        photoRepository: failingPhotos,
        duplicateQuery: PrivatePhotoDuplicateQuery(sourcePath: source.path),
        buildPhoto: (facts) => Photo(
          id: 'photo-failure',
          path: facts.storedPath,
          source: PhotoSource.localFile,
          sourcePath: facts.sourcePath,
          fileSize: facts.fileSize,
          sourceModifiedAt: facts.sourceModifiedAt,
          contentHash: facts.contentHash,
          footprintId: 'footprint-1',
        ),
      ),
      throwsStateError,
    );

    expect(database.photos.get('photo-failure'), isNull);
    expect(
      FootprintRepository(database).getById('footprint-1')!.photoIds,
      isEmpty,
    );
    expect(
      await importedPhotos.exists()
          ? importedPhotos.listSync()
          : const <FileSystemEntity>[],
      isEmpty,
    );
    expect(database.businessWrites.isSuspended, isFalse);

    final destination = _destination(output, 'after-import-failure');
    await backupService().createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    final restore = RestoreExecutionService(
      boxes: boxes,
      applicationSupportDirectoryResolver: () async => support,
      businessWrites: database.businessWrites,
    );
    final restoreResult = await restore.restore(destination);
    expect(
      restoreResult.isSuccess,
      isTrue,
      reason: restoreResult.errorDescription,
    );

    final reset = DataResetService(
      stores: [
        for (final entry in boxes.entries)
          HiveDataResetStore(entry.key, entry.value),
      ],
      fileSystem: const _NoopResetFileSystem(),
      businessWrites: database.businessWrites,
      schemaStateInitializer: () async {},
    );
    final resetResult = await reset.reset(preview: await reset.preview());
    expect(resetResult.isSuccess, isTrue);
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('failed private-file compensation reports its residual path', () async {
    final source = File(p.join(root.path, 'Finder', 'cleanup-failure.jpg'));
    await source.create(recursive: true);
    await source.writeAsBytes([11, 12, 13]);
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
    );
    final importer = PrivatePhotoImportService(
      databaseService: database,
      photoStorage: storage,
      onStage: (stage) async {
        if (stage == PrivatePhotoImportStage.photoRecordCreated) {
          await Process.run('/bin/chmod', ['500', importedPhotos.path]);
          throw StateError('injected failure after Photo record creation');
        }
      },
    );

    PrivatePhotoImportException? captured;
    try {
      await importer.importFile(
        source: source,
        preferredFileName: 'cleanup-failure.jpg',
        photoRepository: PhotoRepository(database, photoStorage: storage),
        duplicateQuery: PrivatePhotoDuplicateQuery(sourcePath: source.path),
        buildPhoto: (facts) => Photo(
          id: 'cleanup-failure',
          path: facts.storedPath,
          source: PhotoSource.localFile,
          sourcePath: facts.sourcePath,
          fileSize: facts.fileSize,
          sourceModifiedAt: facts.sourceModifiedAt,
          contentHash: facts.contentHash,
        ),
      );
      fail('Expected compensation cleanup failure.');
    } on PrivatePhotoImportException catch (error) {
      captured = error;
    } finally {
      if (await importedPhotos.exists()) {
        await Process.run('/bin/chmod', ['700', importedPhotos.path]);
      }
    }

    expect(captured, isNotNull);
    expect(captured.residualPath, isNotNull);
    expect(await File(captured.residualPath!).exists(), isTrue);
    expect(database.photos.get('cleanup-failure'), isNull);
    expect(database.businessWrites.isSuspended, isFalse);
  });
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Timed out waiting for coordinator suspension.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

const _backupBoxNames = <String>[
  StorageKeys.boxTrips,
  StorageKeys.boxFootprints,
  StorageKeys.boxPhotos,
  StorageKeys.boxGuides,
  StorageKeys.boxSettings,
  StorageKeys.boxMetadata,
];

File _destination(Directory output, String name) => File(
      p.join(output.path, '$name${BackupService.fileExtension}'),
    );

Map<Object?, Object?> _record(List<BackupEntry> entries, String id) =>
    Map<Object?, Object?>.from(
      entries.singleWhere((entry) => entry.key == id).value! as Map,
    );

void _validateReadPayload(BackupReadResult read) {
  const RestoreIntegrityChecker().validatePayload({
    StorageKeys.boxTrips: read.data.trips,
    StorageKeys.boxFootprints: read.data.footprints,
    StorageKeys.boxPhotos: read.data.photos,
    StorageKeys.boxGuides: read.data.guides,
    StorageKeys.boxSettings: read.data.settings,
    StorageKeys.boxMetadata: read.data.metadata,
  });
}

Photo _photo(String id) => Photo(
      id: id,
      path: 'https://example.test/$id.jpg',
      source: PhotoSource.network,
    );

Footprint _footprint(String id, {List<String> photoIds = const []}) =>
    Footprint(
      id: id,
      name: id,
      lat: 30,
      lng: 120,
      photoIds: photoIds,
    );

class _NoopResetFileSystem implements DataResetFileSystemAdapter {
  const _NoopResetFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      DataResetFileSystemResult.empty;
}
