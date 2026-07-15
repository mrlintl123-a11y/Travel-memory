import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data_reset_models.dart';

typedef DataResetDirectoryResolver = Future<Directory?> Function();

/// Deletes contents only from directories returned by app-scoped platform
/// APIs. Directory links are deleted as links and are never traversed.
class DefaultDataResetFileSystem implements DataResetFileSystemAdapter {
  const DefaultDataResetFileSystem({
    DataResetDirectoryResolver applicationSupportDirectoryResolver =
        getApplicationSupportDirectory,
    DataResetDirectoryResolver temporaryDirectoryResolver =
        getTemporaryDirectory,
    DataResetDirectoryResolver cacheDirectoryResolver =
        getApplicationCacheDirectory,
  })  : _applicationSupportDirectoryResolver =
            applicationSupportDirectoryResolver,
        _temporaryDirectoryResolver = temporaryDirectoryResolver,
        _cacheDirectoryResolver = cacheDirectoryResolver;

  final DataResetDirectoryResolver _applicationSupportDirectoryResolver;
  final DataResetDirectoryResolver _temporaryDirectoryResolver;
  final DataResetDirectoryResolver _cacheDirectoryResolver;

  @override
  Future<DataResetFileSystemPreview> preview() async {
    final privatePhotos = await _scan(await _privatePhotosDirectory());
    final temporary = await _scan(await _temporaryDirectoryResolver());
    final cache = await _scan(await _cacheDirectoryResolver());
    return DataResetFileSystemPreview(
      privatePhotoCount: privatePhotos.fileCount,
      privatePhotoSizeBytes: privatePhotos.sizeBytes,
      temporaryEntryCount: temporary.entryCount,
      cacheEntryCount: cache.entryCount,
    );
  }

  @override
  Future<DataResetFileSystemResult> clear() async {
    var successfulItemCount = 0;
    final failures = <DataResetFailure>[];
    final clearedRoots = <String>{};

    final targets = <_DirectoryTarget>[
      _DirectoryTarget(
        stage: DataResetFailureStage.privatePhotos,
        label: 'imported_photos',
        resolve: _privatePhotosDirectory,
        requiredBaseName: 'imported_photos',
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
        final rootPath = _validatedRootPath(
          root,
          requiredBaseName: target.requiredBaseName,
        );
        if (!clearedRoots.add(rootPath)) continue;
        successfulItemCount += await _clearRoot(
          Directory(rootPath),
          rootPath: rootPath,
          target: target,
          failures: failures,
        );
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
    );
  }

  Future<Directory> _privatePhotosDirectory() async {
    final support = await _applicationSupportDirectoryResolver();
    final supportPath = _validatedRootPath(support);
    final supportType = await FileSystemEntity.type(
      supportPath,
      followLinks: false,
    );
    if (supportType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'Application Support root must be an existing directory',
        supportPath,
      );
    }

    final privatePhotosPath = _validatedRootPath(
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

  Future<_DirectorySnapshot> _scan(Directory? root) async {
    final rootPath = _validatedRootPath(root);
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
      _ensureWithinRoot(rootPath, entityPath);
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

  Future<int> _clearRoot(
    Directory root, {
    required String rootPath,
    required _DirectoryTarget target,
    required List<DataResetFailure> failures,
  }) async {
    final rootType = await FileSystemEntity.type(rootPath, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) return 0;
    if (rootType == FileSystemEntityType.link) {
      await Link(rootPath).delete();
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
        _ensureWithinRoot(rootPath, childPath);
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
          if (remaining) await Directory(childPath).delete();
        } else if (type == FileSystemEntityType.file) {
          await File(childPath).delete();
          successfulItemCount++;
        } else if (type == FileSystemEntityType.link) {
          await Link(childPath).delete();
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

  String _validatedRootPath(Directory? directory, {String? requiredBaseName}) {
    final rawPath = directory?.path;
    if (rawPath == null) {
      throw const FileSystemException(
        'Managed directory path cannot be null',
      );
    }
    if (rawPath.trim().isEmpty) {
      throw FileSystemException(
        'Managed directory path cannot be empty or whitespace',
        rawPath,
      );
    }
    if (!p.isAbsolute(rawPath)) {
      throw FileSystemException(
        'Managed directory path must be absolute',
        rawPath,
      );
    }
    if (p.split(rawPath).any((segment) => segment == '.' || segment == '..')) {
      throw FileSystemException(
        'Managed directory path cannot contain . or .. segments',
        rawPath,
      );
    }

    final rootPath = p.normalize(rawPath);
    final fileSystemRoot = p.normalize(p.rootPrefix(rootPath));
    if (p.equals(rootPath, fileSystemRoot)) {
      throw FileSystemException(
        'Refusing to clear a filesystem root',
        rootPath,
      );
    }
    if (requiredBaseName != null && p.basename(rootPath) != requiredBaseName) {
      throw FileSystemException(
        'Refusing to clear an unexpected managed directory',
        rootPath,
      );
    }
    return rootPath;
  }

  void _ensureWithinRoot(String rootPath, String candidatePath) {
    if (!p.isWithin(rootPath, candidatePath)) {
      throw FileSystemException(
        'Refusing to delete a path outside the managed directory',
        candidatePath,
      );
    }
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
