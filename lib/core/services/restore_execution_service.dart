import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../constants/app_constants.dart';
import '../constants/storage_keys.dart';
import 'backup_reader.dart';
import 'backup_service.dart';
import 'business_write_coordinator.dart';
import 'database_service.dart';
import 'managed_path_safety.dart';
import 'migration_service.dart';
import 'restore_integrity_checker.dart';
import 'restore_preview.dart';
import 'secure_managed_file.dart';

enum RestoreExecutionStage {
  validation,
  diskCapacity,
  rollbackSnapshot,
  photoStaging,
  integrity,
  writeSuspension,
  hiveData,
  privatePhotos,
  migration,
  verification,
  rollback,
}

extension RestoreExecutionStageText on RestoreExecutionStage {
  String get label => switch (this) {
        RestoreExecutionStage.validation => '备份校验',
        RestoreExecutionStage.diskCapacity => '磁盘空间检查',
        RestoreExecutionStage.rollbackSnapshot => '回滚快照',
        RestoreExecutionStage.photoStaging => '照片预处理',
        RestoreExecutionStage.integrity => '恢复完整性校验',
        RestoreExecutionStage.writeSuspension => '暂停业务写入',
        RestoreExecutionStage.hiveData => 'Hive 数据恢复',
        RestoreExecutionStage.privatePhotos => '私有照片恢复',
        RestoreExecutionStage.migration => 'Schema migration',
        RestoreExecutionStage.verification => '恢复后校验',
        RestoreExecutionStage.rollback => '自动回滚',
      };
}

class RestoreExecutionException implements Exception {
  const RestoreExecutionException({required this.stage, required this.message});

  final RestoreExecutionStage stage;
  final String message;

  @override
  String toString() => 'RestoreExecutionException(${stage.name}): $message';
}

class RestoreExecutionResult {
  const RestoreExecutionResult._({
    required this.isSuccess,
    required this.restoredRecordCount,
    required this.restoredPhotoCount,
    this.rollbackSnapshot,
    this.failureStage,
    this.errorDescription,
    this.rollbackAttempted = false,
    this.rollbackSucceeded = false,
    this.hiveRollbackSucceeded = false,
    this.photoRollbackSucceeded = false,
  });

  factory RestoreExecutionResult.success({
    required int restoredRecordCount,
    required int restoredPhotoCount,
    required File rollbackSnapshot,
  }) {
    return RestoreExecutionResult._(
      isSuccess: true,
      restoredRecordCount: restoredRecordCount,
      restoredPhotoCount: restoredPhotoCount,
      rollbackSnapshot: rollbackSnapshot,
    );
  }

  factory RestoreExecutionResult.failure({
    required RestoreExecutionStage failureStage,
    required Object error,
    File? rollbackSnapshot,
    bool rollbackAttempted = false,
    bool rollbackSucceeded = false,
    bool hiveRollbackSucceeded = false,
    bool photoRollbackSucceeded = false,
  }) {
    return RestoreExecutionResult._(
      isSuccess: false,
      restoredRecordCount: 0,
      restoredPhotoCount: 0,
      rollbackSnapshot: rollbackSnapshot,
      failureStage: failureStage,
      errorDescription: error.toString(),
      rollbackAttempted: rollbackAttempted,
      rollbackSucceeded: rollbackSucceeded,
      hiveRollbackSucceeded: hiveRollbackSucceeded,
      photoRollbackSucceeded: photoRollbackSucceeded,
    );
  }

  final bool isSuccess;
  final int restoredRecordCount;
  final int restoredPhotoCount;
  final File? rollbackSnapshot;
  final RestoreExecutionStage? failureStage;
  final String? errorDescription;
  final bool rollbackAttempted;
  final bool rollbackSucceeded;
  final bool hiveRollbackSucceeded;
  final bool photoRollbackSucceeded;
}

abstract interface class RestoreCapacityGuard {
  Future<void> ensureAvailable({
    required Directory workspace,
    required int requiredBytes,
  });
}

/// Full writes are flushed and still remain the authoritative ENOSPC check.
/// This probe catches an unavailable/read-only workspace before snapshotting.
class DefaultRestoreCapacityGuard implements RestoreCapacityGuard {
  const DefaultRestoreCapacityGuard();

