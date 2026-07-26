import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'backup_service.dart';
import 'data_reset_models.dart';
import 'managed_path_safety.dart';
import 'restore_execution_service.dart';

typedef DataResetDirectoryResolver = Future<Directory?> Function();
typedef DataResetEntityDeleter = Future<void> Function(
  FileSystemEntity entity,
);

/// Deletes contents only from directories returned by app-scoped platform
/// APIs. Directory links are deleted as links and are never traversed.
class DefaultDataResetFileSystem implements DataResetFileSystemAdapter {
  const DefaultDataResetFileSystem({
    DataResetDirectoryResolver applicationSupportDirectoryResolver =
        getApplicationSupportDirectory,
    DataResetDirectoryResolver? restoreSnapshotsDirectoryResolver,
    DataResetDirectoryResolver? restoreOperationsDirectoryResolver,
    DataResetDirectoryResolver? backupOperationsDirectoryResolver,
    DataResetDirectoryResolver? photoDeleteQuarantineDirectoryResolver,
    DataResetDirectoryResolver temporaryDirectoryResolver =
        getTemporaryDirectory,
    DataResetDirectoryResolver cacheDirectoryResolver =
        getApplicationCacheDirectory,
    DataResetEntityDeleter? entityDeleter,
  })  : _applicationSupportDirectoryResolver =
            applicationSupportDirectoryResolver,
        _restoreSnapshotsDirectoryResolver = restoreSnapshotsDirectoryResolver,
        _restoreOperationsDirectoryResolver =
            restoreOperationsDirectoryResolver,
        _backupOperationsDirectoryResolver = backupOperationsDirectoryResolver,
        _photoDeleteQuarantineDirectoryResolver =
            photoDeleteQuarantineDirectoryResolver,
        _temporaryDirectoryResolver = temporaryDirectoryResolver,
        _cacheDirectoryResolver = cacheDirectoryResolver,
        _entityDeleter = entityDeleter;

  final DataResetDirectoryResolver _applicationSupportDirectoryResolver;
  final DataResetDirectoryResolver? _restoreSnapshotsDirectoryResolver;
  final DataResetDirectoryResolver? _restoreOperationsDirectoryResolver;
  final DataResetDirectoryResolver? _backupOperationsDirectoryResolver;
  final DataResetDirectoryResolver? _photoDeleteQuarantineDirectoryResolver;
  final DataResetDirectoryResolver _temporaryDirectoryResolver;
  final DataResetDirectoryResolver _cacheDirectoryResolver;
  final DataResetEntityDeleter? _entityDeleter;

