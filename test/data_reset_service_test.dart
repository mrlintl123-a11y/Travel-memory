import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/business_write_coordinator.dart';
import 'package:travel_mate/core/services/data_reset_file_system.dart';
import 'package:travel_mate/core/services/data_reset_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/auth_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';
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

  Future<DataResetFileSystemResult> clearWithSnapshotRoot(
    Directory? snapshotRoot,
  ) {
    return DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      restoreSnapshotsDirectoryResolver: () async => snapshotRoot,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    ).clear();
  }

  Future<DataResetFileSystemResult> clearWithOperationsRoot(
    Directory? operationsRoot,
  ) {
    return DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      restoreOperationsDirectoryResolver: () async => operationsRoot,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    ).clearRestoreOperations();
  }

  Future<void> expectOperationDeletionFailure({
    required String relativePath,
    required DataResetFailureStage expectedStage,
    bool isDirectory = false,
  }) async {
    final operationsRoot = await Directory(
      p.join(supportDirectory.path, 'restore_operations'),
    ).create(recursive: true);
    final operation = await Directory(
      p.join(operationsRoot.path, 'operation-a'),
    ).create();
    final blockedPath = p.join(operation.path, relativePath);
    final FileSystemEntity blockedEntity;
    if (isDirectory) {
      blockedEntity = operation;
    } else {
      final blockedFile = File(blockedPath);
      blockedEntity = blockedFile;
      await blockedFile.create(recursive: true);
      await blockedFile.writeAsBytes([1, 2, 3, 4, 5]);
    }
    final store = _MemoryStore(StorageKeys.boxTrips, length: 1);
    final failingService = DataResetService(
      stores: [store],
      fileSystem: DefaultDataResetFileSystem(
        applicationSupportDirectoryResolver: () async => supportDirectory,
        temporaryDirectoryResolver: () async => temporaryDirectory,
        cacheDirectoryResolver: () async => cacheDirectory,
        entityDeleter: (FileSystemEntity entity) async {
          if (p.equals(entity.path, blockedEntity.path)) {
            throw FileSystemException(
              'simulated restore operation deletion failure',
              entity.path,
            );
          }
          await entity.delete();
        },
      ),
      schemaStateInitializer: () async {},
    );

    final result = await failingService.reset(
      preview: await failingService.preview(),
    );

    expect(result.failures, isNotEmpty);
    final failure = result.failures.singleWhere(
      (item) => p.equals(item.item, blockedEntity.path),
    );
    expect(failure.stage, expectedStage);
    expect(
      failure.reason,
      contains('simulated restore operation deletion failure'),
    );
    expect(store.length, 0);
    expect(await blockedEntity.exists(), isTrue);
  }

  Future<void> expectSnapshotFileDeletionFailure({
    required String fileName,
    required DataResetFailureStage expectedStage,
    required bool isArchive,
  }) async {
    final snapshotsDirectory = await Directory(
      p.join(supportDirectory.path, 'restore_snapshots', 'nested'),
    ).create(recursive: true);
    final blockedFile = File(p.join(snapshotsDirectory.path, fileName));
    await blockedFile.writeAsBytes([1, 2, 3, 4, 5]);
    final failingService = DataResetService(
      stores: [_MemoryStore(StorageKeys.boxTrips, length: 1)],
      fileSystem: DefaultDataResetFileSystem(
        applicationSupportDirectoryResolver: () async => supportDirectory,
        temporaryDirectoryResolver: () async => temporaryDirectory,
        cacheDirectoryResolver: () async => cacheDirectory,
        entityDeleter: (FileSystemEntity entity) async {
          if (p.equals(entity.path, blockedFile.path)) {
            throw FileSystemException(
              'simulated classified deletion failure',
              entity.path,
            );
          }
          await entity.delete();
        },
      ),
      schemaStateInitializer: () async {},
    );

    final preview = await failingService.preview();
    expect(preview.rollbackSnapshotCount, isArchive ? 1 : 0);
    expect(preview.rollbackSnapshotSizeBytes, isArchive ? 5 : 0);
    expect(preview.restoreSnapshotArtifactCount, isArchive ? 0 : 1);
    expect(preview.restoreSnapshotArtifactSizeBytes, isArchive ? 0 : 5);

    final result = await failingService.reset(preview: preview);

    expect(result.failures, isNotEmpty);
    expect(result.clearedRollbackSnapshotCount, 0);
    expect(result.clearedRestoreSnapshotArtifactCount, 0);
    final failure = result.failures.singleWhere(
      (item) => item.item == blockedFile.path,
    );
    expect(failure.stage, expectedStage);
    expect(failure.reason, contains('simulated classified deletion failure'));
    expect(await blockedFile.exists(), isTrue);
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
      expect(preview.restoreOperationCount, 0);
      expect(preview.stagedRestoreBackupCount, 0);
      expect(preview.stagedRestoreBackupSizeBytes, 0);
      expect(preview.stagedRestorePhotoCount, 0);
      expect(preview.stagedRestorePhotoSizeBytes, 0);
      expect(preview.restoreOperationArtifactCount, 0);
      expect(preview.restoreOperationArtifactSizeBytes, 0);
      expect(preview.rollbackSnapshotCount, 0);
      expect(preview.rollbackSnapshotSizeBytes, 0);
      expect(preview.restoreSnapshotArtifactCount, 0);
      expect(preview.restoreSnapshotArtifactSizeBytes, 0);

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
      final snapshotsDirectory = await Directory(
        p.join(supportDirectory.path, 'restore_snapshots'),
      ).create(recursive: true);
      final firstSnapshot = File(
        p.join(snapshotsDirectory.path, 'rollback-1.travelmate-backup'),
      );
      final secondSnapshot = File(
        p.join(snapshotsDirectory.path, 'rollback-2.travelmate-backup'),
      );
      await firstSnapshot.writeAsBytes([11, 12, 13, 14]);
      await secondSnapshot.writeAsBytes([15, 16, 17]);

      final preview = await service.preview();

      expect(preview.countForBox(StorageKeys.boxTrips), 2);
      expect(preview.countForBox(StorageKeys.boxFootprints), 2);
      expect(preview.countForBox(StorageKeys.boxPhotos), 2);
      expect(preview.privatePhotoCount, 1);
      expect(preview.privatePhotoSizeBytes, 5);
      expect(preview.temporaryEntryCount, 1);
      expect(preview.cacheEntryCount, 1);
      expect(preview.rollbackSnapshotCount, 2);
      expect(preview.rollbackSnapshotSizeBytes, 7);
      expect(preview.restoreSnapshotArtifactCount, 0);
      expect(preview.restoreSnapshotArtifactSizeBytes, 0);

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
      expect(await firstSnapshot.exists(), isFalse);
      expect(await secondSnapshot.exists(), isFalse);
      expect(await snapshotsDirectory.list().isEmpty, isTrue);
      expect(result.clearedRollbackSnapshotCount, 2);
      expect(result.clearedRestoreSnapshotArtifactCount, 0);
      expect(
        boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataMigrationStatus,
        ),
        MigrationStatus.completed.storedValue,
      );
    },
  );

  test(
    'active Restore Preview lease rejects Reset before any destructive step',
    () async {
      await boxes[StorageKeys.boxTrips]!.put('keep-trip', {
        'id': 'keep-trip',
      });
      final operationsRoot = await Directory(
        p.join(supportDirectory.path, 'restore_operations'),
      ).create(recursive: true);
      final operation = await Directory(
        p.join(operationsRoot.path, 'preview-session'),
      ).create();
      final managedBackup = File(
        p.join(operation.path, 'selected_backup.travelmate-backup'),
      );
      await managedBackup.writeAsBytes([1, 2, 3], flush: true);
      final registry = ManagedOperationLeaseRegistry();
      final lease = registry.acquire(
        type: ManagedOperationType.restoreOperation,
        operationId: 'preview-session',
        managedRoot: operationsRoot.path,
        managedPath: operation.path,
      );
      final reset = DataResetService(
        stores: [
          for (final name in StorageKeys.managedBoxNames)
            HiveDataResetStore(name, boxes[name]!),
        ],
        fileSystem: DefaultDataResetFileSystem(
          applicationSupportDirectoryResolver: () async => supportDirectory,
          temporaryDirectoryResolver: () async => temporaryDirectory,
          cacheDirectoryResolver: () async => cacheDirectory,
        ),
        businessWrites: BusinessWriteCoordinator(),
        managedOperations: registry,
        schemaStateInitializer: () async {},
      );

      final result = await reset.reset(preview: await reset.preview());

      expect(result.isSuccess, isFalse);
      expect(result.successfulItemCount, 0);
      expect(
        result.failures.single.stage,
        DataResetFailureStage.activeOperations,
      );
      expect(boxes[StorageKeys.boxTrips]!.containsKey('keep-trip'), isTrue);
      expect(await managedBackup.readAsBytes(), [1, 2, 3]);

      expect(lease.release(), isTrue);
    },
  );

  test('mixed restore_snapshots counts only backup archives as snapshots',
      () async {
    final snapshotsDirectory = await Directory(
      p.join(supportDirectory.path, 'restore_snapshots'),
    ).create(recursive: true);
    final nestedDirectory = await Directory(
      p.join(snapshotsDirectory.path, 'nested', 'deeper'),
    ).create(recursive: true);
    final firstArchive = File(
      p.join(snapshotsDirectory.path, 'rollback-1.travelmate-backup'),
    );
    final secondArchive = File(
      p.join(nestedDirectory.path, 'rollback-2.travelmate-backup'),
    );
    final partial = File(
      p.join(snapshotsDirectory.path, 'rollback.travelmate-backup.partial'),
    );
    final sidecar = File(p.join(nestedDirectory.path, 'metadata.json'));
    final temporary = File(p.join(nestedDirectory.path, 'cleanup.tmp'));
    await firstArchive.writeAsBytes([1, 2, 3, 4]);
    await secondArchive.writeAsBytes([5, 6, 7]);
    await partial.writeAsBytes([8, 9, 10, 11, 12]);
    await sidecar.writeAsBytes([13, 14]);
    await temporary.writeAsBytes([15, 16, 17, 18, 19, 20]);

    final preview = await service.preview();

    expect(preview.rollbackSnapshotCount, 2);
    expect(preview.rollbackSnapshotSizeBytes, 7);
    expect(preview.restoreSnapshotArtifactCount, 3);
    expect(preview.restoreSnapshotArtifactSizeBytes, 13);

    final result = await service.reset(preview: preview);

    expect(result.isSuccess, isTrue);
    expect(result.clearedRollbackSnapshotCount, 2);
    expect(result.clearedRestoreSnapshotArtifactCount, 3);
    expect(await firstArchive.exists(), isFalse);
    expect(await secondArchive.exists(), isFalse);
    expect(await partial.exists(), isFalse);
    expect(await sidecar.exists(), isFalse);
    expect(await temporary.exists(), isFalse);
    expect(await snapshotsDirectory.list().isEmpty, isTrue);
  });

  test('mixed restore_operations previews and clears every category', () async {
    final operationsRoot = await Directory(
      p.join(supportDirectory.path, 'restore_operations'),
    ).create(recursive: true);
    final operationOne = await Directory(
      p.join(operationsRoot.path, '11111111-1111-1111-1111-111111111111'),
    ).create();
    final operationTwo = await Directory(
      p.join(operationsRoot.path, '22222222-2222-2222-2222-222222222222'),
    ).create();

    final stagedFiles = <File, List<int>>{
      File(p.join(operationOne.path, 'incoming.travelmate-backup')): [1, 2, 3],
      File(p.join(operationTwo.path, 'incoming.travelmate-backup')): [
        4,
        5,
        6,
        7,
      ],
      File(
        p.join(
          operationOne.path,
          'staged_imported_photos',
          'private-gps.jpg',
        ),
      ): [8, 9],
      File(
        p.join(
          operationOne.path,
          'staged_imported_photos',
          'nested',
          'one.jpg',
        ),
      ): [10, 11, 12],
      File(
        p.join(
          operationTwo.path,
          'staged_imported_photos',
          'nested',
          'deeper',
          'two.jpg',
        ),
      ): [13, 14, 15, 16],
      File(p.join(operationOne.path, 'metadata.json')): [17],
      File(p.join(operationOne.path, 'incoming.travelmate-backup.partial')): [
        18,
        19,
      ],
      File(p.join(operationTwo.path, 'manifest.sidecar')): [20, 21, 22],
      File(p.join(operationTwo.path, 'scratch.tmp')): [23, 24, 25, 26],
    };
    for (final item in stagedFiles.entries) {
      await item.key.create(recursive: true);
      await item.key.writeAsBytes(item.value);
    }
    await Directory(
      p.join(operationTwo.path, 'staged_imported_photos', 'empty', 'nested'),
    ).create(recursive: true);

    final preview = await service.preview();

    expect(preview.restoreOperationCount, 2);
    expect(preview.stagedRestoreBackupCount, 2);
    expect(preview.stagedRestoreBackupSizeBytes, 7);
    expect(preview.stagedRestorePhotoCount, 3);
    expect(preview.stagedRestorePhotoSizeBytes, 9);
    expect(preview.restoreOperationArtifactCount, 4);
    expect(preview.restoreOperationArtifactSizeBytes, 10);

    final result = await service.reset(preview: preview);

    expect(result.isSuccess, isTrue);
    expect(result.clearedRestoreOperationCount, 2);
    expect(result.clearedStagedRestoreBackupCount, 2);
    expect(result.clearedStagedRestorePhotoCount, 3);
    expect(result.clearedRestoreOperationArtifactCount, 4);
    for (final file in stagedFiles.keys) {
      expect(await file.exists(), isFalse, reason: file.path);
    }
    expect(await operationsRoot.list().isEmpty, isTrue);
  });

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

  test('external backup and Finder photo remain byte-for-byte untouched',
      () async {
    final exportedBackup = File(
      p.join(externalDirectory.path, 'manual-export.travelmate-backup'),
    );
    final exportedBytes = List<int>.generate(128, (index) => index);
    await exportedBackup.writeAsBytes(exportedBytes);
    final finderPhoto =
        File(p.join(externalDirectory.path, 'finder-photo.jpg'));
    final finderBytes = List<int>.generate(64, (index) => 255 - index);
    await finderPhoto.writeAsBytes(finderBytes);
    final backupStatBefore = await exportedBackup.stat();
    final photoStatBefore = await finderPhoto.stat();
    final backupHashBefore = sha256.convert(exportedBytes).toString();
    final photoHashBefore = sha256.convert(finderBytes).toString();

    final snapshotsDirectory = await Directory(
      p.join(supportDirectory.path, 'restore_snapshots'),
    ).create(recursive: true);
    final internalSnapshot = File(
      p.join(snapshotsDirectory.path, 'internal.travelmate-backup'),
    );
    await internalSnapshot.writeAsBytes([9, 8, 7]);
    final operationBackup = File(
      p.join(
        supportDirectory.path,
        'restore_operations',
        'operation-a',
        'incoming.travelmate-backup',
      ),
    );
    await operationBackup.create(recursive: true);
    await operationBackup.writeAsBytes([6, 5, 4]);

    final result = await service.reset(preview: await service.preview());

    expect(result.isSuccess, isTrue);
    expect(await internalSnapshot.exists(), isFalse);
    expect(await operationBackup.exists(), isFalse);
    expect(await exportedBackup.exists(), isTrue);
    expect(await finderPhoto.exists(), isTrue);
    expect(await exportedBackup.readAsBytes(), exportedBytes);
    expect(await finderPhoto.readAsBytes(), finderBytes);
    expect(
      sha256.convert(await exportedBackup.readAsBytes()).toString(),
      backupHashBefore,
    );
    expect(
      sha256.convert(await finderPhoto.readAsBytes()).toString(),
      photoHashBefore,
    );
    final backupStatAfter = await exportedBackup.stat();
    final photoStatAfter = await finderPhoto.stat();
    expect(backupStatAfter.size, backupStatBefore.size);
    expect(photoStatAfter.size, photoStatBefore.size);
    expect(backupStatAfter.modified, backupStatBefore.modified);
    expect(photoStatAfter.modified, photoStatBefore.modified);
  });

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
    expect(
      result.failures.any(
        (item) => item.stage == DataResetFailureStage.restoreSnapshots,
      ),
      isTrue,
    );
    expect(await sentinel.exists(), isTrue);
  });

  test('null restore snapshots path is rejected', () async {
    final result = await clearWithSnapshotRoot(null);

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('cannot be null'));
  });

  test('empty restore snapshots path is rejected', () async {
    final result = await clearWithSnapshotRoot(Directory(''));

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('cannot be empty or whitespace'));
  });

  test('relative restore snapshots path is rejected', () async {
    final result = await clearWithSnapshotRoot(
      Directory('restore_snapshots'),
    );

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('must be absolute'));
  });

  test('restore snapshots path containing dot-dot is rejected', () async {
    final traversalPath = [
      supportDirectory.path,
      'nested',
      '..',
      'restore_snapshots',
    ].join(p.separator);

    final result = await clearWithSnapshotRoot(Directory(traversalPath));

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('cannot contain . or .. segments'));
  });

  test('filesystem root cannot be used as restore snapshots path', () async {
    final result = await clearWithSnapshotRoot(
      Directory(p.rootPrefix(root.absolute.path)),
    );

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('filesystem root'));
  });

  test('unexpected or external restore snapshots path is rejected', () async {
    final unexpected = await Directory(
      p.join(supportDirectory.path, 'rollback_archives'),
    ).create(recursive: true);
    var result = await clearWithSnapshotRoot(unexpected);
    var failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('unexpected managed directory'));

    final externalSnapshots = await Directory(
      p.join(externalDirectory.path, 'restore_snapshots'),
    ).create(recursive: true);
    final sentinel = File(p.join(externalSnapshots.path, 'sentinel.txt'));
    await sentinel.writeAsString('keep-external');

    result = await clearWithSnapshotRoot(externalSnapshots);
    failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('outside the managed directory'));
    expect(await sentinel.readAsString(), 'keep-external');
  });

  test('restore snapshots symlink escape is rejected without traversal',
      () async {
    final externalSnapshots = await Directory(
      p.join(externalDirectory.path, 'outside-snapshots'),
    ).create(recursive: true);
    final sentinel = File(p.join(externalSnapshots.path, 'sentinel.txt'));
    await sentinel.writeAsString('keep-external');
    final snapshotsLink = Link(
      p.join(supportDirectory.path, 'restore_snapshots'),
    );
    await snapshotsLink.create(externalSnapshots.path);

    final result = await DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    ).clear();

    final failure = result.failures.singleWhere(
      (item) => item.stage == DataResetFailureStage.restoreSnapshots,
    );
    expect(failure.reason, contains('symbolic link'));
    expect(await snapshotsLink.exists(), isTrue);
    expect(await sentinel.readAsString(), 'keep-external');
  });

  test('null, empty, whitespace, and relative restore operations are rejected',
      () async {
    var result = await clearWithOperationsRoot(null);
    expect(
      result.failures.single.stage,
      DataResetFailureStage.restoreOperations,
    );
    expect(result.failures.single.reason, contains('cannot be null'));

    for (final rawPath in ['', '   ']) {
      result = await clearWithOperationsRoot(Directory(rawPath));
      expect(result.failures.single.reason, contains('empty or whitespace'));
    }
    for (final rawPath in [
      'restore_operations',
      '.',
      '../restore_operations',
    ]) {
      result = await clearWithOperationsRoot(Directory(rawPath));
      expect(
        result.failures.single.reason,
        contains('must be absolute'),
        reason: rawPath,
      );
    }
  });

  test('restore operations traversal and filesystem root are rejected',
      () async {
    final dotPath = [
      supportDirectory.path,
      '.',
      'restore_operations',
    ].join(p.separator);
    var result = await clearWithOperationsRoot(Directory(dotPath));
    expect(result.failures.single.reason, contains('. or .. segments'));

    final dotDotPath = [
      supportDirectory.path,
      'nested',
      '..',
      'restore_operations',
    ].join(p.separator);
    result = await clearWithOperationsRoot(Directory(dotDotPath));
    expect(result.failures.single.reason, contains('. or .. segments'));

    result = await clearWithOperationsRoot(
      Directory(p.rootPrefix(root.absolute.path)),
    );
    expect(result.failures.single.reason, contains('filesystem root'));
  });

  test('restore operations must be the fixed direct managed child', () async {
    final wrongName = await Directory(
      p.join(supportDirectory.path, 'restore_operation'),
    ).create();
    var result = await clearWithOperationsRoot(wrongName);
    expect(
      result.failures.single.reason,
      contains('unexpected managed directory'),
    );

    final nested = await Directory(
      p.join(supportDirectory.path, 'nested', 'restore_operations'),
    ).create(recursive: true);
    result = await clearWithOperationsRoot(nested);
    expect(result.failures.single.reason, contains('direct child'));

    final external = await Directory(
      p.join(externalDirectory.path, 'restore_operations'),
    ).create();
    final sentinel = File(p.join(external.path, 'sentinel.txt'));
    await sentinel.writeAsString('outside');
    result = await clearWithOperationsRoot(external);
    expect(
      result.failures.single.reason,
      contains('outside the managed directory'),
    );
    expect(await sentinel.readAsString(), 'outside');
  });

  test('restore operations root symlink escape preserves external sentinel',
      () async {
    final outside = await Directory(
      p.join(externalDirectory.path, 'outside-operation-root'),
    ).create();
    final sentinel = File(p.join(outside.path, 'sentinel.bin'));
    await sentinel.writeAsBytes([1, 3, 5, 7, 9]);
    final statBefore = await sentinel.stat();
    final hashBefore = sha256.convert(await sentinel.readAsBytes()).toString();
    final link = Link(p.join(supportDirectory.path, 'restore_operations'));
    await link.create(outside.path);

    final unsafeFileSystem = DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    );
    await expectLater(
      unsafeFileSystem.preview(),
      throwsA(
        isA<FileSystemException>().having(
          (error) => error.message,
          'message',
          contains('symbolic link'),
        ),
      ),
    );
    final result = await unsafeFileSystem.clearRestoreOperations();

    expect(result.failures, isNotEmpty);
    expect(
      result.failures.single.reason.toLowerCase(),
      contains('symbolic link'),
    );
    expect(await link.exists(), isTrue);
    expect(await sentinel.exists(), isTrue);
    expect(
      sha256.convert(await sentinel.readAsBytes()).toString(),
      hashBefore,
    );
    final statAfter = await sentinel.stat();
    expect(statAfter.size, statBefore.size);
    expect(statAfter.modified, statBefore.modified);
  });

  test('nested restore operations symlink is rejected before any deletion',
      () async {
    final operationsRoot = await Directory(
      p.join(supportDirectory.path, 'restore_operations'),
    ).create();
    final operation = await Directory(
      p.join(operationsRoot.path, 'operation-a'),
    ).create();
    final managedBackup = File(
      p.join(operation.path, 'incoming.travelmate-backup'),
    );
    await managedBackup.writeAsBytes([2, 4, 6]);
    final outside = await Directory(
      p.join(externalDirectory.path, 'outside-staged-photos'),
    ).create();
    final sentinel = File(p.join(outside.path, 'private.jpg'));
    await sentinel.writeAsBytes([8, 10, 12]);
    final hashBefore = sha256.convert(await sentinel.readAsBytes()).toString();
    final link = Link(
      p.join(operation.path, 'staged_imported_photos'),
    );
    await link.create(outside.path);

    final result = await DefaultDataResetFileSystem(
      applicationSupportDirectoryResolver: () async => supportDirectory,
      temporaryDirectoryResolver: () async => temporaryDirectory,
      cacheDirectoryResolver: () async => cacheDirectory,
    ).clearRestoreOperations();

    expect(result.failures, isNotEmpty);
    expect(
      result.failures.single.reason.toLowerCase(),
      contains('symbolic link'),
    );
    expect(await managedBackup.exists(), isTrue);
    expect(await link.exists(), isTrue);
    expect(
      sha256.convert(await sentinel.readAsBytes()).toString(),
      hashBefore,
    );
  });

  test('repeated reset is idempotent', () async {
    await boxes[StorageKeys.boxTrips]!.put('trip', {'id': 'trip'});
    final privateDirectory = await Directory(
      p.join(supportDirectory.path, 'imported_photos'),
    ).create(recursive: true);
    final privatePhoto = File(p.join(privateDirectory.path, 'once.jpg'));
    await privatePhoto.writeAsBytes([4, 5, 6]);
    final snapshotsDirectory = await Directory(
      p.join(supportDirectory.path, 'restore_snapshots'),
    ).create(recursive: true);
    final snapshot = File(
      p.join(snapshotsDirectory.path, 'once.travelmate-backup'),
    );
    await snapshot.writeAsBytes([7, 8, 9]);
    final operationBackup = File(
      p.join(
        supportDirectory.path,
        'restore_operations',
        'operation-once',
        'incoming.travelmate-backup',
      ),
    );
    await operationBackup.create(recursive: true);
    await operationBackup.writeAsBytes([10, 11]);

    final first = await service.reset(preview: await service.preview());
    final secondPreview = await service.preview();
    final second = await service.reset(preview: secondPreview);

    expect(first.isSuccess, isTrue);
    expect(second.isSuccess, isTrue);
    expect(first.clearedRollbackSnapshotCount, 1);
    expect(first.clearedRestoreOperationCount, 1);
    expect(first.clearedStagedRestoreBackupCount, 1);
    expect(secondPreview.restoreOperationCount, 0);
    expect(secondPreview.rollbackSnapshotCount, 0);
    expect(second.clearedRestoreOperationCount, 0);
    expect(second.clearedRollbackSnapshotCount, 0);
    expect(boxes[StorageKeys.boxTrips], hasLength(0));
    expect(await privatePhoto.exists(), isFalse);
    expect(await snapshot.exists(), isFalse);
    expect(await operationBackup.exists(), isFalse);
    expect(await snapshotsDirectory.list().isEmpty, isTrue);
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
      final coordinator = BusinessWriteCoordinator();
      final guardedService = DataResetService(
        stores: [store],
        fileSystem: const _EmptyFileSystem(),
        rollbackHook: rollbackHook,
        businessWrites: coordinator,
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
      expect(coordinator.isSuspended, isFalse);
      expect(await coordinator.run(() async => 'released'), 'released');
    },
  );

  test('reset stage order keeps restore snapshots last', () async {
    final events = <String>[];
    final orderedService = DataResetService(
      stores: [_RecordingStore(events)],
      fileSystem: _RecordingFileSystem(events),
      schemaStateInitializer: () async => events.add('schema'),
    );

    final result = await orderedService.reset(
      preview: await orderedService.preview(),
    );

    expect(result.isSuccess, isTrue);
    expect(events, [
      'hive',
      'managed-files',
      'schema',
      'restore-operations',
      'restore-snapshots',
    ]);
  });

  test(
    'real Restore staging and Data Reset share one exclusive coordinator',
    () async {
      final sourceBackup = File(
        p.join(externalDirectory.path, 'concurrency.travelmate-backup'),
      );
      await BackupService(
        tripsBox: boxes[StorageKeys.boxTrips],
        footprintsBox: boxes[StorageKeys.boxFootprints],
        photosBox: boxes[StorageKeys.boxPhotos],
        guidesBox: boxes[StorageKeys.boxGuides],
        settingsBox: boxes[StorageKeys.boxSettings],
        metadataBox: boxes[StorageKeys.boxMetadata],
        importedPhotosDirectoryResolver: () async =>
            Directory(p.join(supportDirectory.path, 'imported_photos')),
      ).createBackup(destination: sourceBackup, appVersion: '0.1.1+2');

      final coordinator = DatabaseService.instance.businessWrites;
      final staged = Completer<File>();
      final releaseRestore = Completer<void>();
      final restoreService = RestoreExecutionService(
        boxes: boxes,
        applicationSupportDirectoryResolver: () async => supportDirectory,
        onStage: (stage) async {
          if (stage != RestoreExecutionStage.validation || staged.isCompleted) {
            return;
          }
          final operationsRoot = Directory(
            p.join(supportDirectory.path, 'restore_operations'),
          );
          final operations = await operationsRoot
              .list(followLinks: false)
              .where((entity) => entity is Directory)
              .cast<Directory>()
              .toList();
          final stagedBackup = File(
            p.join(operations.single.path, 'incoming.travelmate-backup'),
          );
          expect(await stagedBackup.exists(), isTrue);
          staged.complete(stagedBackup);
          await releaseRestore.future;
        },
      );
      final resetService = DataResetService(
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
      final resetPreview = await resetService.preview();

      final restoreFuture = restoreService.restore(sourceBackup);
      final activeStagedBackup = await staged.future;
      final stagedBytesBefore = await activeStagedBackup.readAsBytes();
      expect(coordinator.isSuspended, isTrue);

      final blockedReset = await resetService.reset(preview: resetPreview);

      expect(blockedReset.isSuccess, isFalse);
      expect(blockedReset.successfulItemCount, 0);
      expect(
        blockedReset.failures.single.stage,
        DataResetFailureStage.execution,
      );
      expect(blockedReset.failures.single.reason, contains('Restore'));
      expect(coordinator.isSuspended, isTrue);
      expect(await activeStagedBackup.exists(), isTrue);
      expect(await activeStagedBackup.readAsBytes(), stagedBytesBefore);

      releaseRestore.complete();
      final restoreResult = await restoreFuture;
      expect(
        restoreResult.isSuccess,
        isTrue,
        reason: restoreResult.errorDescription,
      );
      expect(coordinator.isSuspended, isFalse);
      final operationsRoot = Directory(
        p.join(supportDirectory.path, 'restore_operations'),
      );
      expect(await operationsRoot.list().isEmpty, isTrue);

      final laterReset = await resetService.reset(
        preview: await resetService.preview(),
      );
      expect(laterReset.isSuccess, isTrue);
      expect(coordinator.isSuspended, isFalse);

      final laterRestore = await RestoreExecutionService(
        boxes: boxes,
        applicationSupportDirectoryResolver: () async => supportDirectory,
      ).restore(sourceBackup);
      expect(
        laterRestore.isSuccess,
        isTrue,
        reason: laterRestore.errorDescription,
      );
      expect(coordinator.isSuspended, isFalse);

      final repository = TripRepository(DatabaseService.instance);
      await repository.create(
        Trip(
          id: 'after-coordinator-release',
          title: 'Coordinator released',
          startDate: DateTime.utc(2026, 7, 17),
          endDate: DateTime.utc(2026, 7, 17),
        ),
      );
      expect(repository.getById('after-coordinator-release'), isNotNull);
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
      final restorePreview = await const RestorePreviewService().create(
        backup.file,
      );
      expect(restorePreview.tripCount, 0);
      expect(
        restorePreview.dataSchemaVersion,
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

  test(
    'snapshot deletion failure clears other data and reports partial result',
    () async {
      final snapshotsDirectory = await Directory(
        p.join(supportDirectory.path, 'restore_snapshots'),
      ).create(recursive: true);
      final snapshot = File(
        p.join(snapshotsDirectory.path, 'blocked.travelmate-backup'),
      );
      await snapshot.writeAsBytes([1, 2, 3, 4]);
      final privatePhoto = await File(
        p.join(supportDirectory.path, 'imported_photos', 'private.jpg'),
      ).create(recursive: true);
      await privatePhoto.writeAsBytes([5]);
      final temporaryFile = File(p.join(temporaryDirectory.path, 'temp.txt'));
      await temporaryFile.writeAsBytes([6]);
      final cacheFile = File(p.join(cacheDirectory.path, 'cache.txt'));
      await cacheFile.writeAsBytes([7]);
      final store = _MemoryStore(StorageKeys.boxTrips, length: 1);
      var blockSnapshotDeletion = false;
      final failingService = DataResetService(
        stores: [store],
        fileSystem: DefaultDataResetFileSystem(
          applicationSupportDirectoryResolver: () async => supportDirectory,
          restoreSnapshotsDirectoryResolver: () async {
            if (blockSnapshotDeletion) {
              throw FileSystemException(
                'simulated snapshot deletion block',
                snapshotsDirectory.path,
              );
            }
            return snapshotsDirectory;
          },
          temporaryDirectoryResolver: () async => temporaryDirectory,
          cacheDirectoryResolver: () async => cacheDirectory,
        ),
        schemaStateInitializer: () async {},
      );

      final preview = await failingService.preview();
      expect(preview.rollbackSnapshotCount, 1);
      expect(preview.rollbackSnapshotSizeBytes, 4);
      blockSnapshotDeletion = true;

      final result = await failingService.reset(preview: preview);

      expect(result.isSuccess, isFalse);
      expect(result.clearedRollbackSnapshotCount, 0);
      final failure = result.failures.singleWhere(
        (item) => item.stage == DataResetFailureStage.restoreSnapshots,
      );
      expect(failure.reason, contains('simulated snapshot deletion block'));
      expect(store.length, 0);
      expect(await privatePhoto.exists(), isFalse);
      expect(await temporaryFile.exists(), isFalse);
      expect(await cacheFile.exists(), isFalse);
      expect(await snapshot.exists(), isTrue);
    },
  );

  test('archive deletion failure is classified as rollback archive', () async {
    await expectSnapshotFileDeletionFailure(
      fileName: 'blocked.travelmate-backup',
      expectedStage: DataResetFailureStage.restoreSnapshots,
      isArchive: true,
    );
  });

  test('partial deletion failure is classified as cleanup artifact', () async {
    await expectSnapshotFileDeletionFailure(
      fileName: 'blocked.travelmate-backup.partial',
      expectedStage: DataResetFailureStage.restoreSnapshotArtifacts,
      isArchive: false,
    );
  });

  test('sidecar deletion failure is classified as cleanup artifact', () async {
    await expectSnapshotFileDeletionFailure(
      fileName: 'metadata.json',
      expectedStage: DataResetFailureStage.restoreSnapshotArtifacts,
      isArchive: false,
    );
  });

  test('operation directory deletion failure is classified accurately',
      () async {
    await expectOperationDeletionFailure(
      relativePath: '.',
      expectedStage: DataResetFailureStage.restoreOperations,
      isDirectory: true,
    );
  });

  test('staged backup deletion failure is classified accurately', () async {
    await expectOperationDeletionFailure(
      relativePath: 'incoming.travelmate-backup',
      expectedStage: DataResetFailureStage.restoreOperationBackups,
    );
  });

  test('staged photo deletion failure is classified accurately', () async {
    await expectOperationDeletionFailure(
      relativePath: p.join(
        'staged_imported_photos',
        'nested',
        'private.jpg',
      ),
      expectedStage: DataResetFailureStage.restoreOperationPhotos,
    );
  });

  test('operation artifact deletion failure is classified accurately',
      () async {
    await expectOperationDeletionFailure(
      relativePath: 'metadata.json',
      expectedStage: DataResetFailureStage.restoreOperationArtifacts,
    );
  });

  testWidgets('Settings shows snapshot preview and cleanup failure', (
    tester,
  ) async {
    final failingService = DataResetService(
      stores: [_MemoryStore(StorageKeys.boxTrips, length: 1)],
      fileSystem: const _SnapshotFailureFileSystem(),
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

    expect(find.text('Rollback snapshot'), findsOneWidget);
    expect(find.textContaining('4 B'), findsOneWidget);
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();

    expect(find.text('数据清理未完成'), findsOneWidget);
    expect(find.text('数据清理完成'), findsNothing);
    expect(
      find.textContaining('simulated snapshot deletion block'),
      findsOneWidget,
    );
    expect(find.textContaining('已清理 rollback snapshot 0 份'), findsOneWidget);
  });

  testWidgets('Settings reports cleanup artifact failure as incomplete', (
    tester,
  ) async {
    final failingService = DataResetService(
      stores: [_MemoryStore(StorageKeys.boxTrips, length: 1)],
      fileSystem: const _ArtifactFailureFileSystem(),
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

    expect(find.text('关联清理文件'), findsOneWidget);
    expect(find.textContaining('5 B'), findsOneWidget);
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();

    expect(find.text('数据清理未完成'), findsOneWidget);
    expect(find.text('数据清理完成'), findsNothing);
    expect(
      find.textContaining('simulated partial deletion block'),
      findsOneWidget,
    );
    expect(find.textContaining('已清理关联临时文件 0 个'), findsOneWidget);
  });

  testWidgets('Settings reports restore operation failure as incomplete', (
    tester,
  ) async {
    final failingService = DataResetService(
      stores: [_MemoryStore(StorageKeys.boxTrips, length: 1)],
      fileSystem: const _OperationFailureFileSystem(),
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

    expect(find.text('Restore operations'), findsOneWidget);
    expect(find.text('Staged backups'), findsOneWidget);
    expect(find.text('Staged photos'), findsOneWidget);
    expect(find.text('Operation artifacts'), findsOneWidget);
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();

    expect(find.text('数据清理未完成'), findsOneWidget);
    expect(find.text('数据清理完成'), findsNothing);
    expect(
      find.textContaining('simulated operation artifact deletion failure'),
      findsOneWidget,
    );
    expect(find.textContaining('已清理 Restore operations 0 个'), findsOneWidget);
    expect(find.textContaining('已清理 operation artifacts 0 个'), findsOneWidget);
  });

  testWidgets('Settings refuses confirmation when reset preview fails', (
    tester,
  ) async {
    final failingService = DataResetService(
      stores: [_MemoryStore(StorageKeys.boxTrips, length: 1)],
      fileSystem: const _PreviewFailureFileSystem(),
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

    expect(find.textContaining('无法生成清理预览'), findsOneWidget);
    expect(find.text('确认清空'), findsNothing);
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

class _RecordingStore implements DataResetStore {
  _RecordingStore(this.events);

  final List<String> events;
  int _length = 1;

  @override
  String get name => StorageKeys.boxTrips;

  @override
  int get length => _length;

  @override
  Future<int> clear() async {
    events.add('hive');
    final removed = _length;
    _length = 0;
    return removed;
  }
}

class _RecordingFileSystem implements DataResetFileSystemAdapter {
  const _RecordingFileSystem(this.events);

  final List<String> events;

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async {
    events.add('managed-files');
    return DataResetFileSystemResult.empty;
  }

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async {
    events.add('restore-operations');
    return DataResetFileSystemResult.empty;
  }

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async {
    events.add('restore-snapshots');
    return DataResetFileSystemResult.empty;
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
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      DataResetFileSystemResult.empty;
}

class _SnapshotFailureFileSystem implements DataResetFileSystemAdapter {
  const _SnapshotFailureFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      const DataResetFileSystemPreview(
        privatePhotoCount: 0,
        privatePhotoSizeBytes: 0,
        restoreOperationCount: 0,
        stagedRestoreBackupCount: 0,
        stagedRestoreBackupSizeBytes: 0,
        stagedRestorePhotoCount: 0,
        stagedRestorePhotoSizeBytes: 0,
        restoreOperationArtifactCount: 0,
        restoreOperationArtifactSizeBytes: 0,
        rollbackSnapshotCount: 1,
        rollbackSnapshotSizeBytes: 4,
        restoreSnapshotArtifactCount: 0,
        restoreSnapshotArtifactSizeBytes: 0,
        temporaryEntryCount: 0,
        cacheEntryCount: 0,
      );

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      const DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: [
          DataResetFailure(
            stage: DataResetFailureStage.restoreSnapshots,
            item: 'restore_snapshots',
            reason: 'simulated snapshot deletion block',
          ),
        ],
      );
}

class _ArtifactFailureFileSystem implements DataResetFileSystemAdapter {
  const _ArtifactFailureFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      const DataResetFileSystemPreview(
        privatePhotoCount: 0,
        privatePhotoSizeBytes: 0,
        restoreOperationCount: 0,
        stagedRestoreBackupCount: 0,
        stagedRestoreBackupSizeBytes: 0,
        stagedRestorePhotoCount: 0,
        stagedRestorePhotoSizeBytes: 0,
        restoreOperationArtifactCount: 0,
        restoreOperationArtifactSizeBytes: 0,
        rollbackSnapshotCount: 0,
        rollbackSnapshotSizeBytes: 0,
        restoreSnapshotArtifactCount: 1,
        restoreSnapshotArtifactSizeBytes: 5,
        temporaryEntryCount: 0,
        cacheEntryCount: 0,
      );

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      const DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: [
          DataResetFailure(
            stage: DataResetFailureStage.restoreSnapshotArtifacts,
            item: 'rollback.travelmate-backup.partial',
            reason: 'simulated partial deletion block',
          ),
        ],
      );
}

class _OperationFailureFileSystem implements DataResetFileSystemAdapter {
  const _OperationFailureFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      const DataResetFileSystemPreview(
        privatePhotoCount: 0,
        privatePhotoSizeBytes: 0,
        restoreOperationCount: 1,
        stagedRestoreBackupCount: 1,
        stagedRestoreBackupSizeBytes: 4,
        stagedRestorePhotoCount: 1,
        stagedRestorePhotoSizeBytes: 3,
        restoreOperationArtifactCount: 1,
        restoreOperationArtifactSizeBytes: 2,
        rollbackSnapshotCount: 0,
        rollbackSnapshotSizeBytes: 0,
        restoreSnapshotArtifactCount: 0,
        restoreSnapshotArtifactSizeBytes: 0,
        temporaryEntryCount: 0,
        cacheEntryCount: 0,
      );

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      const DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: [
          DataResetFailure(
            stage: DataResetFailureStage.restoreOperationArtifacts,
            item: 'restore_operations/operation-a/metadata.json',
            reason: 'simulated operation artifact deletion failure',
          ),
        ],
      );

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      DataResetFileSystemResult.empty;
}

class _PreviewFailureFileSystem implements DataResetFileSystemAdapter {
  const _PreviewFailureFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() {
    throw const FileSystemException(
      'simulated restore_operations preview failure',
      'restore_operations',
    );
  }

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
