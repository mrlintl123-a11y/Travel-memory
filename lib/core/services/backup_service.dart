import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/storage_keys.dart';
import 'backup_archive_validator.dart';
import 'backup_manifest.dart';
import 'backup_preview.dart';
import 'backup_reader.dart';
import 'business_write_coordinator.dart';
import 'database_service.dart';
import 'managed_path_safety.dart';
import 'managed_operation_lease_registry.dart';
import 'migration_service.dart';
import 'restore_integrity_checker.dart';
import 'secure_managed_file.dart';

enum BackupFailureKind {
  concurrentOperation,
  permissionDenied,
  diskFull,
  privatePhotoMissing,
  privatePhotoRead,
  integrity,
  serialization,
  archiveFinalize,
  checksumValidation,
  destinationExists,
  destinationWrite,
  temporaryCleanup,
  cancelled,
  unsupported,
  unknown,
}

class BackupException implements Exception {
  const BackupException(
    this.message, {
    this.kind = BackupFailureKind.unknown,
    this.cause,
    this.partialPath,
  });

  final String message;
  final BackupFailureKind kind;
  final Object? cause;
  final String? partialPath;

  @override
  String toString() => 'BackupException: $message';
}

enum BackupServiceStage {
  preview,
  privatePhotoRead,
  integrity,
  serialization,
  archiveFinalize,
  temporaryWrite,
  checksumValidation,
  destinationCommit,
  temporaryCleanup,
}

enum BackupProgressStage {
  preparingSnapshot,
  copyingPrivatePhotos,
  generatingArchive,
  validatingArchive,
  savingToSelectedLocation,
  completing,
}

class BackupProgress {
  const BackupProgress({
    required this.stage,
    required this.processedFiles,
    required this.totalFiles,
    required this.processedBytes,
    required this.totalBytes,
  });

  final BackupProgressStage stage;
  final int processedFiles;
  final int totalFiles;
  final int processedBytes;
  final int totalBytes;
}

typedef BackupProgressCallback = void Function(BackupProgress progress);

class BackupCancellationToken implements BackupValidationCancellationToken {
  bool _cancelled = false;
  bool _commitStarted = false;

  @override
  bool get isCancelled => _cancelled;
  bool get commitStarted => _commitStarted;
  bool get canCancel => !_commitStarted;

  void cancel() {
    if (_commitStarted) return;
    _cancelled = true;
  }

  void markCommitStarted() => _commitStarted = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const BackupException(
        'Backup creation was cancelled.',
        kind: BackupFailureKind.cancelled,
      );
    }
  }
}

typedef BackupServiceStageHook = Future<void> Function(
  BackupServiceStage stage,
);

class BackupCreationResult {
  const BackupCreationResult({
    required this.file,
    required this.manifest,
    required this.privatePhotoCount,
    required this.sizeBytes,
  });

  final File file;
  final BackupManifest manifest;
  final int privatePhotoCount;
  final int sizeBytes;
}

/// Creates a validated `.travelmate-backup` ZIP without touching live data.
class BackupService {
  BackupService({
    Box<dynamic>? tripsBox,
    Box<dynamic>? footprintsBox,
    Box<dynamic>? photosBox,
    Box<dynamic>? guidesBox,
    Box<dynamic>? settingsBox,
    Box<dynamic>? metadataBox,
    Future<Directory> Function()? applicationSupportDirectoryResolver,
    Future<Directory> Function()? importedPhotosDirectoryResolver,
    BusinessWriteCoordinator? businessWrites,
    bool coordinateBusinessWrites = true,
    DateTime Function()? clock,
    BackupArchiveValidator validator = const BackupArchiveValidator(),
    RestoreIntegrityChecker integrityChecker = const RestoreIntegrityChecker(),
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
    ManagedOperationLeaseRegistry? managedOperations,
    bool allowMissingPrivatePhotoContentHashForRollback = false,
    BackupServiceStageHook? onStage,
  })  : _tripsBox = tripsBox,
        _footprintsBox = footprintsBox,
        _photosBox = photosBox,
        _guidesBox = guidesBox,
        _settingsBox = settingsBox,
        _metadataBox = metadataBox,
        _applicationSupportDirectoryResolver =
            applicationSupportDirectoryResolver ??
                (importedPhotosDirectoryResolver == null
                    ? getApplicationSupportDirectory
                    : () async =>
                        (await importedPhotosDirectoryResolver()).parent),
        _importedPhotosDirectoryResolver =
            importedPhotosDirectoryResolver ?? _defaultPhotoDirectory,
        _businessWrites =
            businessWrites ?? DatabaseService.instance.businessWrites,
        _coordinateBusinessWrites = coordinateBusinessWrites,
        _clock = clock ?? DateTime.now,
        _validator = validator,
        _integrityChecker = integrityChecker,
        _secureFiles = secureFiles,
        _managedOperations =
            managedOperations ?? DatabaseService.instance.managedOperations,
        _allowMissingPrivatePhotoContentHashForRollback =
            allowMissingPrivatePhotoContentHashForRollback,
        _onStage = onStage;

  static const String fileExtension = '.travelmate-backup';

  final Box<dynamic>? _tripsBox;
  final Box<dynamic>? _footprintsBox;
  final Box<dynamic>? _photosBox;
  final Box<dynamic>? _guidesBox;
  final Box<dynamic>? _settingsBox;
  final Box<dynamic>? _metadataBox;
  final Future<Directory> Function() _applicationSupportDirectoryResolver;
  final Future<Directory> Function() _importedPhotosDirectoryResolver;
  final BusinessWriteCoordinator _businessWrites;
  final bool _coordinateBusinessWrites;
  final DateTime Function() _clock;
  final BackupArchiveValidator _validator;
  final RestoreIntegrityChecker _integrityChecker;
  final SecureManagedFileAccess _secureFiles;
  final ManagedOperationLeaseRegistry _managedOperations;
  final bool _allowMissingPrivatePhotoContentHashForRollback;
  final BackupServiceStageHook? _onStage;

  bool _operationInProgress = false;