  @override
  Future<void> ensureAvailable({
    required Directory workspace,
    required int requiredBytes,
  }) async {
    if (Platform.isMacOS || (Platform.isLinux && !Platform.isAndroid)) {
      try {
        final result = await Process.run('/bin/df', ['-Pk', workspace.path]);
        final lines = result.stdout.toString().trim().split('\n');
        final columns = lines.last.trim().split(RegExp(r'\s+'));
        final availableKib =
            columns.length >= 4 ? int.tryParse(columns[3]) : null;
        if (result.exitCode == 0 &&
            availableKib != null &&
            availableKib * 1024 < requiredBytes) {
          throw FileSystemException(
            'Insufficient disk space for rollback and restore staging.',
            workspace.path,
          );
        }
      } on FileSystemException {
        rethrow;
      } catch (_) {
        // Sandboxed platforms may not expose df; flushed writes remain the
        // final ENOSPC guard before any destructive step.
      }
    }
    final probe = File(p.join(workspace.path, '.capacity-probe'));
    try {
      await probe.writeAsBytes(const [0], flush: true);
    } finally {
      if (await probe.exists()) await probe.delete();
    }
  }
}

typedef RestoreStageHook = Future<void> Function(RestoreExecutionStage stage);
typedef RestoreHiveBoxWriteHook = Future<void> Function(String boxName);
typedef RestoreFaultHook = Future<void> Function();
typedef RestoreMigrationRunner = Future<MigrationResult> Function(
  Box<dynamic> metadataBox,
);

/// Replaces the six portable Hive boxes and app-owned imported photos as one
/// rollback-protected operation. auth_box and admin_box are never touched.
class RestoreExecutionService {
  RestoreExecutionService({
    Map<String, Box<dynamic>>? boxes,
    BackupReader reader = const BackupReader(),
    BackupService? rollbackBackupService,
    Future<Directory> Function()? applicationSupportDirectoryResolver,
    BusinessWriteCoordinator? businessWrites,
    RestoreCapacityGuard capacityGuard = const DefaultRestoreCapacityGuard(),
    RestoreMigrationRunner? migrationRunner,
    RestoreIntegrityChecker integrityChecker = const RestoreIntegrityChecker(),
    RestoreStageHook? onStage,
    RestoreHiveBoxWriteHook? afterHiveBoxWrite,
    RestoreFaultHook? duringPhotoSwap,
    RestoreFaultHook? afterHiveRollback,
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
    DateTime Function()? clock,
  })  : _boxes = boxes ?? _defaultBoxes(),
        _reader = reader,
        _rollbackBackupService = rollbackBackupService,
        _applicationSupportDirectoryResolver =
            applicationSupportDirectoryResolver ??
                getApplicationSupportDirectory,
        _businessWrites =
            businessWrites ?? DatabaseService.instance.businessWrites,
        _capacityGuard = capacityGuard,
        _migrationRunner = migrationRunner ?? _runDefaultMigration,
        _integrityChecker = integrityChecker,
        _onStage = onStage,
        _afterHiveBoxWrite = afterHiveBoxWrite,
        _duringPhotoSwap = duringPhotoSwap,
        _afterHiveRollback = afterHiveRollback,
        _secureFiles = secureFiles,
        _clock = clock ?? DateTime.now {
    for (final name in _restoredBoxNames) {
      if (!_boxes.containsKey(name)) {
        throw ArgumentError('Missing restore box: $name');
      }
    }
  }

  static const String rollbackDirectoryName = 'restore_snapshots';
  static const String operationDirectoryName = 'restore_operations';
  static const String stagedBackupFileName =
      'incoming${BackupService.fileExtension}';
  static const String stagedPhotosDirectoryName = 'staged_imported_photos';
  static const Uuid _uuid = Uuid();

  final Map<String, Box<dynamic>> _boxes;
  final BackupReader _reader;
  final BackupService? _rollbackBackupService;
  final Future<Directory> Function() _applicationSupportDirectoryResolver;
  final BusinessWriteCoordinator _businessWrites;
  final RestoreCapacityGuard _capacityGuard;
  final RestoreMigrationRunner _migrationRunner;
  final RestoreIntegrityChecker _integrityChecker;
  final RestoreStageHook? _onStage;
  final RestoreHiveBoxWriteHook? _afterHiveBoxWrite;
  final RestoreFaultHook? _duringPhotoSwap;
  final RestoreFaultHook? _afterHiveRollback;
  final SecureManagedFileAccess _secureFiles;
  final DateTime Function() _clock;

