import 'dart:io';

import '../services/database_service.dart';
import '../services/imported_photo_storage_service.dart';
import '../../data/models/photo.dart';
import '../../data/repositories/photo_repository.dart';

class PrivatePhotoImportFacts {
  const PrivatePhotoImportFacts({
    required this.sourcePath,
    required this.storedPath,
    required this.fileSize,
    required this.sourceModifiedAt,
    required this.contentHash,
  });

  final String sourcePath;
  final String storedPath;
  final int fileSize;
  final DateTime sourceModifiedAt;
  final String contentHash;
}

class PrivatePhotoDuplicateQuery {
  const PrivatePhotoDuplicateQuery({
    this.assetId,
    this.sourcePath,
    this.takenAt,
    this.width,
    this.height,
  });

  final String? assetId;
  final String? sourcePath;
  final DateTime? takenAt;
  final int? width;
  final int? height;
}

class PrivatePhotoImportResult {
  const PrivatePhotoImportResult.created(this.photo)
      : duplicate = null,
        isDuplicate = false;

  const PrivatePhotoImportResult.duplicate(this.duplicate)
      : photo = null,
        isDuplicate = true;

  final Photo? photo;
  final Photo? duplicate;
  final bool isDuplicate;
}

class PrivatePhotoImportException implements Exception {
  const PrivatePhotoImportException(
    this.message, {
    required this.businessError,
    this.hiveCompensationError,
    this.fileCleanupError,
    this.residualPath,
  });

  final String message;
  final Object businessError;
  final Object? hiveCompensationError;
  final Object? fileCleanupError;
  final String? residualPath;

  Object get cause => businessError;

  /// Critical failures mean the Hive compensation could not be proven
  /// complete. Batch callers must stop immediately instead of classifying the
  /// failure as one recoverable photo error.
  bool get isCriticalConsistencyFailure =>
      hiveCompensationError != null ||
      businessError is CompositeBusinessWriteCriticalException;

  String get safeDiagnosticSummary {
    final parts = <String>[
      '业务错误：${businessError.runtimeType}',
      if (hiveCompensationError != null)
        'Hive 补偿错误：${hiveCompensationError.runtimeType}',
      if (fileCleanupError != null) '文件清理错误：${fileCleanupError.runtimeType}',
      if (residualPath != null) '受管残留路径：$residualPath',
    ];
    return parts.join('\n');
  }

  @override
  String toString() => residualPath == null
      ? 'PrivatePhotoImportException: $message'
      : 'PrivatePhotoImportException: $message; residual=$residualPath';
}

enum PrivatePhotoImportStage { privateFileCopied, photoRecordCreated }

typedef PrivatePhotoImportHook = Future<void> Function(
  PrivatePhotoImportStage stage,
);

/// Persists one private photo and its Hive record in one business-write scope.
class PrivatePhotoImportService {
  const PrivatePhotoImportService({
    DatabaseService? databaseService,
    ImportedPhotoStorageService photoStorage =
        const ImportedPhotoStorageService(),
    this.onStage,
    this.compensationFailureInjectorForTesting,
  })  : _databaseService = databaseService,
        _photoStorage = photoStorage;

  final DatabaseService? _databaseService;
  final ImportedPhotoStorageService _photoStorage;
  final PrivatePhotoImportHook? onStage;
  final Future<void> Function()? compensationFailureInjectorForTesting;

  DatabaseService get _db => _databaseService ?? DatabaseService.instance;

  Future<PrivatePhotoImportResult> importFile({
    required File source,
    required String preferredFileName,
    required PhotoRepository photoRepository,
    required PrivatePhotoDuplicateQuery duplicateQuery,
    required Photo Function(PrivatePhotoImportFacts facts) buildPhoto,
  }) async {
    ImportedPhotoCopy? privateCopy;
    try {
      return await _db.runCompositeBusinessWrite(
        () async {
          final sourceType = await FileSystemEntity.type(
            source.path,
            followLinks: true,
          );
          if (sourceType != FileSystemEntityType.file) {
            throw FileSystemException(
              'Import source is not a readable file',
              source.path,
            );
          }
          final stat = await source.stat();
          final contentHash = await _photoStorage.contentHashForFile(source);
          final duplicate = photoRepository.findDuplicate(
            assetId: duplicateQuery.assetId,
            contentHash: contentHash,
            sourcePath: duplicateQuery.sourcePath,
            fileSize: stat.size,
            sourceModifiedAt: stat.modified,
            takenAt: duplicateQuery.takenAt,
            width: duplicateQuery.width,
            height: duplicateQuery.height,
          );
          if (duplicate != null) {
            return PrivatePhotoImportResult.duplicate(duplicate);
          }

          privateCopy = await _photoStorage.importFileWithResult(
            source,
            preferredFileName: preferredFileName,
          );
          final installedCopy = privateCopy!;
          await onStage?.call(PrivatePhotoImportStage.privateFileCopied);
          final facts = PrivatePhotoImportFacts(
            sourcePath: source.path,
            storedPath: installedCopy.path,
            fileSize: installedCopy.fileSize ?? stat.size,
            sourceModifiedAt: stat.modified,
            contentHash: installedCopy.contentHash ?? contentHash,
          );
          final photo = await photoRepository.create(buildPhoto(facts));
          await onStage?.call(PrivatePhotoImportStage.photoRecordCreated);
          return PrivatePhotoImportResult.created(photo);
        },
        compensationFailureInjectorForTesting:
            compensationFailureInjectorForTesting,
      );
    } catch (error, stackTrace) {
      final copy = privateCopy;
      final critical =
          error is CompositeBusinessWriteCriticalException ? error : null;
      Object? cleanupError;
      String? residualPath;
      // DatabaseService has already completed Hive compensation before the
      // failed composite Future reaches this catch. If Hive compensation was
      // critical, preserve the file so no surviving record can point at a
      // path we deleted.
      if (copy != null && copy.createdNewFile) {
        if (critical != null) {
          residualPath = copy.path;
        } else {
          QuarantinedPhotoCopy? quarantined;
          try {
            var referenced = false;
            await _db.runCompositeBusinessWrite(() async {
              final paths = photoRepository.getAll().map(
                    (photo) => photo.path,
                  );
              referenced = await _photoStorage.hasCanonicalReference(
                copy.path,
                paths,
              );
              if (referenced) return;
              quarantined = await _photoStorage.quarantineIfLastReference(
                copy.path,
                remainingReferencedPaths:
                    photoRepository.getAll().map((photo) => photo.path),
              );
            });
            if (referenced) {
              residualPath = copy.path;
            } else if (quarantined != null) {
              await _photoStorage.discardQuarantinedCopy(quarantined!);
            }
          } catch (cleanupFailure) {
            cleanupError = cleanupFailure;
            residualPath = quarantined?.quarantinePath ?? copy.path;
          }
        }
      }
      if (critical == null && cleanupError == null && residualPath == null) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      Error.throwWithStackTrace(
        PrivatePhotoImportException(
          critical == null
              ? 'Photo import failed; Hive was restored before private-file '
                  'cleanup.'
              : 'Photo import failed and Hive compensation was incomplete; '
                  'the private file was retained.',
          businessError: critical?.operationError ?? error,
          hiveCompensationError: critical,
          fileCleanupError: cleanupError,
          residualPath: residualPath,
        ),
        stackTrace,
      );
    }
  }
}