  Future<BackupPreview> preview() {
    return _runExclusiveOperation(() async {
      final suspension = await _acquireSuspension();
      try {
        await _enterStage(BackupServiceStage.preview);
        final boxes = _openBoxes();
        final versions = _validatedVersions(boxes.metadata);
        final snapshot = await _buildSnapshot(boxes);
        return BackupPreview(
          tripCount: snapshot.countFor(StorageKeys.boxTrips),
          footprintCount: snapshot.countFor(StorageKeys.boxFootprints),
          photoCount: snapshot.countFor(StorageKeys.boxPhotos),
          guideCount: snapshot.countFor(StorageKeys.boxGuides),
          privatePhotoCount: snapshot.photos.fileCount,
          privatePhotoSizeBytes: snapshot.photos.totalSizeBytes,
          dataSchemaVersion: versions.dataSchemaVersion,
          externalPhotoCount: snapshot.photos.externalPhotoCount,
        );
      } finally {
        suspension?.release();
      }
    });
  }

  Future<BackupCreationResult> createBackup({
    required File destination,
    required String appVersion,
    bool overwriteExisting = false,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) {
    return _runExclusiveOperation(
      () => _createBackup(
        destination: destination,
        appVersion: appVersion,
        overwriteExisting: overwriteExisting,
        onProgress: onProgress,
        cancellationToken: cancellationToken ?? BackupCancellationToken(),
      ),
    );
  }

  Future<BackupCreationResult> _createBackup({
    required File destination,
    required String appVersion,
    required bool overwriteExisting,
    required BackupProgressCallback? onProgress,
    required BackupCancellationToken cancellationToken,
  }) async {
    if (!destination.path.endsWith(fileExtension)) {
      throw const BackupException(
        'Backup destination must end with .travelmate-backup.',
        kind: BackupFailureKind.unsupported,
      );
    }
    if (appVersion.trim().isEmpty) {
      throw const BackupException('appVersion cannot be empty.');
    }
    if (await destination.exists()) {
      throw BackupException(
        overwriteExisting
            ? 'The confirmed destination already exists or changed; select '
                'the save location again: ${destination.path}'
            : 'Refusing to overwrite existing backup: ${destination.path}',
        kind: BackupFailureKind.destinationExists,
      );
    }

    _BackupStaging? staging;
    ManagedOperationLease? operationLease;
    File? temporary;
    BackupValidationResult? validation;
    SecureDestinationExportResult? exportedDestination;
    Object? primaryError;
    StackTrace? primaryStackTrace;
    var currentStage = BackupServiceStage.privatePhotoRead;
    try {
      cancellationToken.throwIfCancelled();
      _reportProgress(
        onProgress,
        BackupProgressStage.preparingSnapshot,
      );
      final suspension = await _acquireSuspension();
      try {
        final boxes = _openBoxes();
        final versions = _validatedVersions(boxes.metadata);
        final snapshot = await _buildSnapshot(boxes);
        staging = await _stageImmutableSnapshot(
          snapshot: snapshot,
          versions: versions,
          appVersion: appVersion.trim(),
          onProgress: onProgress,
          cancellationToken: cancellationToken,
        );
        operationLease = staging.lease;
      } finally {
        suspension?.release();
      }

      cancellationToken.throwIfCancelled();
      // The complete archive is generated inside the leased App-managed
      // operation. The NSSavePanel-selected parent is never used for a
      // sibling partial or directory-writability probe.
      temporary = File(p.join(staging.directory.path, 'archive.partial'));
      await temporary.create(exclusive: true);
      currentStage = BackupServiceStage.archiveFinalize;
      await _enterStage(BackupServiceStage.archiveFinalize);
      _reportProgress(
        onProgress,
        BackupProgressStage.generatingArchive,
        totalFiles: staging.photoCount,
        totalBytes: staging.privatePhotoBytes,
      );
      currentStage = BackupServiceStage.temporaryWrite;
      await _enterStage(BackupServiceStage.temporaryWrite);
      await _writeStreamingArchive(
        staging: staging,
        destination: temporary,
        onProgress: onProgress,
        cancellationToken: cancellationToken,
      );
      currentStage = BackupServiceStage.checksumValidation;
      await _enterStage(BackupServiceStage.checksumValidation);
      _reportProgress(
        onProgress,
        BackupProgressStage.validatingArchive,
        totalFiles: staging.photoCount,
        totalBytes: staging.privatePhotoBytes,
      );
      validation = await _validator.validate(
        temporary,
        cancellationToken: cancellationToken,
        onProgress: (progress) => _reportProgress(
          onProgress,
          BackupProgressStage.validatingArchive,
          processedFiles: progress.processedEntries,
          totalFiles: progress.totalEntries,
          processedBytes: progress.processedBytes,
          totalBytes: progress.totalBytes,
        ),
      );
      final validatedSourceIdentity = validation.validatedSourceIdentity;
      if (validatedSourceIdentity == null) {
        throw const BackupException(
          'Descriptor-safe backup export is unsupported on this platform.',
          kind: BackupFailureKind.unsupported,
        );
      }
      cancellationToken.throwIfCancelled();

      currentStage = BackupServiceStage.destinationCommit;
      await _enterStage(BackupServiceStage.destinationCommit);
      cancellationToken.throwIfCancelled();
      _reportProgress(
        onProgress,
        BackupProgressStage.savingToSelectedLocation,
        totalFiles: 1,
        totalBytes: validatedSourceIdentity.file.sizeBytes,
      );
      exportedDestination = await _secureFiles.exportValidatedFileExclusive(
        source: temporary,
        destination: destination,
        validatedSource: validatedSourceIdentity,
        onProgress: (writtenBytes) => _reportProgress(
          onProgress,
          BackupProgressStage.savingToSelectedLocation,
          processedFiles:
              writtenBytes == validatedSourceIdentity.file.sizeBytes ? 1 : 0,
          totalFiles: 1,
          processedBytes: writtenBytes,
          totalBytes: validatedSourceIdentity.file.sizeBytes,
        ),
        cancellationCheck: cancellationToken.throwIfCancelled,
      );
      // Destination content and identity are now fully verified. A late
      // cancellation can no longer turn a committed file into a cancelled UI
      // result.
      cancellationToken.markCommitStarted();
      _reportProgress(
        onProgress,
        BackupProgressStage.completing,
        processedFiles: 1,
        totalFiles: 1,
        processedBytes: exportedDestination.writtenBytes,
        totalBytes: exportedDestination.writtenBytes,
      );

      currentStage = BackupServiceStage.temporaryCleanup;
      await _enterStage(BackupServiceStage.temporaryCleanup);
      await _deleteLeasedOperationDirectory(
        staging.lease,
        staging.directory,
      );
      staging = null;
      temporary = null;
    } catch (error, stackTrace) {
      primaryError = error;
      primaryStackTrace = stackTrace;
    }

    Object? cleanupError;
    String? cleanupPath;
    try {
      if (primaryError != null && exportedDestination != null) {
        try {
          await _secureFiles.deleteExportedFileIfIdentityMatches(
            destination: destination,
            expectedIdentity: exportedDestination.identity,
          );
          exportedDestination = null;
        } catch (error) {
          cleanupError = error;
          cleanupPath = destination.path;
        }
      }
      if (temporary != null && await temporary.exists()) {
        try {
          await _enterStage(BackupServiceStage.temporaryCleanup);
          await temporary.delete();
        } catch (error) {
          cleanupError = error;
          cleanupPath = temporary.path;
        }
      }
      if (staging != null && await staging.directory.exists()) {
        try {
          await _enterStage(BackupServiceStage.temporaryCleanup);
          await _deleteLeasedOperationDirectory(
            staging.lease,
            staging.directory,
          );
        } catch (error) {
          cleanupError ??= error;
          cleanupPath ??= staging.directory.path;
        }
      }
    } finally {
      operationLease?.release();
    }

    if (cleanupError != null) {
      throw BackupException(
        'Backup failed and managed temporary data could not be removed: '
        '$cleanupPath. Cause: $cleanupError. Original: $primaryError',
        kind: BackupFailureKind.temporaryCleanup,
        cause: cleanupError,
        partialPath: cleanupPath,
      );
    }

    if (primaryError != null) {
      final exception = _classifiedCreationError(primaryError, currentStage);
      Error.throwWithStackTrace(exception, primaryStackTrace!);
    }

    return BackupCreationResult(
      file: destination,
      manifest: validation!.manifest,
      privatePhotoCount: validation.privatePhotoCount,
      sizeBytes: exportedDestination!.writtenBytes,
    );
  }

  Future<T> _runExclusiveOperation<T>(Future<T> Function() operation) async {
    if (_operationInProgress) {
      throw const BackupException(
        'A backup operation is already running.',
        kind: BackupFailureKind.concurrentOperation,
      );
    }
    _operationInProgress = true;
    try {
      return await operation();
    } finally {
      _operationInProgress = false;
    }
  }

  Future<BusinessWriteSuspension?> _acquireSuspension() async {
    if (!_coordinateBusinessWrites) return null;
    try {
      return await _businessWrites.suspend();
    } catch (error) {
      throw BackupException(
        'Backup cannot start while Restore, Reset, or another protected '
        'operation is running.',
        kind: BackupFailureKind.concurrentOperation,
        cause: error,
      );
    }
  }

  Future<void> _enterStage(BackupServiceStage stage) async {
    await _onStage?.call(stage);
  }

  BackupException _classifiedCreationError(
    Object error,
    BackupServiceStage stage,
  ) {
    if (error is BackupException) return error;
    if (error is SecureManagedFileException &&
        error.kind == SecureFileFailureKind.destinationExists) {
      return BackupException(
        'The selected destination appeared or changed before the exclusive '
        'commit. Select it again.',
        kind: BackupFailureKind.destinationExists,
        cause: error,
      );
    }
    if (error is SecureManagedFileException &&
        error.kind == SecureFileFailureKind.destinationCleanup) {
      return BackupException(
        error.message,
        kind: BackupFailureKind.temporaryCleanup,
        cause: error,
        partialPath: error.path,
      );
    }
    if (error is BackupValidationException) {
      if (error.kind == BackupValidationFailureKind.cancelled) {
        return BackupException(
          error.message,
          kind: BackupFailureKind.cancelled,
          cause: error,
        );
      }
      return BackupException(
        'Backup ZIP/checksum validation failed: ${error.message}',
        kind: BackupFailureKind.checksumValidation,
        cause: error,
      );
    }
    return _classifiedException(
      error,
      fallbackKind: switch (stage) {
        BackupServiceStage.archiveFinalize => BackupFailureKind.archiveFinalize,
        BackupServiceStage.checksumValidation =>
          BackupFailureKind.checksumValidation,
        BackupServiceStage.temporaryCleanup =>
          BackupFailureKind.temporaryCleanup,
        _ => BackupFailureKind.destinationWrite,
      },
      message: switch (stage) {
        BackupServiceStage.archiveFinalize =>
          'Unable to finalize the ZIP archive.',
        BackupServiceStage.checksumValidation =>
          'Backup ZIP/checksum validation failed.',
        BackupServiceStage.temporaryCleanup => 'Backup staging cleanup failed.',
        _ => 'Unable to write the selected backup destination.',
      },
    );
  }

  BackupException _classifiedException(
    Object error, {
    required BackupFailureKind fallbackKind,
    required String message,
  }) {
    if (error is BackupException) return error;
    final kind = _fileSystemFailureKind(error) ?? fallbackKind;
    return BackupException('$message $error', kind: kind, cause: error);
  }

  BackupFailureKind? _fileSystemFailureKind(Object error) {
    if (error is SecureManagedFileException && error.cause != null) {
      return _fileSystemFailureKind(error.cause!);
    }
    if (error is OSError) {
      if (error.errorCode == 13 ||
          error.message.toLowerCase().contains('permission')) {
        return BackupFailureKind.permissionDenied;
      }
      if (error.errorCode == 28) return BackupFailureKind.diskFull;
      return null;
    }
    if (error is! FileSystemException) return null;
    final code = error.osError?.errorCode;
    final normalized =
        '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
    if (code == 13 ||
        normalized.contains('permission denied') ||
        normalized.contains('operation not permitted')) {
      return BackupFailureKind.permissionDenied;
    }
    if (code == 28 || normalized.contains('no space left')) {
      return BackupFailureKind.diskFull;
    }
    return null;
  }

  Future<_BackupSnapshot> _buildSnapshot(_BackupBoxes boxes) async {
    final rawEntries = _captureBoxEntries(boxes);
    late Directory privatePhotoDirectory;
    late _PrivatePhotoInventory photos;
    try {
      await _enterStage(BackupServiceStage.privatePhotoRead);
      privatePhotoDirectory = await _validatedPrivatePhotoDirectory();
      photos = await _buildPrivatePhotoInventory(
        rawEntries[StorageKeys.boxPhotos]!,
        privatePhotoDirectory: privatePhotoDirectory,
      );
    } catch (error) {
      throw _classifiedException(
        error,
        fallbackKind: BackupFailureKind.privatePhotoRead,
        message: 'Unable to read referenced App private photos.',
      );
    }

    late Map<String, List<BackupEntry>> portableEntries;
    late Map<String, Uint8List> payload;
    try {
      await _enterStage(BackupServiceStage.serialization);
      portableEntries = _portableEntries(
        rawEntries,
        privatePhotoDirectory: privatePhotoDirectory,
        privatePhotoPaths: photos.recordArchivePaths,
        privatePhotoHashes: photos.hashByArchivePath,
      );
      payload = {
        for (final entry in _dataFilesByBox.entries)
          entry.value: _encodeEntries(
            portableEntries[entry.key]!,
            boxName: entry.key,
          ),
      };
    } catch (error) {
      throw _classifiedException(
        error,
        fallbackKind: BackupFailureKind.serialization,
        message: 'Unable to serialize local data as backup JSON.',
      );
    }

    try {
      await _enterStage(BackupServiceStage.integrity);
      _integrityChecker.validatePayload(portableEntries);
    } catch (error) {
      throw BackupException(
        'Current portable data relationships are incomplete: $error',
        kind: BackupFailureKind.integrity,
        cause: error,
      );
    }

    return _BackupSnapshot(
      entries: portableEntries,
      photos: photos,
      payload: payload,
    );
  }

  Future<Directory> _validatedPrivatePhotoDirectory() async {
    final support = await _applicationSupportDirectoryResolver();
    final importedPhotos = await _importedPhotosDirectoryResolver();
    return ManagedPathSafety.validateDirectChildDirectory(
      applicationSupport: support,
      child: importedPhotos,
      requiredBaseName: 'imported_photos',
      // Referenced children are checked descriptor-by-descriptor below. Do
      // not enumerate orphan files merely to validate the inventory root.
      rejectLinksInTree: false,
    );
  }

  Future<_PrivatePhotoInventory> _buildPrivatePhotoInventory(
    List<BackupEntry> photoEntries, {
    required Directory privatePhotoDirectory,
  }) async {
    final lexicalRootPath = p.normalize(privatePhotoDirectory.absolute.path);
    final rootPath = await privatePhotoDirectory.exists()
        ? p.normalize(await privatePhotoDirectory.resolveSymbolicLinks())
        : lexicalRootPath;
    final files = <String, _PrivatePhotoFile>{};
    final recordArchivePaths = <String, String>{};
    final collisionOwners = <String, _PrivatePhotoFile>{};
    var externalPhotoCount = 0;

    for (final entry in photoEntries) {
      if (entry.value is! Map) continue;
      final record = Map<Object?, Object?>.from(entry.value! as Map);
      final pathValue = record['path'];
      if (record['storageState'] == 'externalUnavailable' ||
          pathValue == null ||
          pathValue is String && pathValue.trim().isEmpty) {
        externalPhotoCount++;
        continue;
      }
      if (pathValue is! String) {
        throw BackupException(
          'Photo(${entry.key}).path is not a string.',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }
      final uri = Uri.tryParse(pathValue);
      if (uri?.scheme == 'file') {
        externalPhotoCount++;
        continue;
      }
      if (uri?.hasScheme == true) continue;
      if (p.split(pathValue).any(
            (segment) => segment == '.' || segment == '..',
          )) {
        throw BackupException(
          'Photo(${entry.key}).path contains traversal segments.',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }
      if (!_isAbsoluteFilePath(pathValue)) {
        throw BackupException(
          'Photo(${entry.key}).path must be an absolute managed path or URL.',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }

      final candidatePath = p.normalize(File(pathValue).absolute.path);
      if (!p.isWithin(lexicalRootPath, candidatePath) &&
          !p.isWithin(rootPath, candidatePath)) {
        externalPhotoCount++;
        continue;
      }

      final entityType = await FileSystemEntity.type(
        candidatePath,
        followLinks: false,
      );
      if (entityType == FileSystemEntityType.notFound) {
        throw BackupException(
          'Referenced private photo is missing: $candidatePath',
          kind: BackupFailureKind.privatePhotoMissing,
        );
      }
      final identity = await _secureFiles.inspectManaged(
        root: privatePhotoDirectory,
        file: File(candidatePath),
      );
      final contentHash = record['contentHash'];
      final hasValidContentHash = contentHash is String &&
          RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(contentHash.trim());
      if (!hasValidContentHash &&
          !_allowMissingPrivatePhotoContentHashForRollback) {
        throw BackupException(
          'Photo(${entry.key}) has no valid SHA-256 contentHash for its '
          'private file.',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }
      if (hasValidContentHash &&
          contentHash.toLowerCase() != identity.sha256Value.toLowerCase()) {
        throw BackupException(
          'Photo(${entry.key}) contentHash does not match its private file: '
          '$candidatePath',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }
      final relative = p.relative(identity.canonicalPath, from: rootPath);
      final archivePath = p.posix.joinAll(['photos', ...p.split(relative)]);
      _ensureSafeRelativePath(archivePath);
      final candidate = _PrivatePhotoFile(
        archivePath: archivePath,
        source: File(identity.canonicalPath),
        identity: identity,
      );
      final existing = files[identity.stableKey];
      if (existing != null) {
        if (existing.identity.sha256Value != identity.sha256Value ||
            existing.identity.sizeBytes != identity.sizeBytes) {
          throw const BackupException(
            'Photo records sharing one private file have incompatible '
            'hashes or sizes.',
            kind: BackupFailureKind.privatePhotoRead,
          );
        }
        recordArchivePaths[candidatePath] = existing.archivePath;
        recordArchivePaths[identity.canonicalPath] = existing.archivePath;
        continue;
      }
      final collisionKey = ManagedFileIdentity.archiveCollisionKey(archivePath);
      final collision = collisionOwners[collisionKey];
      if (collision != null) {
        throw BackupException(
          'Private photo archive paths collide after case-folding or Unicode '
          'normalization: ${collision.archivePath} and $archivePath.',
          kind: BackupFailureKind.privatePhotoRead,
        );
      }
      collisionOwners[collisionKey] = candidate;
      files[identity.stableKey] = candidate;
      recordArchivePaths[candidatePath] = archivePath;
      recordArchivePaths[identity.canonicalPath] = archivePath;
    }

    return _PrivatePhotoInventory(
      files: files,
      recordArchivePaths: recordArchivePaths,
      externalPhotoCount: externalPhotoCount,
      root: privatePhotoDirectory,
    );
  }

  Future<_BackupStaging> _stageImmutableSnapshot({
    required _BackupSnapshot snapshot,
    required _BackupVersions versions,
    required String appVersion,
    required BackupProgressCallback? onProgress,
    required BackupCancellationToken cancellationToken,
  }) async {
    cancellationToken.throwIfCancelled();
    final operationId = ManagedOperationLeaseRegistry.validateOperationId(
      '${_clock().microsecondsSinceEpoch.toRadixString(16)}-'
      '${Random.secure().nextInt(0x7fffffff).toRadixString(16)}',
    );
    final support = await ManagedPathSafety.validateRealDirectory(
      await _applicationSupportDirectoryResolver(),
    );
    final operationsRoot = await ManagedPathSafety.validateDirectChildDirectory(
      applicationSupport: support,
      child: Directory(p.join(support.path, 'backup_operations')),
      requiredBaseName: 'backup_operations',
      createIfMissing: true,
      rejectLinksInTree: true,
    );
    final operation = Directory(p.join(operationsRoot.path, operationId));
    final lease = _managedOperations.acquire(
      type: ManagedOperationType.backupOperation,
      operationId: operationId,
      managedRoot: operationsRoot.path,
      managedPath: operation.path,
    );
    final stagedFiles = <String, File>{};
    final digests = <String, BackupEntryDigest>{};
    try {
      if (await operation.exists()) {
        throw FileSystemException(
          'Backup operation directory already exists',
          operation.path,
        );
      }
      await operation.create();
      await _enterStage(BackupServiceStage.serialization);
      for (final entry in snapshot.payload.entries) {
        cancellationToken.throwIfCancelled();
        final file = File(
          p.joinAll([operation.path, ...p.posix.split(entry.key)]),
        );
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value, flush: true);
        stagedFiles[entry.key] = file;
        digests[entry.key] = BackupEntryDigest(
          sizeBytes: entry.value.length,
          sha256Value: sha256.convert(entry.value).toString(),
        );
      }

      var copiedFiles = 0;
      var copiedBytes = 0;
      _reportProgress(
        onProgress,
        BackupProgressStage.copyingPrivatePhotos,
        totalFiles: snapshot.photos.fileCount,
        totalBytes: snapshot.photos.totalSizeBytes,
      );
      final photoFiles = snapshot.photos.files.values.toList()
        ..sort((a, b) => a.archivePath.compareTo(b.archivePath));
      for (final photo in photoFiles) {
        cancellationToken.throwIfCancelled();
        final destination = File(
          p.joinAll([operation.path, ...p.posix.split(photo.archivePath)]),
        );
        await _secureFiles.copyManagedToImmutableSnapshot(
          root: snapshot.photos.root,
          source: photo.source,
          expectedIdentity: photo.identity,
          destination: destination,
          onProgress: (fileBytes) {
            _reportProgress(
              onProgress,
              BackupProgressStage.copyingPrivatePhotos,
              processedFiles: copiedFiles,
              totalFiles: snapshot.photos.fileCount,
              processedBytes: copiedBytes + fileBytes,
              totalBytes: snapshot.photos.totalSizeBytes,
            );
          },
          cancellationCheck: cancellationToken.throwIfCancelled,
        );
        stagedFiles[photo.archivePath] = destination;
        digests[photo.archivePath] = BackupEntryDigest(
          sizeBytes: photo.identity.sizeBytes,
          sha256Value: photo.identity.sha256Value,
        );
        copiedFiles++;
        copiedBytes += photo.identity.sizeBytes;
        _reportProgress(
          onProgress,
          BackupProgressStage.copyingPrivatePhotos,
          processedFiles: copiedFiles,
          totalFiles: snapshot.photos.fileCount,
          processedBytes: copiedBytes,
          totalBytes: snapshot.photos.totalSizeBytes,
        );
      }

      final createdAt = _clock().toUtc();
      var manifest = BackupManifest(
        backupFormatVersion: versions.backupFormatVersion,
        dataSchemaVersion: versions.dataSchemaVersion,
        appVersion: appVersion,
        createdAt: createdAt,
        tripCount: snapshot.countFor(StorageKeys.boxTrips),
        footprintCount: snapshot.countFor(StorageKeys.boxFootprints),
        photoCount: snapshot.countFor(StorageKeys.boxPhotos),
        checksum: 'pending',
      );
      manifest = manifest.copyWithChecksum(
        BackupChecksum.computeFromDigests(
          manifest: manifest,
          payloadEntries: digests,
        ),
      );
      final manifestFile = File(
        p.join(operation.path, BackupManifest.fileName),
      );
      await manifestFile.writeAsBytes(
        _prettyJsonBytes(manifest.toJson()),
        flush: true,
      );
      stagedFiles[BackupManifest.fileName] = manifestFile;
      return _BackupStaging(
        directory: operation,
        manifest: manifest,
        files: Map.unmodifiable(stagedFiles),
        createdAt: createdAt,
        photoCount: snapshot.photos.fileCount,
        privatePhotoBytes: snapshot.photos.totalSizeBytes,
        lease: lease,
      );
    } catch (_) {
      try {
        if (await operation.exists()) {
          await _deleteLeasedOperationDirectory(lease, operation);
        }
      } finally {
        lease.release();
      }
      rethrow;
    }
  }

  Future<void> _deleteLeasedOperationDirectory(
    ManagedOperationLease lease,
    Directory directory,
  ) async {
    final normalized = p.normalize(directory.absolute.path);
    if (!lease.isActive ||
        lease.type != ManagedOperationType.backupOperation ||
        lease.managedRoot != p.dirname(normalized) ||
        lease.managedPath != normalized ||
        lease.operationId != p.basename(normalized)) {
      throw BackupException(
        'Refusing to clean an operation directory outside its active lease: '
        '$normalized',
        kind: BackupFailureKind.temporaryCleanup,
      );
    }
    await directory.delete(recursive: true);
  }

  Future<void> _writeStreamingArchive({
    required _BackupStaging staging,
    required File destination,
    required BackupProgressCallback? onProgress,
    required BackupCancellationToken cancellationToken,
  }) async {
    final writer = _StreamingZipWriter(
      destination,
      modified: staging.createdAt,
    );
    await writer.open();
    try {
      await writer.addDirectory('data/');
      await writer.addDirectory('photos/');
      final paths = staging.files.keys.toList()..sort();
      var processedFiles = 0;
      var processedBytes = 0;
      for (final path in paths) {
        cancellationToken.throwIfCancelled();
        final isPhoto = path.startsWith('photos/');
        await writer.addFile(
          path,
          staging.files[path]!,
          cancellationToken: cancellationToken,
          onBytes: isPhoto
              ? (bytes) {
                  processedBytes += bytes;
                  _reportProgress(
                    onProgress,
                    BackupProgressStage.generatingArchive,
                    processedFiles: processedFiles,
                    totalFiles: staging.photoCount,
                    processedBytes: processedBytes,
                    totalBytes: staging.privatePhotoBytes,
                  );
                }
              : null,
        );
        if (isPhoto) {
          processedFiles++;
          _reportProgress(
            onProgress,
            BackupProgressStage.generatingArchive,
            processedFiles: processedFiles,
            totalFiles: staging.photoCount,
            processedBytes: processedBytes,
            totalBytes: staging.privatePhotoBytes,
          );
        }
      }
      await writer.finish();
    } finally {
      await writer.close();
    }
  }

  void _reportProgress(
    BackupProgressCallback? callback,
    BackupProgressStage stage, {
    int processedFiles = 0,
    int totalFiles = 0,
    int processedBytes = 0,
    int totalBytes = 0,
  }) {
    callback?.call(
      BackupProgress(
        stage: stage,
        processedFiles: processedFiles,
        totalFiles: totalFiles,
        processedBytes: processedBytes,
        totalBytes: totalBytes,
      ),
    );
  }

  _BackupBoxes _openBoxes() => _BackupBoxes(
        trips: _tripsBox ?? Hive.box<dynamic>(StorageKeys.boxTrips),
        footprints:
            _footprintsBox ?? Hive.box<dynamic>(StorageKeys.boxFootprints),
        photos: _photosBox ?? Hive.box<dynamic>(StorageKeys.boxPhotos),
        guides: _guidesBox ?? Hive.box<dynamic>(StorageKeys.boxGuides),
        settings: _settingsBox ?? Hive.box<dynamic>(StorageKeys.boxSettings),
        metadata: _metadataBox ?? Hive.box<dynamic>(StorageKeys.boxMetadata),
      );

  _BackupVersions _validatedVersions(Box<dynamic> metadata) {
    final dataSchemaVersion = metadata.get(
      StorageKeys.metadataDataSchemaVersion,
    );
    final backupFormatVersion = metadata.get(
      StorageKeys.metadataBackupFormatVersion,
    );
    final migrationStatus = metadata.get(StorageKeys.metadataMigrationStatus);
    if (dataSchemaVersion != MigrationService.currentDataSchemaVersion ||
        backupFormatVersion != MigrationService.currentBackupFormatVersion ||
        migrationStatus != MigrationStatus.completed.storedValue) {
      throw const BackupException(
        'Backup requires a completed MigrationService schema state.',
      );
    }
    return _BackupVersions(
      dataSchemaVersion: dataSchemaVersion as int,
      backupFormatVersion: backupFormatVersion as int,
    );
  }

  Map<String, List<BackupEntry>> _captureBoxEntries(_BackupBoxes boxes) {
    return {
      StorageKeys.boxTrips: _captureEntries(boxes.trips),
      StorageKeys.boxFootprints: _captureEntries(boxes.footprints),
      StorageKeys.boxPhotos: _captureEntries(boxes.photos),
      StorageKeys.boxGuides: _captureEntries(boxes.guides),
      StorageKeys.boxSettings: _captureEntries(boxes.settings),
      StorageKeys.boxMetadata: _captureEntries(boxes.metadata),
    };
  }

  List<BackupEntry> _captureEntries(Box<dynamic> box) {
    return [
      for (final key in box.keys)
        BackupEntry(
          key: _cloneHiveValue(key),
          value: _cloneHiveValue(box.get(key)),
        ),
    ];
  }

  Map<String, List<BackupEntry>> _portableEntries(
    Map<String, List<BackupEntry>> source, {
    required Directory privatePhotoDirectory,
    required Map<String, String> privatePhotoPaths,
    required Map<String, String> privatePhotoHashes,
  }) {
    return {
      for (final box in source.entries)
        box.key: [
          for (final entry in box.value)
            BackupEntry(
              key: _cloneHiveValue(entry.key),
              value: _sanitizePortableRecord(
                entry.value,
                boxName: box.key,
                privatePhotoDirectory: privatePhotoDirectory,
                privatePhotoPaths: privatePhotoPaths,
                privatePhotoHashes: privatePhotoHashes,
              ),
            ),
        ],
    };
  }

  Object? _sanitizePortableRecord(
    Object? value, {
    required String boxName,
    required Directory privatePhotoDirectory,
    required Map<String, String> privatePhotoPaths,
    required Map<String, String> privatePhotoHashes,
  }) {
    final sanitized = _sanitizePortablePaths(
      value,
      privatePhotoDirectory: privatePhotoDirectory,
      privatePhotoPaths: privatePhotoPaths,
      privatePhotoHashes: privatePhotoHashes,
    );
    if (boxName != StorageKeys.boxPhotos || sanitized is! Map) {
      return sanitized;
    }
    final photo = Map<Object?, Object?>.from(sanitized);
    if (photo['storageState'] == 'externalUnavailable') {
      photo
        ..['path'] = null
        ..['sourcePath'] = null;
    }
    final portablePath = photo['path'];
    if (portablePath is String && portablePath.startsWith('photos/')) {
      photo['contentHash'] = privatePhotoHashes[portablePath];
    }
    return photo;
  }

  Uint8List _encodeEntries(
    List<BackupEntry> source, {
    required String boxName,
  }) {
    final entries = <Map<String, dynamic>>[];
    for (final entry in source) {
      entries.add({
        'key': _encodeJsonValue(entry.key),
        'value': _encodeJsonValue(entry.value),
      });
    }
    entries.sort(
      (a, b) => jsonEncode(a['key']).compareTo(jsonEncode(b['key'])),
    );
    return _prettyJsonBytes({'box': boxName, 'entries': entries});
  }

  Object? _cloneHiveValue(Object? value) {
    if (value is Uint8List) return Uint8List.fromList(value);
    if (value is List) return value.map(_cloneHiveValue).toList();
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(
          _cloneHiveValue(key),
          _cloneHiveValue(item),
        ),
      );
    }
    return value;
  }

  Object? _sanitizePortablePaths(
    Object? value, {
    required Directory privatePhotoDirectory,
    required Map<String, String> privatePhotoPaths,
    required Map<String, String> privatePhotoHashes,
    String? field,
  }) {
    if (value is Uint8List) return value;
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(
          key,
          _sanitizePortablePaths(
            item,
            privatePhotoDirectory: privatePhotoDirectory,
            privatePhotoPaths: privatePhotoPaths,
            privatePhotoHashes: privatePhotoHashes,
            field: key is String ? key : null,
          ),
        ),
      );
    }
    if (value is List) {
      return value
          .map(
            (item) => _sanitizePortablePaths(
              item,
              privatePhotoDirectory: privatePhotoDirectory,
              privatePhotoPaths: privatePhotoPaths,
              privatePhotoHashes: privatePhotoHashes,
              field: field,
            ),
          )
          .toList();
    }
    if (value is String && _portablePathFields.contains(field)) {
      return _portablePath(
        value,
        privatePhotoDirectory: privatePhotoDirectory,
        privatePhotoPaths: privatePhotoPaths,
      );
    }
    return value;
  }

  String? _portablePath(
    String value, {
    required Directory privatePhotoDirectory,
    required Map<String, String> privatePhotoPaths,
  }) {
    if (!_isAbsoluteFilePath(value)) return value;
    final candidate = p.normalize(File(value).absolute.path);
    return privatePhotoPaths[candidate];
  }

  Object? _encodeJsonValue(Object? value) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      if (value.isFinite) return value;
      return {'_travelMateBackupType': 'double', 'value': value.toString()};
    }
    if (value is DateTime) {
      return {
        '_travelMateBackupType': 'dateTime',
        'value': value.toUtc().toIso8601String(),
      };
    }
    if (value is Uint8List) {
      return {'_travelMateBackupType': 'bytes', 'value': base64Encode(value)};
    }
    if (value is List) return value.map(_encodeJsonValue).toList();
    if (value is Map) {
      if (value.keys.every((key) => key is String)) {
        return value.map(
          (key, item) => MapEntry(key as String, _encodeJsonValue(item)),
        );
      }
      return {
        '_travelMateBackupType': 'map',
        'entries': [
          for (final item in value.entries)
            {
              'key': _encodeJsonValue(item.key),
              'value': _encodeJsonValue(item.value),
            },
        ],
      };
    }
    throw BackupException(
      'Unsupported Hive value type in backup: ${value.runtimeType}',
    );
  }

  bool _isAbsoluteFilePath(String value) =>
      p.isAbsolute(value) || p.windows.isAbsolute(value);

  void _ensureSafeRelativePath(String value) {
    if (value.startsWith('/') ||
        value.contains('\\') ||
        value.split('/').any((part) => part == '..' || part == '.')) {
      throw BackupException('Unsafe backup-relative path: $value');
    }
  }

  static Uint8List _prettyJsonBytes(Object? value) => Uint8List.fromList(
        utf8.encode('${const JsonEncoder.withIndent('  ').convert(value)}\n'),
      );

  static Future<Directory> _defaultPhotoDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'imported_photos'));
  }

  static const Set<String> _portablePathFields = {
    'path',
    'sourcePath',
    'cover',
    'offlinePackPath',
  };

  static const Map<String, String> _dataFilesByBox = {
    StorageKeys.boxTrips: 'data/trips.json',
    StorageKeys.boxFootprints: 'data/footprints.json',
    StorageKeys.boxPhotos: 'data/photos.json',
    StorageKeys.boxGuides: 'data/guides.json',
    StorageKeys.boxSettings: 'data/settings.json',
    StorageKeys.boxMetadata: 'data/metadata.json',
  };
}

