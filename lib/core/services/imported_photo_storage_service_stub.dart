/// Web-safe storage fallback. Web imports use their existing mock import page;
/// repository deletion therefore removes only the local record.
class ImportedPhotoStorageService {
  const ImportedPhotoStorageService({Object? baseDirectoryResolver});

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

  Future<String> contentHashForFile(Object file) {
    throw UnsupportedError('Local photo hashing is unavailable on Web.');
  }

  String contentHashForBytes(Object bytes) {
    throw UnsupportedError('Local photo hashing is unavailable on Web.');
  }

  Future<bool> isPrivateCopyPath(String path) async => false;

  Future<String> importBytes(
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
}
