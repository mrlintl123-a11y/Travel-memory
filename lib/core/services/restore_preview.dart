import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'backup_archive_validator.dart';
import 'backup_reader.dart';
import 'business_write_coordinator.dart';
import 'database_service.dart';
import 'managed_operation_lease_registry.dart';
import 'managed_path_safety.dart';
import 'migration_service.dart';
import 'secure_managed_file.dart';

enum RestoreSelectedBackupFailureKind {
  cancelled,
  invalidSelection,
  sourceRead,
  managedWrite,
  validation,
  cleanup,
}

class RestoreSelectedBackupException implements Exception {
  const RestoreSelectedBackupException(
    this.message, {
    required this.kind,
    this.cause,
  });

  final String message;
  final RestoreSelectedBackupFailureKind kind;
  final Object? cause;

  bool get isCancelled => kind == RestoreSelectedBackupFailureKind.cancelled;

  @override
  String toString() => 'RestoreSelectedBackupException: $message';
}

class RestoreSelectedBackupCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const RestoreSelectedBackupException(
        '已取消安全读取所选备份。',
        kind: RestoreSelectedBackupFailureKind.cancelled,
      );
    }
  }
}

class RestoreSelectedBackupProgress {
  const RestoreSelectedBackupProgress({
    required this.processedBytes,
    required this.totalBytes,
  });

  final int processedBytes;
  final int totalBytes;
}

typedef RestoreSelectedBackupProgressCallback = void Function(
  RestoreSelectedBackupProgress progress,
);

class RestorePreview {
  const RestorePreview({
    required this.backupCreatedAt,
    required this.appVersion,
    required this.dataSchemaVersion,
    required this.tripCount,
    required this.footprintCount,
    required this.photoCount,
    required this.guideCount,
    required this.settingsCount,
    required this.metadataCount,
    required this.privatePhotoCount,
    required this.privatePhotoSizeBytes,
    required this.warnings,
  });

  final DateTime backupCreatedAt;
  final String appVersion;
  final int dataSchemaVersion;
  final int tripCount;
  final int footprintCount;
  final int photoCount;
  final int guideCount;
  final int settingsCount;
  final int metadataCount;
  final int privatePhotoCount;
  final int privatePhotoSizeBytes;
  final List<String> warnings;

  int get userDataCount => tripCount + footprintCount + photoCount + guideCount;

  int get totalDataCount => userDataCount + settingsCount + metadataCount;

  bool get hasWarnings => warnings.isNotEmpty;

  factory RestorePreview.fromBackup(BackupReadResult backup) {
    final warnings = <String>[];
    final data = backup.data;
    final userDataCount = data.trips.length +
        data.footprints.length +
        data.photos.length +
        data.guides.length;
    if (userDataCount == 0) {
      warnings.add('Backup contains no trips, footprints, photos, or guides.');
    }
    if (backup.manifest.dataSchemaVersion <
        MigrationService.currentDataSchemaVersion) {
      warnings.add(
        'Backup uses an older data schema and will require migration before '
        'a future restore.',
      );
    }

    return RestorePreview(
      backupCreatedAt: backup.manifest.createdAt,
      appVersion: backup.manifest.appVersion,
      dataSchemaVersion: backup.manifest.dataSchemaVersion,
      tripCount: data.trips.length,
      footprintCount: data.footprints.length,
      photoCount: data.photos.length,
      guideCount: data.guides.length,
      settingsCount: data.settings.length,
      metadataCount: data.metadata.length,
      privatePhotoCount: backup.privatePhotos.length,
      privatePhotoSizeBytes: backup.privatePhotoSizeBytes,
      warnings: List.unmodifiable(warnings),
    );
  }
}

/// Read-only Phase 1 entry point for a future Settings restore flow.
class RestorePreviewService {
  const RestorePreviewService({
    BackupReader reader = const BackupReader(),
    Future<Directory> Function()? applicationSupportDirectoryResolver,
    BusinessWriteCoordinator? businessWrites,
    ManagedOperationLeaseRegistry? managedOperations,
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
    String Function()? operationIdFactory,
  })  : _reader = reader,
        _applicationSupportDirectoryResolver =
            applicationSupportDirectoryResolver,
        _businessWrites = businessWrites,
        _managedOperations = managedOperations,
        _secureFiles = secureFiles,
        _operationIdFactory = operationIdFactory;

  final BackupReader _reader;
  final Future<Directory> Function()? _applicationSupportDirectoryResolver;
  final BusinessWriteCoordinator? _businessWrites;
  final ManagedOperationLeaseRegistry? _managedOperations;
  final SecureManagedFileAccess _secureFiles;
  final String Function()? _operationIdFactory;