class _BackupBoxes {
  const _BackupBoxes({
    required this.trips,
    required this.footprints,
    required this.photos,
    required this.guides,
    required this.settings,
    required this.metadata,
  });

  final Box<dynamic> trips;
  final Box<dynamic> footprints;
  final Box<dynamic> photos;
  final Box<dynamic> guides;
  final Box<dynamic> settings;
  final Box<dynamic> metadata;
}

class _BackupVersions {
  const _BackupVersions({
    required this.dataSchemaVersion,
    required this.backupFormatVersion,
  });

  final int dataSchemaVersion;
  final int backupFormatVersion;
}

class _BackupSnapshot {
  const _BackupSnapshot({
    required this.entries,
    required this.photos,
    required this.payload,
  });

  final Map<String, List<BackupEntry>> entries;
  final _PrivatePhotoInventory photos;
  final Map<String, Uint8List> payload;

  int countFor(String boxName) => entries[boxName]?.length ?? 0;
}

class _PrivatePhotoInventory {
  const _PrivatePhotoInventory({
    required this.files,
    required this.recordArchivePaths,
    required this.externalPhotoCount,
    required this.root,
  });

  final Map<String, _PrivatePhotoFile> files;
  final Map<String, String> recordArchivePaths;
  final int externalPhotoCount;
  final Directory root;

