enum DataResetFailureStage {
  activeOperations,
  rollbackPreparation,
  hiveBox,
  privatePhotos,
  restoreOperations,
  restoreOperationBackups,
  restoreOperationPhotos,
  restoreOperationArtifacts,
  restoreSnapshots,
  restoreSnapshotArtifacts,
  backupOperations,
  photoDeleteQuarantine,
  temporaryFiles,
  appCache,
  schemaReinitialization,
  execution,
}

extension DataResetFailureStageText on DataResetFailureStage {
  String get label => switch (this) {
        DataResetFailureStage.activeOperations => '活跃文件操作',
        DataResetFailureStage.rollbackPreparation => '回滚准备',
        DataResetFailureStage.hiveBox => '本地数据库',
        DataResetFailureStage.privatePhotos => '私有照片',
        DataResetFailureStage.restoreOperations => 'Restore operation 目录',
        DataResetFailureStage.restoreOperationBackups => 'Staged backup',
        DataResetFailureStage.restoreOperationPhotos => 'Staged photo',
        DataResetFailureStage.restoreOperationArtifacts =>
          'Restore operation artifact',
        DataResetFailureStage.restoreSnapshots => 'Rollback snapshot archive',
        DataResetFailureStage.restoreSnapshotArtifacts =>
          'Snapshot cleanup artifact',
        DataResetFailureStage.backupOperations => 'Backup staging operation',
        DataResetFailureStage.photoDeleteQuarantine =>
          'Photo delete quarantine',
        DataResetFailureStage.temporaryFiles => '临时文件',
        DataResetFailureStage.appCache => 'App 缓存',
        DataResetFailureStage.schemaReinitialization => 'Schema 元数据',
        DataResetFailureStage.execution => '清理任务',
      };
}

class DataResetFailure {
  const DataResetFailure({
    required this.stage,
    required this.item,
    required this.reason,
  });

  final DataResetFailureStage stage;
  final String item;
  final String reason;
}

class DataResetFileSystemPreview {
  const DataResetFileSystemPreview({
    required this.privatePhotoCount,
    required this.privatePhotoSizeBytes,
    required this.restoreOperationCount,
    required this.stagedRestoreBackupCount,
    required this.stagedRestoreBackupSizeBytes,
    required this.stagedRestorePhotoCount,
    required this.stagedRestorePhotoSizeBytes,
    required this.restoreOperationArtifactCount,
    required this.restoreOperationArtifactSizeBytes,
    required this.rollbackSnapshotCount,
    required this.rollbackSnapshotSizeBytes,
    required this.restoreSnapshotArtifactCount,
    required this.restoreSnapshotArtifactSizeBytes,
    required this.temporaryEntryCount,
    required this.cacheEntryCount,
    this.backupOperationArtifactCount = 0,
    this.backupOperationArtifactSizeBytes = 0,
    this.quarantineFileCount = 0,
    this.quarantineSizeBytes = 0,
  });

  static const empty = DataResetFileSystemPreview(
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
    restoreSnapshotArtifactCount: 0,
    restoreSnapshotArtifactSizeBytes: 0,
    temporaryEntryCount: 0,
    cacheEntryCount: 0,
    backupOperationArtifactCount: 0,
    backupOperationArtifactSizeBytes: 0,
    quarantineFileCount: 0,
    quarantineSizeBytes: 0,
  );

  final int privatePhotoCount;
  final int privatePhotoSizeBytes;
  final int restoreOperationCount;
  final int stagedRestoreBackupCount;
  final int stagedRestoreBackupSizeBytes;
  final int stagedRestorePhotoCount;
  final int stagedRestorePhotoSizeBytes;
  final int restoreOperationArtifactCount;
  final int restoreOperationArtifactSizeBytes;
  final int rollbackSnapshotCount;
  final int rollbackSnapshotSizeBytes;
  final int restoreSnapshotArtifactCount;
  final int restoreSnapshotArtifactSizeBytes;
  final int temporaryEntryCount;
  final int cacheEntryCount;
  final int backupOperationArtifactCount;
  final int backupOperationArtifactSizeBytes;
  final int quarantineFileCount;
  final int quarantineSizeBytes;
}

class DataResetFileSystemResult {
  const DataResetFileSystemResult({
    required this.successfulItemCount,
    required this.failures,
    this.clearedRestoreOperationCount = 0,
    this.clearedStagedRestoreBackupCount = 0,
    this.clearedStagedRestorePhotoCount = 0,
    this.clearedRestoreOperationArtifactCount = 0,
    this.clearedRollbackSnapshotCount = 0,
    this.clearedRestoreSnapshotArtifactCount = 0,
    this.clearedBackupOperationArtifactCount = 0,
    this.clearedQuarantineFileCount = 0,
  });

  static const empty = DataResetFileSystemResult(
    successfulItemCount: 0,
    failures: [],
    clearedRestoreOperationCount: 0,
    clearedStagedRestoreBackupCount: 0,
    clearedStagedRestorePhotoCount: 0,
    clearedRestoreOperationArtifactCount: 0,
    clearedRollbackSnapshotCount: 0,
    clearedRestoreSnapshotArtifactCount: 0,
    clearedBackupOperationArtifactCount: 0,
    clearedQuarantineFileCount: 0,
  );