  static const String operationDirectoryName = 'restore_operations';
  static const String managedBackupFileName =
      'selected_backup${BackupReader.fileExtension}';
  static const Uuid _uuid = Uuid();

  Future<RestorePreview> create(File file) async =>
      RestorePreview.fromBackup(await _reader.read(file));

  /// Imports the exact leaf returned by NSOpenPanel while its sandbox
  /// extension is still active. Preview and execution then use only this
  /// immutable app-managed copy.
  Future<RestorePreviewSession> prepareSelectedLeaf(
    File selectedFile, {
    RestoreSelectedBackupCancellationToken? cancellationToken,
    RestoreSelectedBackupProgressCallback? onProgress,
  }) async {
    final cancellation =
        cancellationToken ?? RestoreSelectedBackupCancellationToken();
    cancellation.throwIfCancelled();
    if (!selectedFile.path.endsWith(BackupReader.fileExtension)) {
      throw const RestoreSelectedBackupException(
        '所选文件不是 Travel Mate 备份。',
        kind: RestoreSelectedBackupFailureKind.invalidSelection,
      );
    }

    final operation = await _beginManagedOperation();
    final operationsRoot = operation.operationsRoot;
    final operationId = operation.operationId;
    final operationDirectory = operation.operationDirectory;
    final lease = operation.lease;

    try {
      cancellation.throwIfCancelled();
      final managedBackup = File(
        p.join(operationDirectory.path, managedBackupFileName),
      );
      ManagedPathSafety.ensureWithinRoot(
        operationDirectory.path,
        managedBackup.path,
      );
      var totalBytes = 0;
      final copied = await _secureFiles.copySelectedLeafToManagedFile(
        source: selectedFile,
        destination: managedBackup,
        maximumBytes: BackupArchiveValidator.maxArchiveBytes,
        onStarted: (total) {
          totalBytes = total;
          onProgress?.call(
            RestoreSelectedBackupProgress(
              processedBytes: 0,
              totalBytes: total,
            ),
          );
        },
        onProgress: (processed) {
          onProgress?.call(
            RestoreSelectedBackupProgress(
              processedBytes: processed.clamp(0, totalBytes),
              totalBytes: totalBytes,
            ),
          );
        },
        cancellationCheck: cancellation.throwIfCancelled,
      );
      final managedIdentity = copied.destinationIdentity;
      if (managedIdentity == null ||
          copied.sourceIdentity.sizeBytes != managedIdentity.sizeBytes ||
          copied.sourceIdentity.sha256Value != managedIdentity.sha256Value) {
        throw const RestoreSelectedBackupException(
          '所选备份与 App 受管副本的大小或 SHA-256 不一致。',
          kind: RestoreSelectedBackupFailureKind.managedWrite,
        );
      }
      cancellation.throwIfCancelled();
      final backup = await _reader.read(managedBackup);
      cancellation.throwIfCancelled();
      return RestorePreviewSession._(
        preview: RestorePreview.fromBackup(backup),
        operationId: operationId,
        operationDirectory: operationDirectory,
        managedBackup: managedBackup,
        managedIdentity: managedIdentity,
        manifestChecksum: backup.manifest.checksum,
        selectedFileName: p.basename(selectedFile.path),
        lease: lease,
        cleanup: () => _deleteOperation(
          operationsRoot: operationsRoot,
          operationDirectory: operationDirectory,
        ),
      );
    } catch (error, stackTrace) {
      Object? cleanupError;
      try {
        await _deleteOperation(
          operationsRoot: operationsRoot,
          operationDirectory: operationDirectory,
        );
      } catch (error) {
        cleanupError = error;
      } finally {
        lease.release();
      }
      if (cleanupError != null) {
        Error.throwWithStackTrace(
          RestoreSelectedBackupException(
            '安全读取失败，且 App 受管 Restore 暂存目录未能清理。',
            kind: RestoreSelectedBackupFailureKind.cleanup,
            cause: cleanupError,
          ),
          stackTrace,
        );
      }
      if (error is RestoreSelectedBackupException) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      final kind = error is BackupValidationException
          ? RestoreSelectedBackupFailureKind.validation
          : error is SecureManagedFileException &&
                  error.kind == SecureFileFailureKind.permissionDenied
              ? RestoreSelectedBackupFailureKind.sourceRead
              : RestoreSelectedBackupFailureKind.managedWrite;
      Error.throwWithStackTrace(
        RestoreSelectedBackupException(
          kind == RestoreSelectedBackupFailureKind.validation
              ? '受管备份副本未通过 archive、manifest 或 checksum 校验。'
              : '无法安全读取所选备份或写入 App 受管副本。',
          kind: kind,
          cause: error,
        ),
        stackTrace,
      );
    }
  }