  Map<String, String> get hashByArchivePath => {
        for (final file in files.values)
          file.archivePath: file.identity.sha256Value,
      };

  int get fileCount => files.length;

  int get totalSizeBytes => files.values.fold(
        0,
        (total, file) => total + file.identity.sizeBytes,
      );
}

class _PrivatePhotoFile {
  const _PrivatePhotoFile({
    required this.archivePath,
    required this.source,
    required this.identity,
  });

  final String archivePath;
  final File source;
  final ManagedFileIdentity identity;
}

class _BackupStaging {
  const _BackupStaging({
    required this.directory,
    required this.manifest,
    required this.files,
    required this.createdAt,
    required this.photoCount,
    required this.privatePhotoBytes,
    required this.lease,
  });

  final Directory directory;
  final BackupManifest manifest;
  final Map<String, File> files;
  final DateTime createdAt;
  final int photoCount;
  final int privatePhotoBytes;
  final ManagedOperationLease lease;
}

class _StreamingZipEntry {
  const _StreamingZipEntry({
    required this.nameBytes,
    required this.crc32Value,
    required this.sizeBytes,
    required this.localHeaderOffset,
    required this.flags,
    required this.dosTime,
    required this.dosDate,
    required this.isDirectory,
  });

  final Uint8List nameBytes;
  final int crc32Value;
  final int sizeBytes;
  final int localHeaderOffset;
  final int flags;
  final int dosTime;
  final int dosDate;
  final bool isDirectory;
}