  bool _restoreInProgress = false;

  Future<RestoreExecutionResult> restore(File selectedBackup) =>
      _restore(selectedBackup);

  Future<RestoreExecutionResult> restorePrepared(
    RestorePreviewSession session,
  ) async {
    if (_restoreInProgress) {
      Object error = StateError('A restore operation is already running.');
      try {
        await session.cancel();
      } catch (cleanupError) {
        error = StateError(
          'A restore operation is already running, and the prepared '
          'workspace cleanup failed: $cleanupError',
        );
      }
      return RestoreExecutionResult.failure(
        failureStage: RestoreExecutionStage.validation,
        error: error,
      );
    }
    if (!session.claimForExecution()) {
      return RestoreExecutionResult.failure(
        failureStage: RestoreExecutionStage.validation,
        error: StateError('The prepared Restore session is no longer active.'),
      );
    }
    try {
      return await _restore(
        session.managedBackup,
        preparedSession: session,
      );
    } finally {
      session.finishExecution();
    }
  }

  Future<RestoreExecutionResult> _restore(
    File selectedBackup, {
    RestorePreviewSession? preparedSession,
  }) async {
    if (_restoreInProgress) {
      return RestoreExecutionResult.failure(
        failureStage: RestoreExecutionStage.validation,
        error: StateError('A restore operation is already running.'),
      );
    }
    _restoreInProgress = true;

    RestoreExecutionStage currentStage = RestoreExecutionStage.validation;
    File? rollbackSnapshot;
    Directory? operationDirectory = preparedSession?.operationDirectory;
    BusinessWriteSuspension? suspension;
    _LiveHiveSnapshot? liveHiveSnapshot;
    _PhotoDirectorySwap? photoSwap;
    var destructiveWorkStarted = false;

    try {
      final support = await _validatedSupportDirectory();
      // The operation workspace contains a complete backup and private-photo
      // copies. Hold the shared destructive-operation barrier before creating
      // it so Data Reset can never delete a live Restore workspace.
      suspension = await _businessWrites.suspend();
      final operationsRoot = await _managedChildDirectory(
        support,
        operationDirectoryName,
      );
      final snapshotsRoot = await _managedChildDirectory(
        support,
        rollbackDirectoryName,
      );
      final importedPhotos = Directory(
        p.join(support.path, 'imported_photos'),
      );
      ManagedPathSafety.ensureWithinRoot(
        support.path,
        importedPhotos.path,
      );
      await _validateImportedPhotos(importedPhotos);

      final File stagedBackup;
      if (preparedSession == null) {
        operationDirectory = await ManagedPathSafety.validateRealDirectory(
          Directory(p.join(operationsRoot.path, _uuid.v4())),
          createIfMissing: true,
        );
        ManagedPathSafety.ensureWithinRoot(
          operationsRoot.path,
          operationDirectory.path,
        );
        stagedBackup = File(
          p.join(operationDirectory.path, stagedBackupFileName),
        );
        await _stageSelectedBackup(selectedBackup, stagedBackup);
      } else {
        operationDirectory = await _validatePreparedSession(
          preparedSession,
          operationsRoot: operationsRoot,
        );
        stagedBackup = preparedSession.managedBackup;
      }

      await _enterStage(currentStage);
      final backup = await _reader.read(stagedBackup);
      if (preparedSession != null &&
          backup.manifest.checksum != preparedSession.manifestChecksum) {
        throw const RestoreExecutionException(
          stage: RestoreExecutionStage.validation,
          message: 'Prepared backup manifest identity changed after Preview.',
        );
      }

      currentStage = RestoreExecutionStage.diskCapacity;
      await _enterStage(currentStage);
      final existingPhotoBytes = await _directoryFileBytes(importedPhotos);
      final requiredBytes = await stagedBackup.length() +
          existingPhotoBytes +
          backup.privatePhotoSizeBytes * 2 +
          1024 * 1024;
      await _capacityGuard.ensureAvailable(
        workspace: operationDirectory,
        requiredBytes: requiredBytes,
      );

      currentStage = RestoreExecutionStage.photoStaging;
      await _enterStage(currentStage);
      final stagedPhotos = Directory(
        p.join(operationDirectory.path, stagedPhotosDirectoryName),
      );
      final photoDigests = await _extractPrivatePhotos(
        stagedBackup,
        backup,
        stagedPhotos,
      );
      final payload = _mappedPayload(
        backup.data,
        importedPhotos: importedPhotos,
      );
      currentStage = RestoreExecutionStage.integrity;
      await _enterStage(currentStage);
      _integrityChecker.validatePayload(payload.entries);
      await _validatePhotoFiles(
        payload,
        importedPhotos: importedPhotos,
        stagedPhotos: stagedPhotos,
        photoDigests: photoDigests,
      );

      currentStage = RestoreExecutionStage.rollbackSnapshot;
      await _enterStage(currentStage);
      // The barrier acquired before staging remains held, so the durable
      // backup and in-memory rollback image describe the same live state.
      liveHiveSnapshot = _captureLiveHiveSnapshot();
      rollbackSnapshot = File(
        p.join(snapshotsRoot.path, _rollbackFileName()),
      );
      ManagedPathSafety.ensureWithinRoot(
        snapshotsRoot.path,
        rollbackSnapshot.path,
      );
      final rollbackService = _rollbackBackupService ??
          BackupService(
            tripsBox: _boxes[StorageKeys.boxTrips],
            footprintsBox: _boxes[StorageKeys.boxFootprints],
            photosBox: _boxes[StorageKeys.boxPhotos],
            guidesBox: _boxes[StorageKeys.boxGuides],
            settingsBox: _boxes[StorageKeys.boxSettings],
            metadataBox: _boxes[StorageKeys.boxMetadata],
            applicationSupportDirectoryResolver: () async => support,
            importedPhotosDirectoryResolver: () async => importedPhotos,
            businessWrites: _businessWrites,
            coordinateBusinessWrites: false,
            allowMissingPrivatePhotoContentHashForRollback: true,
            clock: _clock,
          );
      await rollbackService.createBackup(
        destination: rollbackSnapshot,
        appVersion: AppConstants.appVersion,
      );

      currentStage = RestoreExecutionStage.writeSuspension;
      await _enterStage(currentStage);
      photoSwap = _PhotoDirectorySwap(
        liveDirectory: importedPhotos,
        stagedDirectory: stagedPhotos,
        previousDirectory: Directory(
          p.join(operationDirectory.path, 'previous_imported_photos'),
        ),
        duringInstall: _duringPhotoSwap,
      );

      currentStage = RestoreExecutionStage.hiveData;
      await _enterStage(currentStage);
      destructiveWorkStarted = true;
      await _replaceHiveData(payload);

      currentStage = RestoreExecutionStage.privatePhotos;
      await _enterStage(currentStage);
      await photoSwap.install();

      currentStage = RestoreExecutionStage.migration;
      await _enterStage(currentStage);
      final migration = await _migrationRunner(
        _boxes[StorageKeys.boxMetadata]!,
      );
      if (!migration.isSuccess) {
        throw RestoreExecutionException(
          stage: currentStage,
          message: migration.errorDescription ?? 'Schema migration failed.',
        );
      }

      currentStage = RestoreExecutionStage.verification;
      await _enterStage(currentStage);
      await _verifyCommittedRestore(
        payload,
        importedPhotos: importedPhotos,
        photoDigests: photoDigests,
      );

      suspension.release();
      suspension = null;
      await _bestEffortDeleteOperationDirectory(operationDirectory);
      operationDirectory = null;
      return RestoreExecutionResult.success(
        restoredRecordCount: payload.recordCount,
        restoredPhotoCount: photoDigests.length,
        rollbackSnapshot: rollbackSnapshot,
      );
    } catch (error) {
      final failedStage =
          error is RestoreExecutionException ? error.stage : currentStage;
      var rollbackAttempted = false;
      var rollbackSucceeded = false;
      var hiveRollbackSucceeded = false;
      var photoRollbackSucceeded = false;
      Object reportedError = error;
      if (destructiveWorkStarted && liveHiveSnapshot != null) {
        rollbackAttempted = true;
        Object? hiveRollbackError;
        Object? photoRollbackError;
        try {
          currentStage = RestoreExecutionStage.rollback;
          await _enterStage(currentStage);
          await _restoreLiveHiveSnapshot(liveHiveSnapshot);
          await _afterHiveRollback?.call();
          hiveRollbackSucceeded = true;
        } catch (error) {
          hiveRollbackError = error;
        }
        try {
          if (photoSwap != null) await photoSwap.rollback();
          photoRollbackSucceeded = true;
        } catch (error) {
          photoRollbackError = error;
        }
        rollbackSucceeded = hiveRollbackSucceeded && photoRollbackSucceeded;
        if (!rollbackSucceeded) {
          reportedError = StateError(
            'Restore failed: $error; automatic rollback failures: '
            'Hive=$hiveRollbackError; Photos=$photoRollbackError',
          );
        }
      }
      suspension?.release();
      suspension = null;
      if (operationDirectory != null && rollbackSucceeded) {
        await _bestEffortDeleteOperationDirectory(operationDirectory);
        operationDirectory = null;
      } else if (operationDirectory != null && !destructiveWorkStarted) {
        await _bestEffortDeleteOperationDirectory(operationDirectory);
        operationDirectory = null;
      }
      return RestoreExecutionResult.failure(
        failureStage: failedStage,
        error: reportedError,
        rollbackSnapshot: rollbackSnapshot,
        rollbackAttempted: rollbackAttempted,
        rollbackSucceeded: rollbackSucceeded,
        hiveRollbackSucceeded: hiveRollbackSucceeded,
        photoRollbackSucceeded: photoRollbackSucceeded,
      );
    } finally {
      suspension?.release();
      _restoreInProgress = false;
    }
  }

