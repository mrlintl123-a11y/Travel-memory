import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/data_reset_service.dart';
import 'package:travel_mate/core/services/imported_photo_storage_service.dart';
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';
import 'package:travel_mate/core/services/private_photo_import_service.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory root;
  late Directory support;
  late DatabaseService database;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('photo-lifecycle-');
    support = await Directory(p.join(root.path, 'support')).create();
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

  test('unsafe quarantine operation ID cannot escape or create a directory',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
      managedOperations: operations,
    );
    final copy = await storage.importBytesWithResult(
      Uint8List.fromList([7, 7, 1]),
      preferredFileName: 'unsafe-id.jpg',
    );
    final sentinel = File(p.join(support.path, 'outside'))
      ..writeAsStringSync('do-not-touch');

    await expectLater(
      storage.quarantineIfLastReference(
        copy.path,
        remainingReferencedPaths: const [],
        operationId: '../outside',
      ),
      throwsArgumentError,
    );
    expect(await File(copy.path).exists(), isTrue);
    expect(await sentinel.readAsString(), 'do-not-touch');
    expect(
      await Directory(
        p.join(support.path, 'photo_delete_quarantine'),
      ).exists(),
      isFalse,
    );
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('quarantine directory creation failure releases its acquired lease',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
      managedOperations: operations,
    );
    final copy = await storage.importBytesWithResult(
      Uint8List.fromList([8, 8, 2]),
      preferredFileName: 'create-failure.jpg',
    );
    final quarantineRoot = await Directory(
      p.join(support.path, 'photo_delete_quarantine'),
    ).create();
    final blocker = File(p.join(quarantineRoot.path, 'blocked-operation'));
    await blocker.writeAsString('not-a-directory');

    await expectLater(
      storage.quarantineIfLastReference(
        copy.path,
        remainingReferencedPaths: const [],
        operationId: 'blocked-operation',
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(copy.path).exists(), isTrue);
    expect(await blocker.readAsString(), 'not-a-directory');
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('quarantine cleanup never deletes a Restore replacement active file',
      () async {
    final discardEntered = Completer<void>();
    final allowDiscard = Completer<void>();
    final storage = _PausingQuarantineStorage(
      baseDirectoryResolver: () async => support,
      discardEntered: discardEntered,
      allowDiscard: allowDiscard,
    );
    final copy = await storage.importBytesWithResult(
      Uint8List.fromList([1, 2, 3, 4]),
      preferredFileName: 'same.jpg',
    );
    final repository = PhotoRepository(database, photoStorage: storage);
    await repository.create(
      Photo(
        id: 'old-record',
        path: copy.path,
        contentHash: copy.contentHash,
      ),
    );

    final deletion = repository.delete('old-record');
    await discardEntered.future;
    expect(database.photos.get('old-record'), isNull);
    expect(await File(copy.path).exists(), isFalse);

    // Simulate Restore's protected photo swap installing a new active file at
    // the former path while old cleanup is paused outside the write scope.
    final restoreSuspension = await database.businessWrites.suspend();
    await File(copy.path).writeAsBytes([9, 8, 7], flush: true);
    restoreSuspension.release();

    allowDiscard.complete();
    await deletion;
    expect(await File(copy.path).readAsBytes(), [9, 8, 7]);
    final quarantine = Directory(
      p.join(support.path, 'photo_delete_quarantine'),
    );
    expect(
      await quarantine.exists()
          ? await quarantine.list(recursive: true).isEmpty
          : true,
      isTrue,
    );
  });

  test('active quarantine lease rejects Reset before Hive or files change',
      () async {
    final discardEntered = Completer<void>();
    final allowDiscard = Completer<void>();
    final operations = ManagedOperationLeaseRegistry();
    final storage = _PausingQuarantineStorage(
      baseDirectoryResolver: () async => support,
      managedOperations: operations,
      discardEntered: discardEntered,
      allowDiscard: allowDiscard,
    );
    final copy = await storage.importBytesWithResult(
      Uint8List.fromList([4, 3, 2, 1]),
      preferredFileName: 'leased.jpg',
    );
    final repository = PhotoRepository(database, photoStorage: storage);
    await repository.create(
      Photo(
        id: 'leased-record',
        path: copy.path,
        contentHash: copy.contentHash,
      ),
    );
    final deletion = repository.delete('leased-record');
    await discardEntered.future;

    final resetStore = _RecordingStore();
    final reset = DataResetService(
      stores: [resetStore],
      fileSystem: const _NoopResetFileSystem(),
      businessWrites: database.businessWrites,
      managedOperations: operations,
      schemaStateInitializer: () async {},
    );
    final rejected = await reset.reset(preview: await reset.preview());
    expect(rejected.isSuccess, isFalse);
    expect(
      rejected.failures.single.stage,
      DataResetFailureStage.activeOperations,
    );
    expect(resetStore.clearCount, 0);
    expect(
      operations.snapshotActiveOperations().single.type,
      ManagedOperationType.photoDeleteQuarantine,
    );

    allowDiscard.complete();
    await deletion;
    expect(operations.snapshotActiveOperations(), isEmpty);
    final completed = await reset.reset(preview: await reset.preview());
    expect(completed.isSuccess, isTrue);
    expect(resetStore.clearCount, 1);
  });

  test('quarantine cleanup failure releases its lease and keeps residue',
      () async {
    final discardEntered = Completer<void>();
    final allowDiscard = Completer<void>();
    final operations = ManagedOperationLeaseRegistry();
    final storage = _PausingQuarantineStorage(
      baseDirectoryResolver: () async => support,
      managedOperations: operations,
      discardEntered: discardEntered,
      allowDiscard: allowDiscard,
    );
    final copy = await storage.importBytesWithResult(
      Uint8List.fromList([1, 3, 3, 7]),
      preferredFileName: 'cleanup-failure.jpg',
    );
    final repository = PhotoRepository(database, photoStorage: storage);
    await repository.create(
      Photo(
        id: 'cleanup-failure',
        path: copy.path,
        contentHash: copy.contentHash,
      ),
    );
    final deletion = repository.delete('cleanup-failure');
    await discardEntered.future;
    final quarantine = storage.pendingCopy!;
    await File(quarantine.quarantinePath).writeAsBytes([9, 9, 9], flush: true);
    allowDiscard.complete();

    await expectLater(
      deletion,
      throwsA(isA<PhotoQuarantineCleanupException>()),
    );
    expect(database.photos.get('cleanup-failure'), isNull);
    expect(await File(quarantine.quarantinePath).exists(), isTrue);
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('reported Hive compensation failure retains the new private file',
      () async {
    final source = File(p.join(root.path, 'Finder', 'source.jpg'));
    await source.create(recursive: true);
    await source.writeAsBytes([5, 4, 3, 2, 1]);
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
    );
    final importer = PrivatePhotoImportService(
      databaseService: database,
      photoStorage: storage,
      onStage: (stage) async {
        if (stage == PrivatePhotoImportStage.photoRecordCreated) {
          throw StateError('injected business failure');
        }
      },
      compensationFailureInjectorForTesting: () async {
        throw StateError('injected Hive compensation failure');
      },
    );

    PrivatePhotoImportException? captured;
    try {
      await importer.importFile(
        source: source,
        preferredFileName: 'source.jpg',
        photoRepository: PhotoRepository(database, photoStorage: storage),
        duplicateQuery: PrivatePhotoDuplicateQuery(sourcePath: source.path),
        buildPhoto: (facts) => Photo(
          id: 'new-record',
          path: facts.storedPath,
          sourcePath: facts.sourcePath,
          fileSize: facts.fileSize,
          sourceModifiedAt: facts.sourceModifiedAt,
          contentHash: facts.contentHash,
        ),
      );
      fail('Expected critical import compensation error.');
    } on PrivatePhotoImportException catch (error) {
      captured = error;
    }

    expect(captured, isNotNull);
    expect(captured.businessError, isA<StateError>());
    expect(
      captured.hiveCompensationError,
      isA<CompositeBusinessWriteCriticalException>(),
    );
    expect(captured.fileCleanupError, isNull);
    expect(captured.residualPath, isNotNull);
    expect(await File(captured.residualPath!).exists(), isTrue);
    expect(database.photos.get('new-record'), isNull);
    expect(database.businessWrites.hasActiveWrite, isFalse);
    final suspension = await database.businessWrites.suspend();
    suspension.release();
  });

  test('import compensation quarantine cannot delete a Restore replacement',
      () async {
    final discardEntered = Completer<void>();
    final allowDiscard = Completer<void>();
    final storage = _PausingQuarantineStorage(
      baseDirectoryResolver: () async => support,
      discardEntered: discardEntered,
      allowDiscard: allowDiscard,
    );
    final source = File(p.join(root.path, 'Finder', 'import-race.jpg'));
    await source.create(recursive: true);
    await source.writeAsBytes([2, 4, 6, 8]);
    String? installedPath;
    final importer = PrivatePhotoImportService(
      databaseService: database,
      photoStorage: storage,
      onStage: (stage) async {
        if (stage == PrivatePhotoImportStage.photoRecordCreated) {
          throw StateError('fail after record creation');
        }
      },
    );
    final import = importer.importFile(
      source: source,
      preferredFileName: 'import-race.jpg',
      photoRepository: PhotoRepository(database, photoStorage: storage),
      duplicateQuery: PrivatePhotoDuplicateQuery(sourcePath: source.path),
      buildPhoto: (facts) {
        installedPath = facts.storedPath;
        return Photo(
          id: 'import-race',
          path: facts.storedPath,
          sourcePath: facts.sourcePath,
          fileSize: facts.fileSize,
          sourceModifiedAt: facts.sourceModifiedAt,
          contentHash: facts.contentHash,
        );
      },
    );
    await discardEntered.future;
    expect(installedPath, isNotNull);
    expect(await File(installedPath!).exists(), isFalse);

    final restoreSuspension = await database.businessWrites.suspend();
    await File(installedPath!).writeAsBytes([9, 7, 5, 3], flush: true);
    restoreSuspension.release();
    allowDiscard.complete();

    await expectLater(import, throwsStateError);
    expect(await File(installedPath!).readAsBytes(), [9, 7, 5, 3]);
    expect(database.photos.get('import-race'), isNull);
  });

  test('existing content-addressed destination must match hash and size',
      () async {
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => support,
    );
    final first = await storage.importBytesWithResult(
      Uint8List.fromList([1, 3, 5, 7]),
      preferredFileName: 'collision.jpg',
    );
    await File(first.path).writeAsBytes([9, 9, 9, 9], flush: true);

    await expectLater(
      storage.importBytesWithResult(
        Uint8List.fromList([1, 3, 5, 7]),
        preferredFileName: 'collision.jpg',
      ),
      throwsA(isA<ImportedPhotoCollisionException>()),
    );
    expect(await File(first.path).readAsBytes(), [9, 9, 9, 9]);
  });
}

class _PausingQuarantineStorage extends ImportedPhotoStorageService {
  _PausingQuarantineStorage({
    required super.baseDirectoryResolver,
    super.managedOperations,
    required this.discardEntered,
    required this.allowDiscard,
  });

  final Completer<void> discardEntered;
  final Completer<void> allowDiscard;
  QuarantinedPhotoCopy? pendingCopy;

  @override
  Future<void> discardQuarantinedCopy(QuarantinedPhotoCopy copy) async {
    pendingCopy = copy;
    discardEntered.complete();
    await allowDiscard.future;
    await super.discardQuarantinedCopy(copy);
  }
}

class _RecordingStore implements DataResetStore {
  @override
  final String name = StorageKeys.boxTrips;

  @override
  int length = 1;
  int clearCount = 0;

  @override
  Future<int> clear() async {
    clearCount++;
    final removed = length;
    length = 0;
    return removed;
  }
}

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