/// ZIP32/store writer with a data descriptor per file. File payloads are read
/// once in fixed stream chunks; no photo-sized or archive-sized buffer exists.
class _StreamingZipWriter {
  _StreamingZipWriter(this.destination, {required DateTime modified})
      : _dosTime = _zipTime(modified),
        _dosDate = _zipDate(modified);

  static const int _utf8Flag = 0x0800;
  static const int _dataDescriptorFlag = 0x0008;
  static const int _maxZip32Value = 0xffffffff;

  final File destination;
  final int _dosTime;
  final int _dosDate;
  final List<_StreamingZipEntry> _entries = [];
  RandomAccessFile? _output;
  bool _finished = false;

  Future<void> open() async {
    _output = await destination.open(mode: FileMode.write);
  }

  Future<void> addDirectory(String name) async {
    final normalized = name.endsWith('/') ? name : '$name/';
    final nameBytes = Uint8List.fromList(utf8.encode(normalized));
    final offset = await _position();
    _requireZip32(offset, 'ZIP local header offset');
    await _writeLocalHeader(
      nameBytes: nameBytes,
      flags: _utf8Flag,
      crc32Value: 0,
      sizeBytes: 0,
    );
    _entries.add(
      _StreamingZipEntry(
        nameBytes: nameBytes,
        crc32Value: 0,
        sizeBytes: 0,
        localHeaderOffset: offset,
        flags: _utf8Flag,
        dosTime: _dosTime,
        dosDate: _dosDate,
        isDirectory: true,
      ),
    );
  }