  @override
  Future<DataResetFileSystemPreview> preview() async {
    final privatePhotos = await _scan(await _privatePhotosDirectory());
    final restoreOperations = await _scanRestoreOperations(
      await _restoreOperationsDirectory(),
    );
    final restoreSnapshots = await _scanRestoreSnapshots(
      await _restoreSnapshotsDirectory(),
    );
    final backupOperations = await _scan(await _backupOperationsDirectory());
    final quarantine = await _scan(await _photoDeleteQuarantineDirectory());
    final temporary = await _scan(await _temporaryDirectoryResolver());
    final cache = await _scan(await _cacheDirectoryResolver());
    return DataResetFileSystemPreview(
      privatePhotoCount: privatePhotos.fileCount,
      privatePhotoSizeBytes: privatePhotos.sizeBytes,
      restoreOperationCount: restoreOperations.operationCount,
      stagedRestoreBackupCount: restoreOperations.stagedBackupCount,
      stagedRestoreBackupSizeBytes: restoreOperations.stagedBackupSizeBytes,
      stagedRestorePhotoCount: restoreOperations.stagedPhotoCount,
      stagedRestorePhotoSizeBytes: restoreOperations.stagedPhotoSizeBytes,
      restoreOperationArtifactCount: restoreOperations.artifactCount,
      restoreOperationArtifactSizeBytes: restoreOperations.artifactSizeBytes,
      rollbackSnapshotCount: restoreSnapshots.fileCount,
      rollbackSnapshotSizeBytes: restoreSnapshots.sizeBytes,
      restoreSnapshotArtifactCount: restoreSnapshots.artifactFileCount,
      restoreSnapshotArtifactSizeBytes: restoreSnapshots.artifactSizeBytes,
      temporaryEntryCount: temporary.entryCount,
      cacheEntryCount: cache.entryCount,
      backupOperationArtifactCount: backupOperations.fileCount,
      backupOperationArtifactSizeBytes: backupOperations.sizeBytes,
      quarantineFileCount: quarantine.fileCount,
      quarantineSizeBytes: quarantine.sizeBytes,
    );
  }

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async {
    var successfulItemCount = 0;
    final failures = <DataResetFailure>[];
    final clearedRoots = <String>{};
    var clearedBackupOperationArtifactCount = 0;
    var clearedQuarantineFileCount = 0;

    final targets = <_DirectoryTarget>[
      _DirectoryTarget(
        stage: DataResetFailureStage.privatePhotos,
        label: 'imported_photos',
        resolve: _privatePhotosDirectory,
        requiredBaseName: 'imported_photos',
      ),
      _DirectoryTarget(
        stage: DataResetFailureStage.backupOperations,
        label: 'backup_operations',
        resolve: _backupOperationsDirectory,
        requiredBaseName: 'backup_operations',
      ),
      _DirectoryTarget(
        stage: DataResetFailureStage.photoDeleteQuarantine,
        label: 'photo_delete_quarantine',
        resolve: _photoDeleteQuarantineDirectory,
        requiredBaseName: 'photo_delete_quarantine',
      ),
      _DirectoryTarget(
        stage: DataResetFailureStage.temporaryFiles,
        label: 'App 临时目录',
        resolve: _temporaryDirectoryResolver,
      ),
      _DirectoryTarget(
        stage: DataResetFailureStage.appCache,
        label: 'App cache',
        resolve: _cacheDirectoryResolver,
      ),
    ];

    for (final target in targets) {
      try {
        final root = await target.resolve();
        final rootPath = ManagedPathSafety.validatedRootPath(
          root,
          requiredBaseName: target.requiredBaseName,
        );
        if (!clearedRoots.add(rootPath)) continue;
        final clearedItemCount = await _clearRoot(
          Directory(rootPath),
          rootPath: rootPath,
          target: target,
          failures: failures,
        );
        successfulItemCount += clearedItemCount;
        if (target.label == 'backup_operations') {
          clearedBackupOperationArtifactCount = clearedItemCount;
        } else if (target.label == 'photo_delete_quarantine') {
          clearedQuarantineFileCount = clearedItemCount;
        }
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: target.stage,
            item: target.label,
            reason: error.toString(),
          ),
        );
      }
    }

    return DataResetFileSystemResult(
      successfulItemCount: successfulItemCount,
      failures: failures,
      clearedBackupOperationArtifactCount: clearedBackupOperationArtifactCount,
      clearedQuarantineFileCount: clearedQuarantineFileCount,
    );
  }

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async {
    try {
      final root = await _restoreOperationsDirectory();
      final rootPath = ManagedPathSafety.validatedRootPath(
        root,
        requiredBaseName: RestoreExecutionService.operationDirectoryName,
      );
      return _clearRestoreOperationsRoot(
        Directory(rootPath),
        rootPath: rootPath,
      );
    } catch (error) {
      return DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: [
          DataResetFailure(
            stage: DataResetFailureStage.restoreOperations,
            item: RestoreExecutionService.operationDirectoryName,
            reason: error.toString(),
          ),
        ],
      );
    }
  }

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async {
    try {
      final root = await _restoreSnapshotsDirectory();
      final rootPath = ManagedPathSafety.validatedRootPath(
        root,
        requiredBaseName: 'restore_snapshots',
      );
      return _clearRestoreSnapshotsRoot(
        Directory(rootPath),
        rootPath: rootPath,
      );
    } catch (error) {
      return DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: [
          DataResetFailure(
            stage: DataResetFailureStage.restoreSnapshots,
            item: 'restore_snapshots',
            reason: error.toString(),
          ),
        ],
      );
    }
  }

  /// Convenience entry point for direct filesystem tests. DataResetService
  /// invokes the phases separately so schema initialization happens before
  /// historical restore operations and snapshots are deleted.
  Future<DataResetFileSystemResult> clear() async {
    final managed = await clearManagedFiles();
    final operations = await clearRestoreOperations();
    final snapshots = await clearRestoreSnapshots();
    return DataResetFileSystemResult(
      successfulItemCount: managed.successfulItemCount +
          operations.successfulItemCount +
          snapshots.successfulItemCount,
      failures: [
        ...managed.failures,
        ...operations.failures,
        ...snapshots.failures,
      ],
      clearedRestoreOperationCount: operations.clearedRestoreOperationCount,
      clearedStagedRestoreBackupCount:
          operations.clearedStagedRestoreBackupCount,
      clearedStagedRestorePhotoCount: operations.clearedStagedRestorePhotoCount,
      clearedRestoreOperationArtifactCount:
          operations.clearedRestoreOperationArtifactCount,
      clearedRollbackSnapshotCount: snapshots.clearedRollbackSnapshotCount,
      clearedRestoreSnapshotArtifactCount:
          snapshots.clearedRestoreSnapshotArtifactCount,
      clearedBackupOperationArtifactCount:
          managed.clearedBackupOperationArtifactCount,
      clearedQuarantineFileCount: managed.clearedQuarantineFileCount,
    );
  }

  Future<Directory> _privatePhotosDirectory() async {
    final support = await _applicationSupportDirectory();
    final supportPath = support.path;

    final privatePhotosPath = ManagedPathSafety.validatedRootPath(
      Directory(p.join(supportPath, 'imported_photos')),
      requiredBaseName: 'imported_photos',
    );
    if (!p.isWithin(supportPath, privatePhotosPath)) {
      throw FileSystemException(
        'imported_photos must be strictly inside Application Support',
        privatePhotosPath,
      );
    }
    return Directory(privatePhotosPath);
  }

  Future<Directory> _restoreSnapshotsDirectory() async {
    final support = await _applicationSupportDirectory();
    final resolver = _restoreSnapshotsDirectoryResolver;
    final snapshots = resolver == null
        ? Directory(p.join(support.path, 'restore_snapshots'))
        : await resolver();
    final snapshotsPath = ManagedPathSafety.validatedRootPath(
      snapshots,
      requiredBaseName: 'restore_snapshots',
    );
    ManagedPathSafety.ensureWithinRoot(support.path, snapshotsPath);
    if (!p.equals(p.dirname(snapshotsPath), support.path)) {
      throw FileSystemException(
        'restore_snapshots must be a direct child of Application Support',
        snapshotsPath,
      );
    }
    return ManagedPathSafety.validateRealDirectory(
      Directory(snapshotsPath),
      requiredBaseName: 'restore_snapshots',
      rejectLinksInTree: true,
    );
  }

  Future<Directory> _restoreOperationsDirectory() async {
    final support = await _applicationSupportDirectory();
    final resolver = _restoreOperationsDirectoryResolver;
    final operations = resolver == null
        ? Directory(
            p.join(
              support.path,
              RestoreExecutionService.operationDirectoryName,
            ),
          )
        : await resolver();
    final operationsPath = ManagedPathSafety.validatedRootPath(
      operations,
      requiredBaseName: RestoreExecutionService.operationDirectoryName,
    );
    ManagedPathSafety.ensureWithinRoot(support.path, operationsPath);
    if (!p.equals(p.dirname(operationsPath), support.path)) {
      throw FileSystemException(
        'restore_operations must be a direct child of Application Support',
        operationsPath,
      );
    }
    return ManagedPathSafety.validateRealDirectory(
      Directory(operationsPath),
      requiredBaseName: RestoreExecutionService.operationDirectoryName,
      rejectLinksInTree: true,
    );
  }

  Future<Directory> _backupOperationsDirectory() => _managedDirectChild(
        'backup_operations',
        _backupOperationsDirectoryResolver,
      );

  Future<Directory> _photoDeleteQuarantineDirectory() => _managedDirectChild(
        'photo_delete_quarantine',
        _photoDeleteQuarantineDirectoryResolver,
      );

  Future<Directory> _managedDirectChild(
    String name,
    DataResetDirectoryResolver? resolver,
  ) async {
    final support = await _applicationSupportDirectory();
    final directory = resolver == null
        ? Directory(p.join(support.path, name))
        : await resolver();
    final path = ManagedPathSafety.validatedRootPath(
      directory,
      requiredBaseName: name,
    );
    ManagedPathSafety.ensureWithinRoot(support.path, path);
    if (!p.equals(p.dirname(path), support.path)) {
      throw FileSystemException(
        '$name must be a direct child of Application Support',
        path,
      );
    }
    return ManagedPathSafety.validateRealDirectory(
      Directory(path),
      requiredBaseName: name,
      rejectLinksInTree: true,
    );
  }

  Future<Directory> _applicationSupportDirectory() async {
    final support = await ManagedPathSafety.validateRealDirectory(
      await _applicationSupportDirectoryResolver(),
    );
    if (!await support.exists()) {
      throw FileSystemException(
        'Application Support root must be an existing directory',
        support.path,
      );
    }
    return support;
  }

  Future<_DirectorySnapshot> _scan(Directory? root) async {
    final rootPath = ManagedPathSafety.validatedRootPath(root);
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) {
      return const _DirectorySnapshot();
    }
    if (rootType == FileSystemEntityType.link) {
      return const _DirectorySnapshot(entryCount: 1);
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException('Managed path is not a directory', rootPath);
    }

    var fileCount = 0;
    var entryCount = 0;
    var sizeBytes = 0;
    await for (final entity
        in Directory(rootPath).list(recursive: true, followLinks: false)) {
      final entityPath = p.normalize(entity.path);
      ManagedPathSafety.ensureWithinRoot(rootPath, entityPath);
      final type = await FileSystemEntity.type(entityPath, followLinks: false);
      if (type == FileSystemEntityType.file) {
        fileCount++;
        entryCount++;
        sizeBytes += await File(entityPath).length();
      } else if (type == FileSystemEntityType.link) {
        entryCount++;
      }
    }
    return _DirectorySnapshot(
      fileCount: fileCount,
      entryCount: entryCount,
      sizeBytes: sizeBytes,
    );
  }

  Future<_RestoreOperationDirectorySnapshot> _scanRestoreOperations(
    Directory root,
  ) async {
    final rootPath = ManagedPathSafety.validatedRootPath(
      root,
      requiredBaseName: RestoreExecutionService.operationDirectoryName,
    );
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) {
      return const _RestoreOperationDirectorySnapshot();
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'restore_operations must be a real directory',
        rootPath,
      );
    }

    var operationCount = 0;
    await for (final entity in Directory(rootPath).list(followLinks: false)) {
      final entityPath = p.normalize(entity.path);
      ManagedPathSafety.ensureWithinRoot(rootPath, entityPath);
      if (await FileSystemEntity.type(entityPath, followLinks: false) ==
          FileSystemEntityType.directory) {
        operationCount++;
      }
    }

    var stagedBackupCount = 0;
    var stagedBackupSizeBytes = 0;
    var stagedPhotoCount = 0;
    var stagedPhotoSizeBytes = 0;
    var artifactCount = 0;
    var artifactSizeBytes = 0;
    await for (final entity
        in Directory(rootPath).list(recursive: true, followLinks: false)) {
      final entityPath = p.normalize(entity.path);
      ManagedPathSafety.ensureWithinRoot(rootPath, entityPath);
      final type = await FileSystemEntity.type(entityPath, followLinks: false);
      if (type != FileSystemEntityType.file) continue;

      final sizeBytes = await File(entityPath).length();
      switch (_restoreOperationFileKind(rootPath, entityPath)) {
        case _RestoreOperationFileKind.stagedBackup:
          stagedBackupCount++;
          stagedBackupSizeBytes += sizeBytes;
          break;
        case _RestoreOperationFileKind.stagedPhoto:
          stagedPhotoCount++;
          stagedPhotoSizeBytes += sizeBytes;
          break;
        case _RestoreOperationFileKind.artifact:
          artifactCount++;
          artifactSizeBytes += sizeBytes;
          break;
      }
    }
    return _RestoreOperationDirectorySnapshot(
      operationCount: operationCount,
      stagedBackupCount: stagedBackupCount,
      stagedBackupSizeBytes: stagedBackupSizeBytes,
      stagedPhotoCount: stagedPhotoCount,
      stagedPhotoSizeBytes: stagedPhotoSizeBytes,
      artifactCount: artifactCount,
      artifactSizeBytes: artifactSizeBytes,
    );
  }

  Future<_RestoreSnapshotDirectorySnapshot> _scanRestoreSnapshots(
    Directory root,
  ) async {
    final rootPath = ManagedPathSafety.validatedRootPath(
      root,
      requiredBaseName: 'restore_snapshots',
    );
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) {
      return const _RestoreSnapshotDirectorySnapshot();
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'restore_snapshots must be a real directory',
        rootPath,
      );
    }

    var archiveCount = 0;
    var archiveSizeBytes = 0;
    var artifactCount = 0;
    var artifactSizeBytes = 0;
    await for (final entity
        in Directory(rootPath).list(recursive: true, followLinks: false)) {
      final entityPath = p.normalize(entity.path);
      ManagedPathSafety.ensureWithinRoot(rootPath, entityPath);
      final type = await FileSystemEntity.type(entityPath, followLinks: false);
      if (type != FileSystemEntityType.file) continue;

      final sizeBytes = await File(entityPath).length();
      if (_isRollbackArchive(entityPath)) {
        archiveCount++;
        archiveSizeBytes += sizeBytes;
      } else {
        artifactCount++;
        artifactSizeBytes += sizeBytes;
      }
    }
    return _RestoreSnapshotDirectorySnapshot(
      fileCount: archiveCount,
      sizeBytes: archiveSizeBytes,
      artifactFileCount: artifactCount,
      artifactSizeBytes: artifactSizeBytes,
    );
  }

  Future<DataResetFileSystemResult> _clearRestoreSnapshotsRoot(
    Directory root, {
    required String rootPath,
  }) async {
    final failures = <DataResetFailure>[];
    final counts = _RestoreSnapshotClearCounts();
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) {
      return DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: failures,
      );
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'restore_snapshots must be a real directory',
        rootPath,
      );
    }

    await _clearRestoreSnapshotChildren(
      root,
      rootPath: rootPath,
      counts: counts,
      failures: failures,
    );
    return DataResetFileSystemResult(
      successfulItemCount: counts.archiveCount + counts.artifactCount,
      failures: failures,
      clearedRollbackSnapshotCount: counts.archiveCount,
      clearedRestoreSnapshotArtifactCount: counts.artifactCount,
    );
  }

  Future<DataResetFileSystemResult> _clearRestoreOperationsRoot(
    Directory root, {
    required String rootPath,
  }) async {
    final failures = <DataResetFailure>[];
    final counts = _RestoreOperationClearCounts();
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) {
      return DataResetFileSystemResult(
        successfulItemCount: 0,
        failures: failures,
      );
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'restore_operations must be a real directory',
        rootPath,
      );
    }

    await _clearRestoreOperationChildren(
      root,
      rootPath: rootPath,
      counts: counts,
      failures: failures,
    );
    return DataResetFileSystemResult(
      successfulItemCount: counts.operationCount +
          counts.stagedBackupCount +
          counts.stagedPhotoCount +
          counts.artifactCount,
      failures: failures,
      clearedRestoreOperationCount: counts.operationCount,
      clearedStagedRestoreBackupCount: counts.stagedBackupCount,
      clearedStagedRestorePhotoCount: counts.stagedPhotoCount,
      clearedRestoreOperationArtifactCount: counts.artifactCount,
    );
  }

  Future<void> _clearRestoreOperationChildren(
    Directory directory, {
    required String rootPath,
    required _RestoreOperationClearCounts counts,
    required List<DataResetFailure> failures,
  }) async {
    List<FileSystemEntity> children;
    try {
      children = await directory.list(followLinks: false).toList();
    } catch (error) {
      failures.add(
        DataResetFailure(
          stage: DataResetFailureStage.restoreOperations,
          item: directory.path,
          reason: error.toString(),
        ),
      );
      return;
    }

    for (final child in children) {
      final childPath = p.normalize(child.path);
      var stage = DataResetFailureStage.restoreOperationArtifacts;
      try {
        ManagedPathSafety.ensureWithinRoot(rootPath, childPath);
        final type = await FileSystemEntity.type(childPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          await _clearRestoreOperationChildren(
            Directory(childPath),
            rootPath: rootPath,
            counts: counts,
            failures: failures,
          );
          final isEmpty = await Directory(
            childPath,
          ).list(followLinks: false).isEmpty;
          if (isEmpty) {
            stage = DataResetFailureStage.restoreOperations;
            await _deleteEntity(Directory(childPath));
            if (p.equals(p.dirname(childPath), rootPath)) {
              counts.operationCount++;
            }
          }
        } else if (type == FileSystemEntityType.file) {
          final kind = _restoreOperationFileKind(rootPath, childPath);
          stage = kind.failureStage;
          await _deleteEntity(File(childPath));
          counts.increment(kind);
        } else if (type == FileSystemEntityType.link) {
          await _deleteEntity(Link(childPath));
          counts.artifactCount++;
        }
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: stage,
            item: childPath,
            reason: error.toString(),
          ),
        );
      }
    }
  }

  Future<void> _clearRestoreSnapshotChildren(
    Directory directory, {
    required String rootPath,
    required _RestoreSnapshotClearCounts counts,
    required List<DataResetFailure> failures,
  }) async {
    List<FileSystemEntity> children;
    try {
      children = await directory.list(followLinks: false).toList();
    } catch (error) {
      failures.add(
        DataResetFailure(
          stage: DataResetFailureStage.restoreSnapshots,
          item: directory.path,
          reason: error.toString(),
        ),
      );
      return;
    }

    for (final child in children) {
      final childPath = p.normalize(child.path);
      var stage = DataResetFailureStage.restoreSnapshotArtifacts;
      try {
        ManagedPathSafety.ensureWithinRoot(rootPath, childPath);
        final type = await FileSystemEntity.type(childPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          await _clearRestoreSnapshotChildren(
            Directory(childPath),
            rootPath: rootPath,
            counts: counts,
            failures: failures,
          );
          final isEmpty = await Directory(
            childPath,
          ).list(followLinks: false).isEmpty;
          if (isEmpty) await _deleteEntity(Directory(childPath));
        } else if (type == FileSystemEntityType.file) {
          final isArchive = _isRollbackArchive(childPath);
          stage = isArchive
              ? DataResetFailureStage.restoreSnapshots
              : DataResetFailureStage.restoreSnapshotArtifacts;
          await _deleteEntity(File(childPath));
          if (isArchive) {
            counts.archiveCount++;
          } else {
            counts.artifactCount++;
          }
        } else if (type == FileSystemEntityType.link) {
          await _deleteEntity(Link(childPath));
          counts.artifactCount++;
        }
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: stage,
            item: childPath,
            reason: error.toString(),
          ),
        );
      }
    }
  }

  bool _isRollbackArchive(String path) =>
      p.basename(path).endsWith(BackupService.fileExtension);

  _RestoreOperationFileKind _restoreOperationFileKind(
    String rootPath,
    String filePath,
  ) {
    final relativeSegments = p.split(p.relative(filePath, from: rootPath));
    if (relativeSegments.length == 2 &&
        relativeSegments.last == RestoreExecutionService.stagedBackupFileName) {
      return _RestoreOperationFileKind.stagedBackup;
    }
    if (relativeSegments.length >= 3 &&
        relativeSegments[1] ==
            RestoreExecutionService.stagedPhotosDirectoryName) {
      return _RestoreOperationFileKind.stagedPhoto;
    }
    return _RestoreOperationFileKind.artifact;
  }

  Future<void> _deleteEntity(FileSystemEntity entity) {
    final deleter = _entityDeleter;
    return deleter == null ? entity.delete() : deleter(entity);
  }

  Future<int> _clearRoot(
    Directory root, {
    required String rootPath,
    required _DirectoryTarget target,
    required List<DataResetFailure> failures,
  }) async {
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) return 0;
    if (rootType == FileSystemEntityType.link) {
      await _deleteEntity(Link(rootPath));
      return 1;
    }
    if (rootType != FileSystemEntityType.directory) {
      throw FileSystemException('Managed path is not a directory', rootPath);
    }
    return _clearDirectoryChildren(
      root,
      rootPath: rootPath,
      target: target,
      failures: failures,
    );
  }

  Future<int> _clearDirectoryChildren(
    Directory directory, {
    required String rootPath,
    required _DirectoryTarget target,
    required List<DataResetFailure> failures,
  }) async {
    List<FileSystemEntity> children;
    try {
      children = await directory.list(followLinks: false).toList();
    } catch (error) {
      failures.add(
        DataResetFailure(
          stage: target.stage,
          item: directory.path,
          reason: error.toString(),
        ),
      );
      return 0;
    }

    var successfulItemCount = 0;
    for (final child in children) {
      final childPath = p.normalize(child.path);
      try {
        ManagedPathSafety.ensureWithinRoot(rootPath, childPath);
        final type = await FileSystemEntity.type(childPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          successfulItemCount += await _clearDirectoryChildren(
            Directory(childPath),
            rootPath: rootPath,
            target: target,
            failures: failures,
          );
          final remaining = await Directory(
            childPath,
          ).list(followLinks: false).isEmpty;
          if (remaining) await _deleteEntity(Directory(childPath));
        } else if (type == FileSystemEntityType.file) {
          await _deleteEntity(File(childPath));
          successfulItemCount++;
        } else if (type == FileSystemEntityType.link) {
          await _deleteEntity(Link(childPath));
          successfulItemCount++;
        }
      } catch (error) {
        failures.add(
          DataResetFailure(
            stage: target.stage,
            item: childPath,
            reason: error.toString(),
          ),
        );
      }
    }
    return successfulItemCount;
  }
}