  Future<_RestoreOperationContext> _beginManagedOperation() async {
    final coordinator =
        _businessWrites ?? DatabaseService.instance.businessWrites;
    final suspension = await coordinator.suspend();
    ManagedOperationLease? lease;
    try {
      final support = await ManagedPathSafety.validateRealDirectory(
        await (_applicationSupportDirectoryResolver ??
                getApplicationSupportDirectory)
            .call(),
        createIfMissing: true,
      );
      final operationsRoot =
          await ManagedPathSafety.validateDirectChildDirectory(
        applicationSupport: support,
        child: Directory(p.join(support.path, operationDirectoryName)),
        requiredBaseName: operationDirectoryName,
        createIfMissing: true,
        rejectLinksInTree: true,
      );
      final operationId = ManagedOperationLeaseRegistry.validateOperationId(
        (_operationIdFactory ?? _uuid.v4).call(),
      );
      final operationDirectory = Directory(
        p.join(operationsRoot.path, operationId),
      );
      ManagedPathSafety.ensureWithinRoot(
        operationsRoot.path,
        operationDirectory.path,
      );
      final registry =
          _managedOperations ?? DatabaseService.instance.managedOperations;
      lease = registry.acquire(
        type: ManagedOperationType.restoreOperation,
        operationId: operationId,
        managedRoot: operationsRoot.path,
        managedPath: operationDirectory.path,
      );
      await ManagedPathSafety.validateRealDirectory(
        operationDirectory,
        createIfMissing: true,
        rejectLinksInTree: true,
      );
      return _RestoreOperationContext(
        operationsRoot: operationsRoot,
        operationId: operationId,
        operationDirectory: operationDirectory,
        lease: lease,
      );
    } catch (_) {
      lease?.release();
      rethrow;
    } finally {
      suspension.release();
    }
  }

  Future<void> _deleteOperation({
    required Directory operationsRoot,
    required Directory operationDirectory,
  }) async {
    ManagedPathSafety.ensureWithinRoot(
      operationsRoot.path,
      operationDirectory.path,
    );
    if (p.dirname(operationDirectory.path) != operationsRoot.path) {
      throw FileSystemException(
        'Restore operation is not directly below its managed root.',
        operationDirectory.path,
      );
    }
    if (await operationDirectory.exists()) {
      await operationDirectory.delete(recursive: true);
    }
  }
}

class _RestoreOperationContext {
  const _RestoreOperationContext({
    required this.operationsRoot,
    required this.operationId,
    required this.operationDirectory,
    required this.lease,
  });

  final Directory operationsRoot;
  final String operationId;
  final Directory operationDirectory;
  final ManagedOperationLease lease;
}

enum _RestorePreviewSessionState { active, executing, finished }

class RestorePreviewSession {
  RestorePreviewSession._({
    required this.preview,
    required this.operationId,
    required this.operationDirectory,
    required this.managedBackup,
    required this.managedIdentity,
    required this.manifestChecksum,
    required this.selectedFileName,
    required ManagedOperationLease lease,
    required Future<void> Function() cleanup,
  })  : _lease = lease,
        _cleanup = cleanup;

  final RestorePreview preview;
  final String operationId;
  final Directory operationDirectory;
  final File managedBackup;
  final ManagedFileIdentity managedIdentity;
  final String manifestChecksum;
  final String selectedFileName;
  final ManagedOperationLease _lease;
  final Future<void> Function() _cleanup;
  _RestorePreviewSessionState _state = _RestorePreviewSessionState.active;

  bool get isActive =>
      _state != _RestorePreviewSessionState.finished && _lease.isActive;

  bool claimForExecution() {
    if (_state != _RestorePreviewSessionState.active || !_lease.isActive) {
      return false;
    }
    _state = _RestorePreviewSessionState.executing;
    return true;
  }

  void finishExecution() {
    if (_state == _RestorePreviewSessionState.finished) return;
    _state = _RestorePreviewSessionState.finished;
    _lease.release();
  }

  Future<void> cancel() async {
    if (_state == _RestorePreviewSessionState.finished) return;
    if (_state == _RestorePreviewSessionState.executing) {
      throw StateError('Cannot cancel a Restore session during execution.');
    }
    _state = _RestorePreviewSessionState.finished;
    try {
      await _cleanup();
    } finally {
      _lease.release();
    }
  }
}