  Future<void> addFile(
    String name,
    File file, {
    required BackupCancellationToken cancellationToken,
    void Function(int bytes)? onBytes,
  }) async {
    final nameBytes = Uint8List.fromList(utf8.encode(name));
    final offset = await _position();
    _requireZip32(offset, 'ZIP local header offset');
    final sizeBytes = await file.length();
    _requireZip32(sizeBytes, 'ZIP entry size');
    const flags = _utf8Flag | _dataDescriptorFlag;
    await _writeLocalHeader(
      nameBytes: nameBytes,
      flags: flags,
      crc32Value: 0,
      sizeBytes: 0,
    );
    var crc = 0;
    var written = 0;
    await for (final chunk in file.openRead()) {
      cancellationToken.throwIfCancelled();
      await _output!.writeFrom(chunk);
      crc = getCrc32(chunk, crc);
      written += chunk.length;
      onBytes?.call(chunk.length);
    }
    if (written != sizeBytes) {
      throw BackupException(
        'Immutable staging file changed while streaming: $name',
        kind: BackupFailureKind.archiveFinalize,
      );
    }
    await _writeDataDescriptor(crc, sizeBytes);
    _entries.add(
      _StreamingZipEntry(
        nameBytes: nameBytes,
        crc32Value: crc,
        sizeBytes: sizeBytes,
        localHeaderOffset: offset,
        flags: flags,
        dosTime: _dosTime,
        dosDate: _dosDate,
        isDirectory: false,
      ),
    );
  }

