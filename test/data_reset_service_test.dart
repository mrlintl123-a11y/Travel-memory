import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/data_reset_file_system.dart';
import 'package:travel_mate/core/services/data_reset_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/data/repositories/auth_repository.dart';
import 'package:travel_mate/features/settings/presentation/pages/settings_page.dart';

void main() {
  late Directory root;
  late Directory supportDirectory;
  late Directory temporaryDirectory;
  late Directory cacheDirectory;
  late Directory externalDirectory;
  late Map<String, Box<dynamic>> boxes;
  late DataResetService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('travel_mate_data_reset_');
    supportDirectory = await Directory(
      p.join(root.path, 'app-support'),
    ).create(recursive: true);
    temporaryDirectory = await Directory(
      p.join(root.path, 'app-temporary'),
    ).create(recursive: true);
    cacheDirectory = await Directory(
      p.join(root.path, 'app-cache'),
    ).create(recursive: true);
    externalDirectory = await Directory(
      p.join(root.path, 'Finder-user-files'),
    ).create(recursive: true);

    Hive.init(p.join(root.path, 'hive'));
    boxes = {
      for (final name in StorageKeys.managedBoxNames)
        name: await Hive.openBox<dynamic>(name),
    };
    await _initializeSchema(boxes[StorageKeys.boxMetadata]!);

    service = DataResetService(
      stores: [
        for (final name in StorageKeys.managedBoxNames)
          HiveDataResetStore(name, boxes[name]!),
      ],
      fileSystem: DefaultDataResetFileSystem(
        applicationSupportDirectoryResolver: () async => supportDirectory,
        temporaryDirectoryResolver: () async => temporaryDirectory,
        cacheDirectoryResolver: () async => cacheDirectory,
      ),
      schemaStateInitializer: () =>
          _initializeSchema(boxes[StorageKeys.boxMetadata]!),
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<DataResetFileSystemResult> clearWithTemporaryRoot(
    Directory? temporaryRoot,
  ) {
    return DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      temporaryDirectoryResolver: () async => temporaryRoot,
      cacheDirectoryResolver: () async => cacheDirectory,
    ).clear();
  }

  test(
    'empty database previews and resets without damaging schema state',
    () async {
      final preview = await service.preview();

      expect(preview.countForBox(StorageKeys.boxTrips), 0);
      expect(preview.countForBox(StorageKeys.boxFootprints), 0);
      expect(preview.countForBox(StorageKeys.boxPhotos), 0);
      expect(preview.privatePhotoCount, 0);
      expect(preview.privatePhotoSizeBytes, 0);

      final result = await service.reset(preview: preview);

      expect(result.isSuccess, isTrue);
      expect(
        boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataDataSchemaVersion,
        ),
        MigrationService.currentDataSchemaVersion,
      );
      expect(
        boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataBackupFormatVersion,
        ),
        MigrationService.currentBackupFormatVersion,
      );
      expect(
        boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataMigrationStatus,
        ),
        MigrationStatus.completed.storedValue,
      );
    },
  );

  test(
    'complete reset clears every managed box, temp files, and cache',
    () async {
      for (final name in StorageKeys.managedBoxNames) {
        if (name == StorageKeys.boxMetadata) continue;
        await boxes[name]!.putAll({
          '$name-1': {'value': 1},
          '$name-2': {'value': 2},
        });
      }
      await boxes[StorageKeys.boxMetadata]!.put('reset-extra', true);

      final privateDirectory = await Directory(
        p.join(supportDirectory.path, 'imported_photos', 'album'),
      ).create(recursive: true);
      final privatePhoto = File(p.join(privateDirectory.path, 'lake.jpg'));
      await privatePhoto.writeAsBytes([1, 2, 3, 4, 5]);
      final temporaryFile = File(
        p.join(temporaryDirectory.path, 'travel_poster_123.png'),
      );
      await temporaryFile.writeAsBytes([6, 7]);
      final cacheFile = File(
        p.join(cacheDirectory.path, 'network-image.cache'),
      );
      await cacheFile.writeAsBytes([8, 9, 10]);

      final preview = await service.preview();

      expect(preview.countForBox(StorageKeys.boxTrips), 2);
      expect(preview.countForBox(StorageKeys.boxFootprints), 2);
      expect(preview.countForBox(StorageKeys.boxPhotos), 2);
      expect(preview.privatePhotoCount, 1);
      expect(preview.privatePhotoSizeBytes, 5);
      expect(preview.temporaryEntryCount, 1);
      expect(preview.cacheEntryCount, 1);

      final result = await service.reset(preview: preview);

      expect(result.isSuccess, isTrue);
      expect(result.successfulItemCount, greaterThan(0));
      for (final name in StorageKeys.managedBoxNames) {
        if (name == StorageKeys.boxMetadata) continue;
        expect(boxes[name], hasLength(0), reason: name);
      }
      expect(await privatePhoto.exists(), isFalse);
      expect(await temporaryFile.exists(), isFalse);
      expect(await cacheFile.exists(), isFalse);
      expect(
        boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataMigrationStatus,
        ),
        MigrationStatus.completed.storedValue,
      );
    },
  );

  test(
    'private imported photos are deleted but external photo paths are not',
    () async {
      final importedDirectory = await Directory(
        p.join(supportDirectory.path, 'imported_photos'),
      ).create(recursive: true);
      final privatePhoto = File(p.join(importedDirectory.path, 'private.jpg'));
      final externalPhoto = File(
        p.join(externalDirectory.path, 'original.jpg'),
      );
      await privatePhoto.writeAsBytes([1, 1, 1]);
      await externalPhoto.writeAsBytes([2, 2, 2]);
      final externalLink = Link(
        p.join(importedDirectory.path, 'external-link'),
      );
      await externalLink.create(externalPhoto.path);
      await boxes[StorageKeys.boxPhotos]!.putAll({
        'private': {'path': privatePhoto.path},
        'external': {'path': externalPhoto.path},
      });

      final preview = await service.preview();
      final result = await service.reset(preview: preview);

      expect(result.isSuccess, isTrue);
      expect(await privatePhoto.exists(), isFalse);
      expect(await externalLink.exists(), isFalse);
      expect(await externalPhoto.exists(), isTrue);
      expect(await externalPhoto.readAsBytes(), [2, 2, 2]);
    },
  );

  test('filesystem roots are rejected instead of being traversed', () async {
    final externalFile = File(p.join(externalDirectory.path, 'keep.txt'));
    await externalFile.writeAsString('keep');
    final fileSystemRoot = Directory(p.rootPrefix(root.absolute.path));
    final unsafeFileSystem = DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      temporaryDirectoryResolver: () async => fileSystemRoot,
      cacheDirectoryResolver: () async => cacheDirectory,
    );

    final result = await unsafeFileSystem.clear();

    expect(
      result.failures.any(
        (failure) =>
            failure.stage == DataResetFailureStage.temporaryFiles &&
            failure.reason.contains('filesystem root'),
      ),
      isTrue,
    );
    expect(await externalFile.exists(), isTrue);
  });

  test('null managed directory path is rejected', () async {
    final result = await clearWithTemporaryRoot(null);

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.temporaryFiles,
    );
    expect(failure.reason, contains('cannot be null'));
  });

  test('empty managed directory path is rejected', () async {
    final result = await clearWithTemporaryRoot(Directory(''));

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.temporaryFiles,
    );
    expect(failure.reason, contains('cannot be empty or whitespace'));
  });

  test('whitespace-only managed directory path is rejected', () async {
    final result = await clearWithTemporaryRoot(Directory('  \t  '));

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.temporaryFiles,
    );
    expect(failure.reason, contains('cannot be empty or whitespace'));
  });

  test('relative managed directory paths are rejected', () async {
    for (final rawPath in ['../outside', './folder']) {
      final result = await clearWithTemporaryRoot(Directory(rawPath));

      final failure = result.failures.singleWhere(
        (item) => item.stage == DataResetFailureStage.temporaryFiles,
      );
      expect(failure.reason, contains('must be absolute'), reason: rawPath);
    }
  });

  test('absolute traversal path is rejected and sentinel survives', () async {
    final sentinel = File(p.join(externalDirectory.path, 'sentinel.txt'));
    await sentinel.writeAsString('do-not-delete');
    final traversalPath = [
      temporaryDirectory.path,
      '..',
      p.basename(externalDirectory.path),
    ].join(p.separator);

    final result = await clearWithTemporaryRoot(Directory(traversalPath));

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.temporaryFiles,
    );
    expect(failure.reason, contains('cannot contain . or .. segments'));
    expect(await sentinel.exists(), isTrue);
    expect(await sentinel.readAsString(), 'do-not-delete');
  });

  test('Application Support filesystem root is rejected before joining',
      () async {
    final sentinel = File(p.join(externalDirectory.path, 'support-sentinel'));
    await sentinel.writeAsString('keep');
    final fileSystemRoot = Directory(p.rootPrefix(root.absolute.path));
    final unsafeFileSystem = DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => fileSystemRoot,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    );

    final result = await unsafeFileSystem.clear();

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.privatePhotos,
    );
    expect(failure.reason, contains('filesystem root'));
    expect(await sentinel.exists(), isTrue);
  });

  test('repeated reset is idempotent', () async {
    await boxes[StorageKeys.boxTrips]!.put('trip', {'id': 'trip'});
    final privateDirectory = await Directory(
      p.join(supportDirectory.path, 'imported_photos'),
    ).create(recursive: true);
    final privatePhoto = File(p.join(privateDirectory.path, 'once.jpg'));
    await privatePhoto.writeAsBytes([4, 5, 6]);

    final first = await service.reset(preview: await service.preview());
    final second = await service.reset(preview: await service.preview());

    expect(first.isSuccess, isTrue);
    expect(second.isSuccess, isTrue);
    expect(boxes[StorageKeys.boxTrips], hasLength(0));
    expect(await privatePhoto.exists(), isFalse);
    expect(
      boxes[StorageKeys.boxMetadata]!.get(
        StorageKeys.metadataDataSchemaVersion,
      ),
      MigrationService.currentDataSchemaVersion,
    );
  });

  test('a failed deletion reports the reason and a retry recovers', () async {
    final store = _FailOnceStore(StorageKeys.boxTrips, length: 3);
    final retryableService = DataResetService(
      stores: [store],
      fileSystem: const _EmptyFileSystem(),
      schemaStateInitializer: () async {},
    );

    final first = await retryableService.reset(
      preview: await retryableService.preview(),
    );

    expect(first.isSuccess, isFalse);
    expect(first.successfulItemCount, 0);
    expect(first.failures, hasLength(1));
    expect(first.failures.single.item, StorageKeys.boxTrips);
    expect(first.failures.single.reason, contains('simulated clear failure'));
    expect(store.length, 3);

    final second = await retryableService.reset(
      preview: await retryableService.preview(),
    );

    expect(second.isSuccess, isTrue);
    expect(second.successfulItemCount, 3);
    expect(store.length, 0);
  });

  test(
    'rollback preparation runs before deletion and can abort safely',
    () async {
      final store = _MemoryStore(StorageKeys.boxTrips, length: 1);
      final rollbackHook = _FailingRollbackHook(store);
      final guardedService = DataResetService(
        stores: [store],
        fileSystem: const _EmptyFileSystem(),
        rollbackHook: rollbackHook,
        schemaStateInitializer: () async {},
      );

      final result = await guardedService.reset(
        preview: await guardedService.preview(),
      );

      expect(rollbackHook.prepareCalled, isTrue);
      expect(result.isSuccess, isFalse);
      expect(
        result.failures.single.stage,
        DataResetFailureStage.rollbackPreparation,
      );
      expect(store.length, 1);
    },
  );

  test(
    'BackupService remains usable after reset rebuilds schema metadata',
    () async {
      await boxes[StorageKeys.boxTrips]!.put('trip', {'id': 'trip'});
      final resetResult = await service.reset(preview: await service.preview());
      expect(resetResult.isSuccess, isTrue);

      final destination = File(p.join(root.path, 'after.travelmate-backup'));
      final backup = await BackupService(
        tripsBox: boxes[StorageKeys.boxTrips],
        footprintsBox: boxes[StorageKeys.boxFootprints],
        photosBox: boxes[StorageKeys.boxPhotos],
        guidesBox: boxes[StorageKeys.boxGuides],
        settingsBox: boxes[StorageKeys.boxSettings],
        metadataBox: boxes[StorageKeys.boxMetadata],
        importedPhotosDirectoryResolver: () async =>
            Directory(p.join(supportDirectory.path, 'imported_photos')),
      ).createBackup(destination: destination, appVersion: '0.1.1+2');

      expect(await backup.file.exists(), isTrue);
      expect(backup.manifest.tripCount, 0);
      expect(
        backup.manifest.dataSchemaVersion,
        MigrationService.currentDataSchemaVersion,
      );
    },
  );

  testWidgets('Settings reports partial failure instead of full success', (
    tester,
  ) async {
    final store = _FailOnceStore(StorageKeys.boxTrips, length: 2);
    final failingService = DataResetService(
      stores: [store],
      fileSystem: const _EmptyFileSystem(),
      schemaStateInitializer: () async {},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            AuthRepository(DatabaseService.instance),
          ),
          dataResetServiceProvider.overrideWithValue(failingService),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );

    final resetAction = find.text('清空所有数据');
    await tester.ensureVisible(resetAction);
    await tester.pumpAndSettle();
    await tester.tap(resetAction);
    await tester.pumpAndSettle();

    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.textContaining('不会删除 macOS Photos 原图'), findsOneWidget);

    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();

    expect(find.text('数据清理未完成'), findsOneWidget);
    expect(find.text('数据清理完成'), findsNothing);
    expect(find.textContaining('simulated clear failure'), findsOneWidget);
    expect(find.textContaining('未显示“全部清空成功”'), findsOneWidget);
  });
}

