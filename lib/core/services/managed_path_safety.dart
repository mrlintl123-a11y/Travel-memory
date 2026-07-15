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
}