  Future<void> finish() async {
    if (_finished) return;
    if (_entries.length > 0xffff) {
      throw const BackupException(
        'ZIP entry count exceeds the safe ZIP32 limit.',
        kind: BackupFailureKind.archiveFinalize,
      );
    }
    final centralOffset = await _position();
    _requireZip32(centralOffset, 'ZIP central directory offset');
    for (final entry in _entries) {
      final header = ByteData(46)
        ..setUint32(0, 0x02014b50, Endian.little)
        ..setUint16(4, 0x0314, Endian.little)
        ..setUint16(6, 20, Endian.little)
        ..setUint16(8, entry.flags, Endian.little)
        ..setUint16(10, 0, Endian.little)
        ..setUint16(12, entry.dosTime, Endian.little)
        ..setUint16(14, entry.dosDate, Endian.little)
        ..setUint32(16, entry.crc32Value, Endian.little)
        ..setUint32(20, entry.sizeBytes, Endian.little)
        ..setUint32(24, entry.sizeBytes, Endian.little)
        ..setUint16(28, entry.nameBytes.length, Endian.little)
        ..setUint16(30, 0, Endian.little)
        ..setUint16(32, 0, Endian.little)
        ..setUint16(34, 0, Endian.little)
        ..setUint16(36, 0, Endian.little)
        ..setUint32(
          38,
          entry.isDirectory ? 0x41ed0010 : 0x81a40000,
          Endian.little,
        )
        ..setUint32(42, entry.localHeaderOffset, Endian.little);
      await _write(header.buffer.asUint8List());
      await _write(entry.nameBytes);
    }
    final centralEnd = await _position();
    final centralSize = centralEnd - centralOffset;
    _requireZip32(centralSize, 'ZIP central directory size');
    final end = ByteData(22)
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(4, 0, Endian.little)
      ..setUint16(6, 0, Endian.little)
      ..setUint16(8, _entries.length, Endian.little)
      ..setUint16(10, _entries.length, Endian.little)
      ..setUint32(12, centralSize, Endian.little)
      ..setUint32(16, centralOffset, Endian.little)
      ..setUint16(20, 0, Endian.little);
    await _write(end.buffer.asUint8List());
    await _output!.flush();
    _finished = true;
  }