class _DirectoryTarget {
  const _DirectoryTarget({
    required this.stage,
    required this.label,
    required this.resolve,
    this.requiredBaseName,
  });

  final DataResetFailureStage stage;
  final String label;
  final DataResetDirectoryResolver resolve;
  final String? requiredBaseName;
}

class _DirectorySnapshot {
  const _DirectorySnapshot({
    this.fileCount = 0,
    this.entryCount = 0,
    this.sizeBytes = 0,
  });

  final int fileCount;
  final int entryCount;
  final int sizeBytes;
}

class _RestoreSnapshotDirectorySnapshot {
  const _RestoreSnapshotDirectorySnapshot({
    this.fileCount = 0,
    this.sizeBytes = 0,
    this.artifactFileCount = 0,
    this.artifactSizeBytes = 0,
  });

  final int fileCount;
  final int sizeBytes;
  final int artifactFileCount;
  final int artifactSizeBytes;
}

class _RestoreOperationDirectorySnapshot {
  const _RestoreOperationDirectorySnapshot({
    this.operationCount = 0,
    this.stagedBackupCount = 0,
    this.stagedBackupSizeBytes = 0,
    this.stagedPhotoCount = 0,
    this.stagedPhotoSizeBytes = 0,
    this.artifactCount = 0,
    this.artifactSizeBytes = 0,
  });

