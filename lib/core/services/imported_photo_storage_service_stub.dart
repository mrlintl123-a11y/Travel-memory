/// Web-safe storage fallback. Web imports use their existing mock import page;
/// repository deletion therefore removes only the local record.
class ImportedPhotoCopy {
  const ImportedPhotoCopy({
    required this.path,
    required this.createdNewFile,
    this.contentHash,
    this.fileSize,
  });

  final String path;
  final bool createdNewFile;
  final String? contentHash;
  final int? fileSize;
}

class QuarantinedPhotoCopy {
  const QuarantinedPhotoCopy({this.quarantinePath = ''});

  final String quarantinePath;
}

class ImportedPhotoCollisionException implements Exception {
  const ImportedPhotoCollisionException(this.message, {required this.path});

  final String message;
  final String path;
}

class ImportedPhotoStorageService {
  const ImportedPhotoStorageService({
    Object? baseDirectoryResolver,
    Object? secureFiles,
    Object? managedOperations,
  });

  Future<String> importFilePath(
    String sourcePath, {
    String? preferredFileName,
  }) {
    throw UnsupportedError('Local photo storage is unavailable on Web.');
  }

  Future<String> importFile(
    Object source, {
    String? preferredFileName,
  }) {
    throw UnsupportedError('Local photo storage is unavailable on Web.');
  }

  Future<ImportedPhotoCopy> importFileWithResult(
    Object source, {
    String? preferredFileName,
  }) {
    throw UnsupportedError('Local photo storage is unavailable on Web.');
  }

  Future<String> contentHashForFile(Object file) {
    throw UnsupportedError('Local photo hashing is unavailable on Web.');
  }

  String contentHashForBytes(Object bytes) {
    throw UnsupportedError('Local photo hashing is unavailable on Web.');
  }

  Future<bool> isPrivateCopyPath(String path) async => false;

  Future<bool> hasCanonicalReference(
    String path,
    Iterable<String> referencedPaths,
  ) async =>
      false;

  Future<String?> canonicalIdentityKey(String path) async => null;

  Future<String> importBytes(
    Object bytes, {
    required String preferredFileName,
  }) {
    throw UnsupportedError('Local photo storage is unavailable on Web.');
  }

  Future<ImportedPhotoCopy> importBytesWithResult(
    Object bytes, {
    required String preferredFileName,
  }) {
    throw UnsupportedError('Local photo storage is unavailable on Web.');
  }

  Future<bool> deletePrivateCopyIfUnreferenced(
    String path, {
    required Iterable<String> referencedPaths,
  }) async {
    return false;
  }

  Future<QuarantinedPhotoCopy?> quarantineIfLastReference(
    String path, {
    required Iterable<String> remainingReferencedPaths,
    String? operationId,
  }) async =>
      null;

  Future<void> restoreQuarantinedCopy(QuarantinedPhotoCopy copy) async {}

  Future<void> discardQuarantinedCopy(QuarantinedPhotoCopy copy) async {}
}