  Future<void> close() async {
    final output = _output;
    _output = null;
    await output?.close();
  }

  Future<void> _writeLocalHeader({
    required Uint8List nameBytes,
    required int flags,
    required int crc32Value,
    required int sizeBytes,
  }) async {
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, 0, Endian.little)
      ..setUint16(10, _dosTime, Endian.little)
      ..setUint16(12, _dosDate, Endian.little)
      ..setUint32(14, crc32Value, Endian.little)
      ..setUint32(18, sizeBytes, Endian.little)
      ..setUint32(22, sizeBytes, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    await _write(header.buffer.asUint8List());
    await _write(nameBytes);
  }

  Future<void> _writeDataDescriptor(int crc, int sizeBytes) async {
    final descriptor = ByteData(16)
      ..setUint32(0, 0x08074b50, Endian.little)
      ..setUint32(4, crc, Endian.little)
      ..setUint32(8, sizeBytes, Endian.little)
      ..setUint32(12, sizeBytes, Endian.little);
    await _write(descriptor.buffer.asUint8List());
  }

  Future<void> _write(Uint8List bytes) => _output!.writeFrom(bytes);

  Future<int> _position() => _output!.position();

  void _requireZip32(int value, String label) {
    if (value < 0 || value > _maxZip32Value) {
      throw BackupException(
        '$label exceeds the supported streaming ZIP32 limit.',
        kind: BackupFailureKind.archiveFinalize,
      );
    }
  }

  static int _zipTime(DateTime value) =>
      (value.hour << 11) | (value.minute << 5) | (value.second ~/ 2);

  static int _zipDate(DateTime value) {
    final year = value.year.clamp(1980, 2107);
    return ((year - 1980) << 9) | (value.month << 5) | value.day;
  }
}
