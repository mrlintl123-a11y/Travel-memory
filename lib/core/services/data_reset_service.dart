import 'dart:math';

import 'package:hive/hive.dart';

import '../constants/storage_keys.dart';
import 'business_write_coordinator.dart';
import 'data_reset_file_system.dart';
import 'data_reset_models.dart';
import 'database_service.dart';
import 'migration_service.dart';
import 'managed_operation_lease_registry.dart';

export 'data_reset_models.dart';

class HiveDataResetStore implements DataResetStore {
  const HiveDataResetStore(this.name, this.box);

  @override
  final String name;

  final Box<dynamic> box;

  @override
  int get length => box.length;

  @override
  Future<int> clear() => box.clear();
}

/// Coordinates the complete, app-scoped local data reset lifecycle.
class DataResetService {
  DataResetService({
    Iterable<DataResetStore>? stores,
    DataResetFileSystemAdapter? fileSystem,
    DataResetRollbackHook? rollbackHook,
    BusinessWriteCoordinator? businessWrites,
    ManagedOperationLeaseRegistry? managedOperations,
    Future<void> Function()? schemaStateInitializer,
  })  : _stores = List.unmodifiable(stores ?? _defaultStores()),
        _fileSystem = fileSystem ?? const DefaultDataResetFileSystem(),
        _rollbackHook = rollbackHook,
        _businessWrites =
            businessWrites ?? DatabaseService.instance.businessWrites,
        _managedOperations =
            managedOperations ?? DatabaseService.instance.managedOperations,
        _schemaStateInitializer =
            schemaStateInitializer ?? _reinitializeDefaultSchemaState;

  final List<DataResetStore> _stores;
  final DataResetFileSystemAdapter _fileSystem;
  final DataResetRollbackHook? _rollbackHook;
  final BusinessWriteCoordinator _businessWrites;
  final ManagedOperationLeaseRegistry _managedOperations;
  final Future<void> Function() _schemaStateInitializer;

  bool _resetInProgress = false;

  Future<DataResetPreview> preview() async {
    final boxEntryCounts = <String, int>{
      for (final name in StorageKeys.managedBoxNames) name: 0,
    };
    for (final store in _stores) {
      boxEntryCounts[store.name] = store.length;
    }
    final fileSystemPreview = await _fileSystem.preview();
    return DataResetPreview(
      boxEntryCounts: boxEntryCounts,
      privatePhotoCount: fileSystemPreview.privatePhotoCount,
      privatePhotoSizeBytes: fileSystemPreview.privatePhotoSizeBytes,
      restoreOperationCount: fileSystemPreview.restoreOperationCount,
      stagedRestoreBackupCount: fileSystemPreview.stagedRestoreBackupCount,
      stagedRestoreBackupSizeBytes:
          fileSystemPreview.stagedRestoreBackupSizeBytes,
      stagedRestorePhotoCount: fileSystemPreview.stagedRestorePhotoCount,
      stagedRestorePhotoSizeBytes:
          fileSystemPreview.stagedRestorePhotoSizeBytes,
      restoreOperationArtifactCount:
          fileSystemPreview.restoreOperationArtifactCount,
      restoreOperationArtifactSizeBytes:
          fileSystemPreview.restoreOperationArtifactSizeBytes,
      rollbackSnapshotCount: fileSystemPreview.rollbackSnapshotCount,
      rollbackSnapshotSizeBytes: fileSystemPreview.rollbackSnapshotSizeBytes,
      restoreSnapshotArtifactCount:
          fileSystemPreview.restoreSnapshotArtifactCount,
      restoreSnapshotArtifactSizeBytes:
          fileSystemPreview.restoreSnapshotArtifactSizeBytes,
      temporaryEntryCount: fileSystemPreview.temporaryEntryCount,
      cacheEntryCount: fileSystemPreview.cacheEntryCount,
      backupOperationArtifactCount:
          fileSystemPreview.backupOperationArtifactCount,
      backupOperationArtifactSizeBytes:
          fileSystemPreview.backupOperationArtifactSizeBytes,
      quarantineFileCount: fileSystemPreview.quarantineFileCount,
      quarantineSizeBytes: fileSystemPreview.quarantineSizeBytes,
    );
  }

