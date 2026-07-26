import 'dart:io';

import 'package:path/path.dart' as p;

/// Shared lexical and filesystem safety rules for app-managed directories.
class ManagedPathSafety {
  ManagedPathSafety._();

  static String validatedRootPath(
    Directory? directory, {
    String? requiredBaseName,
  }) {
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
        'Refusing to use a filesystem root',
        rootPath,
      );
    }
    if (requiredBaseName != null && p.basename(rootPath) != requiredBaseName) {
      throw FileSystemException(
        'Refusing to use an unexpected managed directory',
        rootPath,
      );
    }
    return rootPath;
  }

  static void ensureWithinRoot(String rootPath, String candidatePath) {
    final normalizedRoot = p.normalize(rootPath);
    final normalizedCandidate = p.normalize(candidatePath);
    if (!p.isWithin(normalizedRoot, normalizedCandidate)) {
      throw FileSystemException(
        'Refusing to use a path outside the managed directory',
        candidatePath,
      );
    }
  }

  static Future<Directory> validateRealDirectory(
    Directory? directory, {
    String? requiredBaseName,
    bool createIfMissing = false,
    bool rejectLinksInTree = false,
  }) async {
    final rootPath = validatedRootPath(
      directory,
      requiredBaseName: requiredBaseName,
    );
    final type = await FileSystemEntity.type(rootPath, followLinks: false);
    if (type == FileSystemEntityType.notFound && createIfMissing) {
      await Directory(rootPath).create(recursive: true);
    } else if (type == FileSystemEntityType.link) {
      throw FileSystemException(
        'Managed directory cannot be a symbolic link',
        rootPath,
      );
    } else if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw FileSystemException(
        'Managed path is not a directory',
        rootPath,
      );
    }

    final result = Directory(rootPath);
    if (rejectLinksInTree && await result.exists()) {
      await for (final entity in result.list(
        recursive: true,
        followLinks: false,
      )) {
        ensureWithinRoot(rootPath, entity.path);
        final entityType = await FileSystemEntity.type(
          entity.path,
          followLinks: false,
        );
        if (entityType == FileSystemEntityType.link) {
          throw FileSystemException(
            'Symbolic links are not allowed in a managed directory',
            entity.path,
          );
        }
      }
    }
    return result;
  }

  static Future<Directory> validateDirectChildDirectory({
    required Directory applicationSupport,
    required Directory? child,
    required String requiredBaseName,
    bool createIfMissing = false,
    bool rejectLinksInTree = false,
  }) async {
    final support = await validateRealDirectory(applicationSupport);
    if (!await support.exists()) {
      throw FileSystemException(
        'Application Support root must be an existing directory',
        support.path,
      );
    }
    final childPath = validatedRootPath(
      child,
      requiredBaseName: requiredBaseName,
    );
    ensureWithinRoot(support.path, childPath);
    if (!p.equals(p.dirname(childPath), support.path)) {
      throw FileSystemException(
        '$requiredBaseName must be a direct child of Application Support',
        childPath,
      );
    }
    final validatedChild = await validateRealDirectory(
      Directory(childPath),
      requiredBaseName: requiredBaseName,
      createIfMissing: createIfMissing,
      rejectLinksInTree: rejectLinksInTree,
    );
    if (await validatedChild.exists()) {
      final canonicalSupport = await support.resolveSymbolicLinks();
      final canonicalChild = await validatedChild.resolveSymbolicLinks();
      if (!p.equals(p.dirname(canonicalChild), canonicalSupport) ||
          p.basename(canonicalChild) != requiredBaseName) {
        throw FileSystemException(
          '$requiredBaseName canonical path escaped Application Support',
          childPath,
        );
      }
    }
    return validatedChild;
  }

  static Future<File> validateManagedFile({
    required Directory root,
    required File? file,
  }) async {
    final rootPath = validatedRootPath(root);
    final rawPath = file?.path;
    if (rawPath == null || rawPath.trim().isEmpty) {
      throw FileSystemException(
        'Managed file path cannot be null, empty, or whitespace',
        rawPath,
      );
    }
    if (!p.isAbsolute(rawPath)) {
      throw FileSystemException(
        'Managed file path must be absolute',
        rawPath,
      );
    }
    if (p.split(rawPath).any((segment) => segment == '.' || segment == '..')) {
      throw FileSystemException(
        'Managed file path cannot contain . or .. segments',
        rawPath,
      );
    }
    final normalized = p.normalize(rawPath);
    ensureWithinRoot(rootPath, normalized);
    final type = await FileSystemEntity.type(normalized, followLinks: false);
    if (type == FileSystemEntityType.link) {
      throw FileSystemException(
        'Managed file cannot be a symbolic link',
        normalized,
      );
    }
    if (type == FileSystemEntityType.directory) {
      throw FileSystemException(
        'Managed photo path points to a directory',
        normalized,
      );
    }
    if (type != FileSystemEntityType.file) {
      throw FileSystemException(
        'Managed photo file does not exist',
        normalized,
      );
    }
    final canonicalRoot = await root.resolveSymbolicLinks();
    final canonicalFile = await File(normalized).resolveSymbolicLinks();
    ensureWithinRoot(canonicalRoot, canonicalFile);
    return File(canonicalFile);
  }
}