  Future<void> _enterStage(RestoreExecutionStage stage) async {
    await _onStage?.call(stage);
  }

  Future<Directory> _validatedSupportDirectory() async {
    return ManagedPathSafety.validateRealDirectory(
      await _applicationSupportDirectoryResolver(),
      createIfMissing: true,
    );
  }

  Future<Directory> _managedChildDirectory(
    Directory support,
    String name,
  ) async {
    final directory = Directory(p.join(support.path, name));
    ManagedPathSafety.ensureWithinRoot(support.path, directory.path);
    return ManagedPathSafety.validateRealDirectory(
      directory,
      requiredBaseName: name,
      createIfMissing: true,
      rejectLinksInTree: true,
    );
  }

  Future<void> _validateImportedPhotos(Directory directory) async {
    await ManagedPathSafety.validateRealDirectory(
      directory,
      requiredBaseName: 'imported_photos',
      rejectLinksInTree: true,
    );
  }

  Future<Directory> _validatePreparedSession(
    RestorePreviewSession session, {
    required Directory operationsRoot,
  }) async {
    if (!session.isActive) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Prepared Restore operation lease is no longer active.',
      );
    }
    final expectedDirectory = p.join(operationsRoot.path, session.operationId);
    if (!p.equals(session.operationDirectory.path, expectedDirectory) ||
        !p.equals(
          session.managedBackup.path,
          p.join(
            expectedDirectory,
            RestorePreviewService.managedBackupFileName,
          ),
        )) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Prepared Restore workspace path is invalid.',
      );
    }
    final operationDirectory = await ManagedPathSafety.validateRealDirectory(
      session.operationDirectory,
      createIfMissing: false,
      rejectLinksInTree: true,
    );
    ManagedPathSafety.ensureWithinRoot(
      operationsRoot.path,
      operationDirectory.path,
    );
    final current = await _secureFiles.inspectManaged(
      root: operationsRoot,
      file: session.managedBackup,
      rejectHardLinks: true,
    );
    if (!current.sameVersion(session.managedIdentity) ||
        current.linkCount != session.managedIdentity.linkCount ||
        current.sha256Value != session.managedIdentity.sha256Value) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Managed backup changed after Restore Preview.',
      );
    }
    return operationDirectory;
  }

  Future<void> _stageSelectedBackup(File source, File destination) async {
    if (!source.path.endsWith(BackupReader.fileExtension)) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Selected file must end with .travelmate-backup.',
      );
    }
    if (!await source.exists()) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Selected backup does not exist.',
      );
    }
    await source.openRead().pipe(destination.openWrite());
    await destination.open(mode: FileMode.append).then((file) async {
      await file.flush();
      await file.close();
    });
  }

  Future<int> _directoryFileBytes(Directory directory) async {
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  Future<Map<String, String>> _extractPrivatePhotos(
    File backupFile,
    BackupReadResult backup,
    Directory destinationRoot,
  ) async {
    await destinationRoot.create();
    final input = InputFileStream(backupFile.path);
    final archive = ZipDecoder().decodeStream(input);
    final digests = <String, String>{};
    try {
      for (final privatePhoto in backup.privatePhotos) {
        final archiveFile = archive.find(privatePhoto.path);
        if (archiveFile == null || !archiveFile.isFile) {
          throw RestoreExecutionException(
            stage: RestoreExecutionStage.photoStaging,
            message: 'Private photo is missing: ${privatePhoto.path}',
          );
        }
        final relativeSegments = privatePhoto.path.split('/').skip(1).toList();
        if (relativeSegments.isEmpty) {
          throw const RestoreExecutionException(
            stage: RestoreExecutionStage.photoStaging,
            message: 'Invalid private photo path.',
          );
        }
        final destination = File(
          p.joinAll([destinationRoot.path, ...relativeSegments]),
        );
        ManagedPathSafety.ensureWithinRoot(
          destinationRoot.path,
          destination.path,
        );
        await destination.parent.create(recursive: true);
        if (await destination.exists()) {
          throw RestoreExecutionException(
            stage: RestoreExecutionStage.photoStaging,
            message: 'Duplicate private photo path: ${privatePhoto.path}',
          );
        }
        final output = OutputFileStream(destination.path);
        try {
          archiveFile.writeContent(output);
        } finally {
          await output.close();
        }
        final actualDigest = await sha256.bind(destination.openRead()).first;
        if (await destination.length() != privatePhoto.sizeBytes) {
          throw RestoreExecutionException(
            stage: RestoreExecutionStage.photoStaging,
            message: 'Private photo size mismatch: ${privatePhoto.path}',
          );
        }
        digests[privatePhoto.path] = actualDigest.toString();
      }
    } finally {
      for (final entry in archive) {
        await entry.close();
      }
      await input.close();
    }
    return Map.unmodifiable(digests);
  }

  _RestorePayload _mappedPayload(
    BackupData data, {
    required Directory importedPhotos,
  }) {
    return _RestorePayload({
      StorageKeys.boxTrips: _mapEntries(data.trips, importedPhotos),
      StorageKeys.boxFootprints: _mapEntries(data.footprints, importedPhotos),
      StorageKeys.boxPhotos: _mapPhotoEntries(data.photos, importedPhotos),
      StorageKeys.boxGuides: _mapEntries(data.guides, importedPhotos),
      StorageKeys.boxSettings: _mapEntries(data.settings, importedPhotos),
      StorageKeys.boxMetadata: _mapEntries(data.metadata, importedPhotos),
    });
  }

  List<BackupEntry> _mapEntries(
    List<BackupEntry> entries,
    Directory importedPhotos,
  ) {
    final keys = <Object?>{};
    return List.unmodifiable([
      for (final entry in entries)
        BackupEntry(
          key: _validatedHiveKey(entry.key, keys),
          value: _mapPortablePhotoPaths(
            entry.value,
            importedPhotos: importedPhotos,
          ),
        ),
    ]);
  }

  List<BackupEntry> _mapPhotoEntries(
    List<BackupEntry> entries,
    Directory importedPhotos,
  ) {
    return [
      for (final entry in _mapEntries(entries, importedPhotos))
        BackupEntry(
          key: entry.key,
          value: _withExplicitPhotoStorageState(entry.value),
        ),
    ];
  }

  Object? _withExplicitPhotoStorageState(Object? value) {
    if (value is! Map) return value;
    final record = Map<Object?, Object?>.from(value);
    final path = record['path'];
    if (path == null || path is String && path.trim().isEmpty) {
      record['path'] = null;
      record['storageState'] = 'externalUnavailable';
    } else {
      record['storageState'] ??= 'available';
    }
    return record;
  }

  Object _validatedHiveKey(Object? key, Set<Object?> seen) {
    if (key is! String && key is! int) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Backup contains an unsupported Hive key.',
      );
    }
    if (!seen.add(key)) {
      throw RestoreExecutionException(
        stage: RestoreExecutionStage.validation,
        message: 'Backup contains a duplicate Hive key: $key',
      );
    }
    return key as Object;
  }

  Object? _mapPortablePhotoPaths(
    Object? value, {
    required Directory importedPhotos,
    String? field,
  }) {
    if (value is Uint8List) return Uint8List.fromList(value);
    if (value is List) {
      return value
          .map(
            (item) => _mapPortablePhotoPaths(
              item,
              importedPhotos: importedPhotos,
              field: field,
            ),
          )
          .toList();
    }
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(
          _cloneHiveValue(key),
          _mapPortablePhotoPaths(
            item,
            importedPhotos: importedPhotos,
            field: key is String ? key : null,
          ),
        ),
      );
    }
    if (value is String &&
        _portablePathFields.contains(field) &&
        value.startsWith('photos/')) {
      final relative = value.split('/').skip(1).toList();
      final mapped = p.normalize(p.joinAll([importedPhotos.path, ...relative]));
      ManagedPathSafety.ensureWithinRoot(importedPhotos.path, mapped);
      return mapped;
    }
    return value;
  }

  Future<void> _validatePhotoFiles(
    _RestorePayload payload, {
    required Directory importedPhotos,
    required Directory stagedPhotos,
    required Map<String, String> photoDigests,
  }) async {
    final photos = _recordMaps(payload[StorageKeys.boxPhotos]);
    for (final photo in photos) {
      final pathValue = photo['path'];
      if (pathValue is! String ||
          !p.isWithin(importedPhotos.path, p.normalize(pathValue))) {
        continue;
      }
      final relative = p.relative(pathValue, from: importedPhotos.path);
      final archivePath = p.posix.joinAll(['photos', ...p.split(relative)]);
      final expectedDigest = photoDigests[archivePath];
      if (expectedDigest == null) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.photoStaging,
          message: 'Photo.path has no restored private file: $archivePath',
        );
      }
      final staged = File(p.join(stagedPhotos.path, relative));
      if (!await staged.exists()) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.photoStaging,
          message: 'Staged photo is missing: $archivePath',
        );
      }
      final actual = (await sha256.bind(staged.openRead()).first).toString();
      if (actual != expectedDigest) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.photoStaging,
          message: 'Staged photo checksum mismatch: $archivePath',
        );
      }
      final contentHash = photo['contentHash'];
      if (contentHash is String &&
          RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(contentHash) &&
          contentHash.toLowerCase() != actual) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.photoStaging,
          message: 'Photo.contentHash does not match $archivePath',
        );
      }
    }
  }

  List<Map<Object?, Object?>> _recordMaps(List<BackupEntry> entries) {
    return [
      for (final entry in entries)
        if (entry.value is Map)
          Map<Object?, Object?>.from(entry.value! as Map)
        else
          throw const RestoreExecutionException(
            stage: RestoreExecutionStage.validation,
            message: 'A restored business record is not an object.',
          ),
    ];
  }

  _LiveHiveSnapshot _captureLiveHiveSnapshot() {
    return _LiveHiveSnapshot({
      for (final name in _restoredBoxNames)
        name: [
          for (final key in _boxes[name]!.keys)
            MapEntry(
              _cloneHiveValue(key),
              _cloneHiveValue(_boxes[name]!.get(key)),
            ),
        ],
    });
  }

  Future<void> _replaceHiveData(_RestorePayload payload) async {
    for (final name in _restoredBoxNames) {
      final box = _boxes[name]!;
      await box.clear();
      for (final entry in payload[name]) {
        await box.put(entry.key, _cloneHiveValue(entry.value));
      }
      await box.flush();
      await _afterHiveBoxWrite?.call(name);
    }
  }

  Future<void> _restoreLiveHiveSnapshot(_LiveHiveSnapshot snapshot) async {
    for (final name in _restoredBoxNames) {
      final box = _boxes[name]!;
      await box.clear();
      for (final entry in snapshot.entries[name]!) {
        await box.put(
          _cloneHiveValue(entry.key),
          _cloneHiveValue(entry.value),
        );
      }
      await box.flush();
    }
  }

  Future<void> _verifyCommittedRestore(
    _RestorePayload payload, {
    required Directory importedPhotos,
    required Map<String, String> photoDigests,
  }) async {
    _integrityChecker.validateHive(
      _boxes,
      expectedEntries: payload.entries,
    );
    for (final name in _restoredBoxNames.where(
      (item) => item != StorageKeys.boxMetadata,
    )) {
      if (_boxes[name]!.length != payload[name].length) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.verification,
          message: '$name record count changed during restore.',
        );
      }
    }
    if (_boxes[StorageKeys.boxMetadata]!.get(
          StorageKeys.metadataDataSchemaVersion,
        ) !=
        MigrationService.currentDataSchemaVersion) {
      throw const RestoreExecutionException(
        stage: RestoreExecutionStage.verification,
        message: 'Restored schema version is not current.',
      );
    }
    for (final item in photoDigests.entries) {
      final relative = item.key.split('/').skip(1).toList();
      final file = File(p.joinAll([importedPhotos.path, ...relative]));
      if (!await file.exists()) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.verification,
          message: 'Restored photo is missing: ${item.key}',
        );
      }
      final digest = (await sha256.bind(file.openRead()).first).toString();
      if (digest != item.value) {
        throw RestoreExecutionException(
          stage: RestoreExecutionStage.verification,
          message: 'Restored photo checksum mismatch: ${item.key}',
        );
      }
    }
  }

  String _rollbackFileName() {
    final timestamp =
        _clock().toUtc().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
    return 'rollback-$timestamp-${_uuid.v4()}${BackupService.fileExtension}';
  }

  Future<void> _deleteOperationDirectory(Directory directory) async {
    if (!await directory.exists()) return;
    final operationsRoot = ManagedPathSafety.validatedRootPath(
      directory.parent,
      requiredBaseName: operationDirectoryName,
    );
    final operationPath = ManagedPathSafety.validatedRootPath(directory);
    ManagedPathSafety.ensureWithinRoot(operationsRoot, operationPath);
    await directory.delete(recursive: true);
  }

  Future<void> _bestEffortDeleteOperationDirectory(Directory directory) async {
    try {
      await _deleteOperationDirectory(directory);
    } catch (_) {
      // A verified restore or rollback must not be reversed because optional
      // workspace cleanup failed. The directory remains app-scoped for QA.
    }
  }

  static Object? _cloneHiveValue(Object? value) {
    if (value is Uint8List) return Uint8List.fromList(value);
    if (value is List) return value.map(_cloneHiveValue).toList();
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(_cloneHiveValue(key), _cloneHiveValue(item)),
      );
    }
    return value;
  }

  static Map<String, Box<dynamic>> _defaultBoxes() => {
        for (final name in _restoredBoxNames) name: Hive.box<dynamic>(name),
      };

  static Future<MigrationResult> _runDefaultMigration(
    Box<dynamic> metadataBox,
  ) {
    return MigrationService(metadataBox: metadataBox).migrate();
  }

  static const List<String> _restoredBoxNames = [
    StorageKeys.boxTrips,
    StorageKeys.boxFootprints,
    StorageKeys.boxPhotos,
    StorageKeys.boxGuides,
    StorageKeys.boxSettings,
    StorageKeys.boxMetadata,
  ];

  static const Set<String> _portablePathFields = {
    'path',
    'sourcePath',
    'cover',
    'offlinePackPath',
  };
}