  final int successfulItemCount;
  final List<DataResetFailure> failures;
  final int clearedRestoreOperationCount;
  final int clearedStagedRestoreBackupCount;
  final int clearedStagedRestorePhotoCount;
  final int clearedRestoreOperationArtifactCount;
  final int clearedRollbackSnapshotCount;
  final int clearedRestoreSnapshotArtifactCount;
  final int clearedBackupOperationArtifactCount;
  final int clearedQuarantineFileCount;
}

abstract interface class DataResetFileSystemAdapter {
  Future<DataResetFileSystemPreview> preview();

  Future<DataResetFileSystemResult> clearManagedFiles();

  Future<DataResetFileSystemResult> clearRestoreOperations();

  Future<DataResetFileSystemResult> clearRestoreSnapshots();
}

abstract interface class DataResetStore {
  String get name;

  int get length;

  Future<int> clear();
}

class DataResetPreview {
  DataResetPreview({
    required Map<String, int> boxEntryCounts,
    required this.privatePhotoCount,
    required this.privatePhotoSizeBytes,
    required this.restoreOperationCount,
    required this.stagedRestoreBackupCount,
    required this.stagedRestoreBackupSizeBytes,
    required this.stagedRestorePhotoCount,
    required this.stagedRestorePhotoSizeBytes,
    required this.restoreOperationArtifactCount,
    required this.restoreOperationArtifactSizeBytes,
    required this.rollbackSnapshotCount,
    required this.rollbackSnapshotSizeBytes,
    required this.restoreSnapshotArtifactCount,
    required this.restoreSnapshotArtifactSizeBytes,
    required this.temporaryEntryCount,
    required this.cacheEntryCount,
    this.backupOperationArtifactCount = 0,
    this.backupOperationArtifactSizeBytes = 0,
    this.quarantineFileCount = 0,
    this.quarantineSizeBytes = 0,
  }) : boxEntryCounts = Map.unmodifiable(boxEntryCounts);

  final Map<String, int> boxEntryCounts;
  final int privatePhotoCount;
  final int privatePhotoSizeBytes;
  final int restoreOperationCount;
  final int stagedRestoreBackupCount;
  final int stagedRestoreBackupSizeBytes;
  final int stagedRestorePhotoCount;
  final int stagedRestorePhotoSizeBytes;
  final int restoreOperationArtifactCount;
  final int restoreOperationArtifactSizeBytes;
  final int rollbackSnapshotCount;
  final int rollbackSnapshotSizeBytes;
  final int restoreSnapshotArtifactCount;
  final int restoreSnapshotArtifactSizeBytes;
  final int temporaryEntryCount;
  final int cacheEntryCount;
  final int backupOperationArtifactCount;
  final int backupOperationArtifactSizeBytes;
  final int quarantineFileCount;
  final int quarantineSizeBytes;

  int countForBox(String boxName) => boxEntryCounts[boxName] ?? 0;

  int get totalBoxEntryCount =>
      boxEntryCounts.values.fold(0, (total, count) => total + count);

  List<String> get upcomingDeletionItems => const [
        '行程、足迹、照片与攻略记录',
        '设置、登录账号与维护模式数据',
        '数据生命周期与 Schema 元数据（随后重建当前版本）',
        'Travel Mate 私有 imported_photos 照片副本',
        'Travel Mate 内部 restore_operations 恢复暂存数据',
        'Travel Mate 内部 restore_snapshots rollback archives 与关联清理文件',
        'Travel Mate 内部 backup_operations 一致快照暂存数据',
        'Travel Mate 内部 photo_delete_quarantine 受管删除残留',
        'Travel Mate 临时生成文件',
        'Travel Mate App 缓存',
      ];
}

class DataResetRollbackCheckpoint {
  const DataResetRollbackCheckpoint({
    required this.id,
    required this.createdAt,
    this.payload,
  });

  final String id;
  final DateTime createdAt;

  /// Opaque state owned by a future backup/restore implementation.
  final Object? payload;
}

/// Extension point for a future pre-reset backup and rollback implementation.
///
/// [prepare] is called before the first destructive operation. A preparation
/// failure aborts the reset. [rollback] is deliberately never called by the
/// v0.35 reset flow; it defines the future restore-side contract only.
abstract interface class DataResetRollbackHook {
  Future<DataResetRollbackCheckpoint> prepare(DataResetPreview preview);

  Future<void> rollback(DataResetRollbackCheckpoint checkpoint);
}

class DataResetResult {
  DataResetResult({
    required this.successfulItemCount,
    required List<DataResetFailure> failures,
    this.clearedRestoreOperationCount = 0,
    this.clearedStagedRestoreBackupCount = 0,
    this.clearedStagedRestorePhotoCount = 0,
    this.clearedRestoreOperationArtifactCount = 0,
    this.clearedRollbackSnapshotCount = 0,
    this.clearedRestoreSnapshotArtifactCount = 0,
    this.clearedBackupOperationArtifactCount = 0,
    this.clearedQuarantineFileCount = 0,
    this.rollbackCheckpoint,
  }) : failures = List.unmodifiable(failures);

  final int successfulItemCount;
  final List<DataResetFailure> failures;
  final int clearedRestoreOperationCount;
  final int clearedStagedRestoreBackupCount;
  final int clearedStagedRestorePhotoCount;
  final int clearedRestoreOperationArtifactCount;
  final int clearedRollbackSnapshotCount;
  final int clearedRestoreSnapshotArtifactCount;
  final int clearedBackupOperationArtifactCount;
  final int clearedQuarantineFileCount;
  final DataResetRollbackCheckpoint? rollbackCheckpoint;

  bool get isSuccess => failures.isEmpty;
  int get failedItemCount => failures.length;
}