Future<void> _initializeSchema(Box<dynamic> metadata) async {
  final result = await MigrationService(metadataBox: metadata).migrate();
  if (!result.isSuccess) {
    throw StateError(result.errorDescription ?? 'Schema initialization failed');
  }
}

class _MemoryStore implements DataResetStore {
  _MemoryStore(this.name, {required this.length});

  @override
  final String name;

  @override
  int length;

  @override
  Future<int> clear() async {
    final removed = length;
    length = 0;
    return removed;
  }
}

class _FailOnceStore extends _MemoryStore {
  _FailOnceStore(super.name, {required super.length});

  bool _shouldFail = true;

  @override
  Future<int> clear() async {
    if (_shouldFail) {
      _shouldFail = false;
      throw const FileSystemException('simulated clear failure');
    }
    return super.clear();
  }
}

class _EmptyFileSystem implements DataResetFileSystemAdapter {
  const _EmptyFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clear() async =>
      DataResetFileSystemResult.empty;
}

class _FailingRollbackHook implements DataResetRollbackHook {
  _FailingRollbackHook(this.store);

  final DataResetStore store;
  bool prepareCalled = false;

  @override
  Future<DataResetRollbackCheckpoint> prepare(DataResetPreview preview) async {
    prepareCalled = true;
    expect(store.length, 1);
    throw StateError('checkpoint unavailable');
  }

  @override
  Future<void> rollback(DataResetRollbackCheckpoint checkpoint) {
    throw UnimplementedError('Restore is not part of v0.35.');
  }
}