  final int operationCount;
  final int stagedBackupCount;
  final int stagedBackupSizeBytes;
  final int stagedPhotoCount;
  final int stagedPhotoSizeBytes;
  final int artifactCount;
  final int artifactSizeBytes;
}

enum _RestoreOperationFileKind {
  stagedBackup,
  stagedPhoto,
  artifact,
}

extension on _RestoreOperationFileKind {
  DataResetFailureStage get failureStage => switch (this) {
        _RestoreOperationFileKind.stagedBackup =>
          DataResetFailureStage.restoreOperationBackups,
        _RestoreOperationFileKind.stagedPhoto =>
          DataResetFailureStage.restoreOperationPhotos,
        _RestoreOperationFileKind.artifact =>
          DataResetFailureStage.restoreOperationArtifacts,
      };
}

class _RestoreOperationClearCounts {
  int operationCount = 0;
  int stagedBackupCount = 0;
  int stagedPhotoCount = 0;
  int artifactCount = 0;

  void increment(_RestoreOperationFileKind kind) {
    switch (kind) {
      case _RestoreOperationFileKind.stagedBackup:
        stagedBackupCount++;
        break;
      case _RestoreOperationFileKind.stagedPhoto:
        stagedPhotoCount++;
        break;
      case _RestoreOperationFileKind.artifact:
        artifactCount++;
        break;
    }
  }
}

class _RestoreSnapshotClearCounts {
  int archiveCount = 0;
  int artifactCount = 0;
}