class _RestorePayload {
  const _RestorePayload(this.entries);

  final Map<String, List<BackupEntry>> entries;

  List<BackupEntry> operator [](String name) => entries[name]!;

  int get recordCount =>
      entries.values.fold(0, (total, items) => total + items.length);
}

class _LiveHiveSnapshot {
  const _LiveHiveSnapshot(this.entries);

  final Map<String, List<MapEntry<Object?, Object?>>> entries;
}

class _PhotoDirectorySwap {
  _PhotoDirectorySwap({
    required this.liveDirectory,
    required this.stagedDirectory,
    required this.previousDirectory,
    this.duringInstall,
  });

  final Directory liveDirectory;
  final Directory stagedDirectory;
  final Directory previousDirectory;
  final RestoreFaultHook? duringInstall;
  bool _previousMoved = false;
  bool _newInstalled = false;

  Future<void> install() async {
    final liveType = await FileSystemEntity.type(
      liveDirectory.path,
      followLinks: false,
    );
    if (liveType == FileSystemEntityType.directory) {
      await liveDirectory.rename(previousDirectory.path);
      _previousMoved = true;
    } else if (liveType != FileSystemEntityType.notFound) {
      throw const FileSystemException(
        'imported_photos is not a real directory.',
      );
    }

    try {
      await duringInstall?.call();
      await stagedDirectory.rename(liveDirectory.path);
      _newInstalled = true;
    } catch (_) {
      if (_previousMoved && await previousDirectory.exists()) {
        await previousDirectory.rename(liveDirectory.path);
        _previousMoved = false;
      }
      rethrow;
    }
  }

  Future<void> rollback() async {
    if (_newInstalled && await liveDirectory.exists()) {
      await liveDirectory.delete(recursive: true);
      _newInstalled = false;
    }
    if (_previousMoved && await previousDirectory.exists()) {
      await previousDirectory.rename(liveDirectory.path);
      _previousMoved = false;
    }
  }
}
