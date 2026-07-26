import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_archive_validator.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory root;
  late Directory support;
  late Directory importedPhotos;
  late Directory output;
  late Map<String, Box<dynamic>> boxes;
  late DatabaseService database;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('backup-streaming-large-');
    support = await Directory(p.join(root.path, 'support')).create();
    importedPhotos =
        await Directory(p.join(support.path, 'imported_photos')).create();
    output = await Directory(p.join(root.path, 'output')).create();
    Hive.init(p.join(root.path, 'hive'));
    boxes = {
      for (final name in StorageKeys.managedBoxNames)
        name: await Hive.openBox<dynamic>(name),
    };
    database = DatabaseService.instance;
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
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    '128 MiB sparse private photo uses streaming ZIP and releases Stage 1 lock',
    () async {
      const largeSize = 128 * 1024 * 1024;
      final photo = File(p.join(importedPhotos.path, 'large.jpg'));
      final handle = await photo.open(mode: FileMode.write);
      await handle.setPosition(largeSize - 1);
      await handle.writeByte(0);
      await handle.flush();
      await handle.close();
      final contentHash =
          (await sha256.bind(photo.openRead()).first).toString();
      await boxes[StorageKeys.boxPhotos]!.put('large-photo', {
        'id': 'large-photo',
        'path': photo.path,
        'contentHash': contentHash,
      });

      final progress = <BackupProgress>[];
      var stage2WriteCompleted = false;
      final service = BackupService(
        tripsBox: boxes[StorageKeys.boxTrips],
        footprintsBox: boxes[StorageKeys.boxFootprints],
        photosBox: boxes[StorageKeys.boxPhotos],
        guidesBox: boxes[StorageKeys.boxGuides],
        settingsBox: boxes[StorageKeys.boxSettings],
        metadataBox: boxes[StorageKeys.boxMetadata],
        applicationSupportDirectoryResolver: () async => support,
        importedPhotosDirectoryResolver: () async => importedPhotos,
        businessWrites: database.businessWrites,
        onStage: (stage) async {
          if (stage == BackupServiceStage.temporaryWrite) {
            expect(database.businessWrites.isSuspended, isFalse);
            await TripRepository(database).create(
              Trip(
                id: 'stage-2-write',
                title: 'Stage 2 write',
                startDate: DateTime(2026, 7, 1),
                endDate: DateTime(2026, 7, 2),
              ),
            );
            stage2WriteCompleted = true;
          }
        },
      );
      final destination = File(
        p.join(output.path, 'large${BackupService.fileExtension}'),
      );
      final baselineRss = ProcessInfo.currentRss;
      var peakRss = baselineRss;
      final sampler = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final current = ProcessInfo.currentRss;
        if (current > peakRss) peakRss = current;
      });
      try {
        await service.createBackup(
          destination: destination,
          appVersion: '0.35.0+3',
          onProgress: progress.add,
        );
      } finally {
        sampler.cancel();
      }
      final peakDelta = peakRss - baselineRss;
      // ignore: avoid_print
      print('STREAMING_BACKUP_PEAK_RSS_DELTA_BYTES=$peakDelta');

      expect(stage2WriteCompleted, isTrue);
      // Includes VM heap growth from secure hashing, staging, ZIP writing and
      // validation. It stays within a fixed release ceiling; the independent
      // two-size validator/restore test below checks non-linear scaling.
      expect(peakDelta, lessThan(224 * 1024 * 1024));
      expect(
        progress.map((item) => item.stage),
        containsAll([
          BackupProgressStage.preparingSnapshot,
          BackupProgressStage.copyingPrivatePhotos,
          BackupProgressStage.generatingArchive,
          BackupProgressStage.validatingArchive,
          BackupProgressStage.completing,
        ]),
      );
      expect(
        progress
            .where(
              (item) => item.stage == BackupProgressStage.copyingPrivatePhotos,
            )
            .last
            .processedBytes,
        largeSize,
      );
      final validation =
          await const BackupArchiveValidator().validate(destination);
      expect(validation.privatePhotoSizeBytes, largeSize);
      final restorePreview =
          await const RestorePreviewService().create(destination);
      expect(restorePreview.privatePhotoSizeBytes, largeSize);
      expect(database.businessWrites.isSuspended, isFalse);
      expect(
        await Directory(p.join(support.path, 'backup_operations'))
            .list(followLinks: false)
            .isEmpty,
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('cancellation removes .partial and immutable staging', () async {
    final photo = File(p.join(importedPhotos.path, 'cancel.jpg'));
    await photo.writeAsBytes(List<int>.filled(1024 * 1024, 4));
    final contentHash = (await sha256.bind(photo.openRead()).first).toString();
    await boxes[StorageKeys.boxPhotos]!.put('cancel-photo', {
      'id': 'cancel-photo',
      'path': photo.path,
      'contentHash': contentHash,
    });
    final token = BackupCancellationToken();
    final service = BackupService(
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
    final destination = File(
      p.join(output.path, 'cancel${BackupService.fileExtension}'),
    );

    await expectLater(
      service.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
        cancellationToken: token,
        onProgress: (progress) {
          if (progress.stage == BackupProgressStage.copyingPrivatePhotos) {
            token.cancel();
          }
        },
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.cancelled,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
    expect(
      output.listSync().where((entity) => entity.path.endsWith('.partial')),
      isEmpty,
    );
    final operations = Directory(p.join(support.path, 'backup_operations'));
    expect(
      await operations.exists()
          ? await operations.list(followLinks: false).isEmpty
          : true,
      isTrue,
    );
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test('validator cancellation is chunked, monotonic, and releases lease',
      () async {
    const size = 12 * 1024 * 1024;
    final photo = File(p.join(importedPhotos.path, 'validate-cancel.jpg'));
    final handle = await photo.open(mode: FileMode.write);
    await handle.setPosition(size - 1);
    await handle.writeByte(1);
    await handle.close();
    final contentHash = (await sha256.bind(photo.openRead()).first).toString();
    await boxes[StorageKeys.boxPhotos]!.put('validate-cancel-photo', {
      'id': 'validate-cancel-photo',
      'path': photo.path,
      'contentHash': contentHash,
    });
    final operations = ManagedOperationLeaseRegistry();
    final token = BackupCancellationToken();
    final validatingProgress = <BackupProgress>[];
    final service = BackupService(
      tripsBox: boxes[StorageKeys.boxTrips],
      footprintsBox: boxes[StorageKeys.boxFootprints],
      photosBox: boxes[StorageKeys.boxPhotos],
      guidesBox: boxes[StorageKeys.boxGuides],
      settingsBox: boxes[StorageKeys.boxSettings],
      metadataBox: boxes[StorageKeys.boxMetadata],
      applicationSupportDirectoryResolver: () async => support,
      importedPhotosDirectoryResolver: () async => importedPhotos,
      businessWrites: database.businessWrites,
      managedOperations: operations,
    );
    final destination = File(
      p.join(output.path, 'validator-cancel${BackupService.fileExtension}'),
    );

    await expectLater(
      service.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
        cancellationToken: token,
        onProgress: (progress) {
          if (progress.stage != BackupProgressStage.validatingArchive) return;
          validatingProgress.add(progress);
          if (progress.processedBytes >= 2 * 1024 * 1024) token.cancel();
        },
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.cancelled,
        ),
      ),
    );
    expect(validatingProgress.length, greaterThan(2));
    for (var index = 1; index < validatingProgress.length; index++) {
      expect(
        validatingProgress[index].processedBytes,
        greaterThanOrEqualTo(validatingProgress[index - 1].processedBytes),
      );
      expect(
        validatingProgress[index].processedBytes,
        lessThanOrEqualTo(validatingProgress[index].totalBytes),
      );
    }
    expect(await destination.exists(), isFalse);
    expect(
      output.listSync().where((entity) => entity.path.endsWith('.partial')),
      isEmpty,
    );
    expect(operations.snapshotActiveOperations(), isEmpty);
    expect(database.businessWrites.isSuspended, isFalse);
  });

  test(
    'validator and restore RSS stay under fixed bounds for two source sizes',
    () async {
      final validatorDeltas = <int>[];
      final restoreDeltas = <int>[];
      for (final size in [8 * 1024 * 1024, 32 * 1024 * 1024]) {
        await boxes[StorageKeys.boxPhotos]!.clear();
        final photo = File(p.join(importedPhotos.path, 'rss-$size.jpg'));
        final handle = await photo.open(mode: FileMode.write);
        await handle.setPosition(size - 1);
        await handle.writeByte(size & 0xff);
        await handle.close();
        final contentHash =
            (await sha256.bind(photo.openRead()).first).toString();
        await boxes[StorageKeys.boxPhotos]!.put('rss-photo', {
          'id': 'rss-photo',
          'path': photo.path,
          'contentHash': contentHash,
        });
        final destination = File(
          p.join(output.path, 'rss-$size${BackupService.fileExtension}'),
        );
        await BackupService(
          tripsBox: boxes[StorageKeys.boxTrips],
          footprintsBox: boxes[StorageKeys.boxFootprints],
          photosBox: boxes[StorageKeys.boxPhotos],
          guidesBox: boxes[StorageKeys.boxGuides],
          settingsBox: boxes[StorageKeys.boxSettings],
          metadataBox: boxes[StorageKeys.boxMetadata],
          applicationSupportDirectoryResolver: () async => support,
          importedPhotosDirectoryResolver: () async => importedPhotos,
          businessWrites: database.businessWrites,
        ).createBackup(destination: destination, appVersion: '0.35.0+3');

        validatorDeltas.add(
          await _measurePeakRss(
            () => const BackupArchiveValidator().validate(destination),
          ),
        );
        final restore = RestoreExecutionService(
          boxes: {
            for (final name in [
              StorageKeys.boxTrips,
              StorageKeys.boxFootprints,
              StorageKeys.boxPhotos,
              StorageKeys.boxGuides,
              StorageKeys.boxSettings,
              StorageKeys.boxMetadata,
            ])
              name: boxes[name]!,
          },
          applicationSupportDirectoryResolver: () async => support,
          businessWrites: database.businessWrites,
        );
        late final RestoreExecutionResult restoreResult;
        restoreDeltas.add(
          await _measurePeakRss(() async {
            restoreResult = await restore.restore(destination);
          }),
        );
        expect(
          restoreResult.isSuccess,
          isTrue,
          reason: restoreResult.errorDescription,
        );
      }
      // ignore: avoid_print
      print('VALIDATOR_RSS_DELTAS_BYTES=$validatorDeltas');
      // ignore: avoid_print
      print('RESTORE_RSS_DELTAS_BYTES=$restoreDeltas');
      expect(
        validatorDeltas.every((value) => value < 96 * 1024 * 1024),
        isTrue,
      );
      expect(
        restoreDeltas.every((value) => value < 96 * 1024 * 1024),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<int> _measurePeakRss(Future<void> Function() operation) async {
  final baseline = ProcessInfo.currentRss;
  var peak = baseline;
  final timer = Timer.periodic(const Duration(milliseconds: 2), (_) {
    final current = ProcessInfo.currentRss;
    if (current > peak) peak = current;
  });
  try {
    await operation();
  } finally {
    timer.cancel();
  }
  return peak - baseline;
}