  Future<DataResetResult> reset({required DataResetPreview preview}) async {
    if (_resetInProgress) {
      return DataResetResult(
        successfulItemCount: 0,
        failures: const [
          DataResetFailure(
            stage: DataResetFailureStage.execution,
            item: 'DataResetService',
            reason: '已有数据清理任务正在执行。',
          ),
        ],
      );
    }
    _resetInProgress = true;
    BusinessWriteSuspension? suspension;

    try {
      try {
        suspension = await _businessWrites.suspend();
      } catch (error) {
        return DataResetResult(
          successfulItemCount: 0,
          failures: [
            DataResetFailure(
              stage: DataResetFailureStage.execution,
              item: 'BusinessWriteCoordinator',
              reason: '无法启动数据清理；Restore 或其他破坏性操作正在执行：$error',
            ),
          ],
        );
      }

      final activeOperations = _managedOperations.snapshotActiveOperations();
      if (activeOperations.isNotEmpty) {
        return DataResetResult(
          successfulItemCount: 0,
          failures: [
            DataResetFailure(
              stage: DataResetFailureStage.activeOperations,
              item: activeOperations
                  .map((item) => '${item.type.name}:${item.operationId}')
                  .join(', '),
              reason: '存在正在使用受管文件的 Backup、Restore 或照片清理任务；'
                  '本次清空未执行任何破坏性步骤。',
            ),
          ],
        );
      }

      DataResetRollbackCheckpoint? checkpoint;
      final rollbackHook = _rollbackHook;
      if (rollbackHook != null) {
        try {
          checkpoint = await rollbackHook.prepare(preview);
        } catch (error) {
          return DataResetResult(
            successfulItemCount: 0,
            failures: [
              DataResetFailure(
                stage: DataResetFailureStage.rollbackPreparation,
                item: '清理前 checkpoint',
                reason: error.toString(),
              ),
            ],
          );
        }
      }

      var successfulItemCount = 0;
      var clearedRestoreOperationCount = 0;
      var clearedStagedRestoreBackupCount = 0;
      var clearedStagedRestorePhotoCount = 0;
      var clearedRestoreOperationArtifactCount = 0;
      var clearedRollbackSnapshotCount = 0;
      var clearedRestoreSnapshotArtifactCount = 0;
      var clearedBackupOperationArtifactCount = 0;
      var clearedQuarantineFileCount = 0;
      final failures = <DataResetFailure>[];

      for (final store in _stores) {
        final before = store.length;
        try {
          await store.clear();
          final remaining = store.length;
          successfulItemCount += max(0, before - remaining);
          if (remaining > 0) {
            failures.add(
              DataResetFailure(
                stage: DataResetFailureStage.hiveBox,
                item: store.name,
                reason: '清理完成后仍有 $remaining 条记录。',
              ),
            );
          }
        } catch (error) {
          successfulItemCount += max(0, before - store.length);
          failures.add(
            DataResetFailure(
              stage: DataResetFailureStage.hiveBox,
              item: store.name,
              reason: error.toString(),
            ),
          );
        }
      }

      try {
        final managedFilesResult = await _fileSystem.clearManagedFiles();
        successfulItemCount += managedFilesResult.successfulItemCount;
        clearedBackupOperationArtifactCount =
            managedFilesResult.clearedBackupOperationArtifactCount;
        clearedQuarantineFileCount =
            managedFilesResult.clearedQuarantineFileCount;
        failures.addAll(managedFilesResult.failures);
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: DataResetFailureStage.execution,
            item: 'App 管理目录',
            reason: error.toString(),
          ),
        );
      }

      try {
        await _schemaStateInitializer();
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: DataResetFailureStage.schemaReinitialization,
            item: StorageKeys.boxMetadata,
            reason: error.toString(),
          ),
        );
      }

      try {
        final operationsResult = await _fileSystem.clearRestoreOperations();
        successfulItemCount += operationsResult.successfulItemCount;
        clearedRestoreOperationCount =
            operationsResult.clearedRestoreOperationCount;
        clearedStagedRestoreBackupCount =
            operationsResult.clearedStagedRestoreBackupCount;
        clearedStagedRestorePhotoCount =
            operationsResult.clearedStagedRestorePhotoCount;
        clearedRestoreOperationArtifactCount =
            operationsResult.clearedRestoreOperationArtifactCount;
        failures.addAll(operationsResult.failures);
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: DataResetFailureStage.restoreOperations,
            item: 'restore_operations',
            reason: error.toString(),
          ),
        );
      }

      try {
        final fileSystemResult = await _fileSystem.clearRestoreSnapshots();
        successfulItemCount += fileSystemResult.successfulItemCount;
        clearedRollbackSnapshotCount =
            fileSystemResult.clearedRollbackSnapshotCount;
        clearedRestoreSnapshotArtifactCount =
            fileSystemResult.clearedRestoreSnapshotArtifactCount;
        failures.addAll(fileSystemResult.failures);
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: DataResetFailureStage.restoreSnapshots,
            item: 'restore_snapshots',
            reason: error.toString(),
          ),
        );
      }

      return DataResetResult(
        successfulItemCount: successfulItemCount,
        failures: failures,
        clearedRestoreOperationCount: clearedRestoreOperationCount,
        clearedStagedRestoreBackupCount: clearedStagedRestoreBackupCount,
        clearedStagedRestorePhotoCount: clearedStagedRestorePhotoCount,
        clearedRestoreOperationArtifactCount:
            clearedRestoreOperationArtifactCount,
        clearedRollbackSnapshotCount: clearedRollbackSnapshotCount,
        clearedRestoreSnapshotArtifactCount:
            clearedRestoreSnapshotArtifactCount,
        clearedBackupOperationArtifactCount:
            clearedBackupOperationArtifactCount,
        clearedQuarantineFileCount: clearedQuarantineFileCount,
        rollbackCheckpoint: checkpoint,
      );
    } finally {
      suspension?.release();
      _resetInProgress = false;
    }
  }

  static Iterable<DataResetStore> _defaultStores() sync* {
    for (final name in StorageKeys.managedBoxNames) {
      yield HiveDataResetStore(name, Hive.box<dynamic>(name));
    }
  }

  static Future<void> _reinitializeDefaultSchemaState() async {
    final result = await MigrationService(
      metadataBox: Hive.box<dynamic>(StorageKeys.boxMetadata),
    ).migrate();
    if (!result.isSuccess) {
      throw StateError(
        result.errorDescription ?? 'Unable to reinitialize schema metadata.',
      );
    }
  }
}
