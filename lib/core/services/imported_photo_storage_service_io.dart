import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'managed_path_safety.dart';
import 'managed_operation_lease_registry.dart';
import 'secure_managed_file.dart';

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
  const QuarantinedPhotoCopy({
    required this.originalPath,
    required this.quarantinePath,
    required this.originalIdentity,
    required this.operationDirectory,
    required this.lease,
  });

  final String originalPath;
  final String quarantinePath;
  final ManagedFileIdentity originalIdentity;
  final Directory operationDirectory;
  final ManagedOperationLease lease;
}

class ImportedPhotoCollisionException implements Exception {
  const ImportedPhotoCollisionException(this.message, {required this.path});

  final String message;
  final String path;

  @override
  String toString() => 'ImportedPhotoCollisionException: $message ($path)';
}

/// Owns the complete lifecycle of app-private imported photos.
class ImportedPhotoStorageService {
  const ImportedPhotoStorageService({
    Future<Directory> Function()? baseDirectoryResolver,
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
    ManagedOperationLeaseRegistry? managedOperations,
  })  : _baseDirectoryResolver = baseDirectoryResolver,
        _secureFiles = secureFiles,
        _managedOperations = managedOperations;

  final Future<Directory> Function()? _baseDirectoryResolver;
  final SecureManagedFileAccess _secureFiles;
  final ManagedOperationLeaseRegistry? _managedOperations;

  ManagedOperationLeaseRegistry get _leaseRegistry =>
      _managedOperations ?? ManagedOperationLeaseRegistry.process;

  Future<String> importFilePath(
    String sourcePath, {
    String? preferredFileName,
  }) =>
      importFile(File(sourcePath), preferredFileName: preferredFileName);

  Future<String> importFile(File source, {String? preferredFileName}) async =>
      (await importFileWithResult(
        source,
        preferredFileName: preferredFileName,
      ))
          .path;

  Future<ImportedPhotoCopy> importFileWithResult(
    File source, {
    String? preferredFileName,
  }) async {
    final expected = await _secureFiles.inspectExternal(source);
    if (expected.sizeBytes == 0) {
      throw const FileSystemException('Cannot import an empty photo file.');
    }
    final directory = await _photoDirectory(createIfMissing: true);
    final destination = _destinationFor(
      directory,
      preferredFileName ?? _fileName(source.path),
      expected.sha256Value,
    );
    final existing = await _reuseExistingIfValid(
      directory,
      destination,
      expectedHash: expected.sha256Value,
      expectedSize: expected.sizeBytes,
    );
    if (existing != null) return existing;

    final temporary = await _createTemporaryFile(destination);
    try {
      final copy = await _secureFiles.copyExternalToNewFile(
        source: source,
        destination: temporary,
      );
      if (copy.sourceIdentity.sha256Value != expected.sha256Value ||
          copy.sourceIdentity.sizeBytes != expected.sizeBytes ||
          !copy.sourceIdentity.sameVersion(expected)) {
        throw SecureManagedFileException(
          'Import source changed between validation and copy.',
          path: source.path,
        );
      }
      await _secureFiles.atomicMoveManaged(
        sourceRoot: directory,
        source: temporary,
        destinationRoot: directory,
        destination: destination,
      );
      final installed = await _secureFiles.inspectManaged(
        root: directory,
        file: destination,
      );
      _requireExpectedContent(
        installed,
        expectedHash: expected.sha256Value,
        expectedSize: expected.sizeBytes,
      );
      return ImportedPhotoCopy(
        path: installed.canonicalPath,
        createdNewFile: true,
        contentHash: installed.sha256Value,
        fileSize: installed.sizeBytes,
      );
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<String> contentHashForFile(File file) async =>
      (await _secureFiles.inspectExternal(file)).sha256Value;

  String contentHashForBytes(Uint8List bytes) =>
      sha256.convert(bytes).toString();

  Future<bool> isPrivateCopyPath(String path) async {
    if (path.trim().isEmpty || !p.isAbsolute(path)) return false;
    final normalized = p.normalize(File(path).absolute.path);
    if (await FileSystemEntity.type(normalized, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final directory = await _photoDirectory(createIfMissing: false);
    if (!await directory.exists()) return false;
    final lexicalRoot = p.normalize(directory.absolute.path);
    final canonicalRoot = p.normalize(await directory.resolveSymbolicLinks());
    return p.isWithin(lexicalRoot, normalized) ||
        p.isWithin(canonicalRoot, normalized);
  }

  Future<ManagedFileIdentity> privateFileIdentity(String path) async {
    final directory = await _photoDirectory(createIfMissing: false);
    return _secureFiles.inspectManaged(root: directory, file: File(path));
  }

  Future<String?> canonicalIdentityKey(String path) async {
    if (!await isPrivateCopyPath(path)) return null;
    return (await privateFileIdentity(path)).stableKey;
  }

  Future<bool> hasCanonicalReference(
    String path,
    Iterable<String> referencedPaths,
  ) async {
    if (!await isPrivateCopyPath(path)) return false;
    final identity = await privateFileIdentity(path);
    for (final candidate in referencedPaths) {
      if (!await isPrivateCopyPath(candidate)) continue;
      final candidateIdentity = await privateFileIdentity(candidate);
      if (candidateIdentity.samePhysicalFile(identity)) return true;
    }
    return false;
  }

  Future<String> importBytes(
    Uint8List bytes, {
    required String preferredFileName,
  }) async =>
      (await importBytesWithResult(
        bytes,
        preferredFileName: preferredFileName,
      ))
          .path;

  Future<ImportedPhotoCopy> importBytesWithResult(
    Uint8List bytes, {
    required String preferredFileName,
  }) async {
    if (bytes.isEmpty) {
      throw const FileSystemException('Cannot import an empty photo file.');
    }
    final directory = await _photoDirectory(createIfMissing: true);
    final contentHash = contentHashForBytes(bytes);
    final destination = _destinationFor(
      directory,
      preferredFileName,
      contentHash,
    );
    final existing = await _reuseExistingIfValid(
      directory,
      destination,
      expectedHash: contentHash,
      expectedSize: bytes.length,
    );
    if (existing != null) return existing;

    final temporary = await _createTemporaryFile(destination);
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      final staged = await _secureFiles.inspectManaged(
        root: directory,
        file: temporary,
      );
      _requireExpectedContent(
        staged,
        expectedHash: contentHash,
        expectedSize: bytes.length,
      );
      await _secureFiles.atomicMoveManaged(
        sourceRoot: directory,
        source: temporary,
        destinationRoot: directory,
        destination: destination,
      );
      final installed = await _secureFiles.inspectManaged(
        root: directory,
        file: destination,
      );
      _requireExpectedContent(
        installed,
        expectedHash: contentHash,
        expectedSize: bytes.length,
      );
      return ImportedPhotoCopy(
        path: installed.canonicalPath,
        createdNewFile: true,
        contentHash: contentHash,
        fileSize: bytes.length,
      );
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  /// Moves the final reference into an app-managed quarantine while the
  /// caller still owns the composite business-write scope.
  Future<QuarantinedPhotoCopy?> quarantineIfLastReference(
    String path, {
    required Iterable<String> remainingReferencedPaths,
    String? operationId,
  }) async {
    if (!await isPrivateCopyPath(path)) return null;
    final photoDirectory = await _photoDirectory(createIfMissing: false);
    final identity = await _secureFiles.inspectManaged(
      root: photoDirectory,
      file: File(path),
    );
    for (final candidate in remainingReferencedPaths) {
      if (!await isPrivateCopyPath(candidate)) continue;
      final candidateIdentity = await _secureFiles.inspectManaged(
        root: photoDirectory,
        file: File(candidate),
      );
      if (candidateIdentity.samePhysicalFile(identity)) return null;
    }

    final resolvedOperationId =
        ManagedOperationLeaseRegistry.validateOperationId(
      operationId ?? _randomId(),
    );
    final quarantineRoot = await quarantineDirectory(createIfMissing: true);
    final operationDirectory = Directory(
      p.join(quarantineRoot.path, resolvedOperationId),
    );
    final lease = _leaseRegistry.acquire(
      type: ManagedOperationType.photoDeleteQuarantine,
      operationId: resolvedOperationId,
      managedRoot: quarantineRoot.path,
      managedPath: operationDirectory.path,
    );
    final destination = File(
      p.join(
        operationDirectory.path,
        '${identity.device}-${identity.inode}-${p.basename(identity.canonicalPath)}',
      ),
    );
    try {
      if (await operationDirectory.exists()) {
        throw FileSystemException(
          'Photo quarantine operation directory already exists',
          operationDirectory.path,
        );
      }
      await operationDirectory.create();
      await _secureFiles.atomicMoveManaged(
        sourceRoot: photoDirectory,
        source: File(identity.canonicalPath),
        destinationRoot: quarantineRoot,
        destination: destination,
      );
      return QuarantinedPhotoCopy(
        originalPath: identity.canonicalPath,
        quarantinePath: destination.path,
        originalIdentity: identity,
        operationDirectory: operationDirectory,
        lease: lease,
      );
    } catch (_) {
      try {
        if (await operationDirectory.exists()) {
          await _deleteLeasedOperationDirectory(
            lease,
            operationDirectory,
            recursive: true,
          );
        }
      } finally {
        lease.release();
      }
      rethrow;
    }
  }

  Future<void> restoreQuarantinedCopy(QuarantinedPhotoCopy copy) async {
    try {
      final photoDirectory = await _photoDirectory(createIfMissing: false);
      final quarantineRoot = await quarantineDirectory(createIfMissing: false);
      final restored = await _secureFiles.atomicMoveManaged(
        sourceRoot: quarantineRoot,
        source: File(copy.quarantinePath),
        destinationRoot: photoDirectory,
        destination: File(copy.originalPath),
      );
      if (restored.sha256Value != copy.originalIdentity.sha256Value ||
          restored.sizeBytes != copy.originalIdentity.sizeBytes) {
        throw SecureManagedFileException(
          'Restored quarantine content does not match its original identity.',
          path: copy.originalPath,
        );
      }
      await _deleteEmptyOperationDirectory(copy);
    } finally {
      copy.lease.release();
    }
  }

  Future<void> discardQuarantinedCopy(QuarantinedPhotoCopy copy) async {
    try {
      final quarantineRoot = await quarantineDirectory(createIfMissing: false);
      final identity = await _secureFiles.inspectManaged(
        root: quarantineRoot,
        file: File(copy.quarantinePath),
      );
      if (identity.sha256Value != copy.originalIdentity.sha256Value ||
          identity.sizeBytes != copy.originalIdentity.sizeBytes) {
        throw SecureManagedFileException(
          'Quarantine file identity changed before cleanup.',
          path: copy.quarantinePath,
        );
      }
      await File(identity.canonicalPath).delete();
      await _deleteEmptyOperationDirectory(copy);
    } finally {
      copy.lease.release();
    }
  }

  Future<Directory> quarantineDirectory({required bool createIfMissing}) async {
    final base = await _applicationSupportDirectory();
    return ManagedPathSafety.validateDirectChildDirectory(
      applicationSupport: base,
      child: Directory(p.join(base.path, 'photo_delete_quarantine')),
      requiredBaseName: 'photo_delete_quarantine',
      createIfMissing: createIfMissing,
      rejectLinksInTree: true,
    );
  }

  Future<ImportedPhotoCopy?> _reuseExistingIfValid(
    Directory directory,
    File destination, {
    required String expectedHash,
    required int expectedSize,
  }) async {
    if (!await destination.exists()) return null;
    final identity = await _secureFiles.inspectManaged(
      root: directory,
      file: destination,
    );
    _requireExpectedContent(
      identity,
      expectedHash: expectedHash,
      expectedSize: expectedSize,
    );
    return ImportedPhotoCopy(
      path: identity.canonicalPath,
      createdNewFile: false,
      contentHash: identity.sha256Value,
      fileSize: identity.sizeBytes,
    );
  }

  void _requireExpectedContent(
    ManagedFileIdentity identity, {
    required String expectedHash,
    required int expectedSize,
  }) {
    if (identity.sha256Value != expectedHash ||
        identity.sizeBytes != expectedSize) {
      throw ImportedPhotoCollisionException(
        'Existing content-addressed private file has a hash or size mismatch.',
        path: identity.canonicalPath,
      );
    }
  }

  File _destinationFor(
    Directory directory,
    String preferredFileName,
    String contentHash,
  ) {
    final digest = contentHash.substring(0, 20);
    final extension = _extension(preferredFileName);
    final baseName = _safeBaseName(preferredFileName);
    final fileName = extension.isEmpty
        ? '$baseName-$digest'
        : '$baseName-$digest.$extension';
    return File(p.join(directory.path, fileName));
  }

  Future<Directory> _photoDirectory({required bool createIfMissing}) async {
    final base = await _applicationSupportDirectory();
    return ManagedPathSafety.validateDirectChildDirectory(
      applicationSupport: base,
      child: Directory(p.join(base.path, 'imported_photos')),
      requiredBaseName: 'imported_photos',
      createIfMissing: createIfMissing,
      rejectLinksInTree: true,
    );
  }

  Future<Directory> _applicationSupportDirectory() async {
    final resolver = _baseDirectoryResolver;
    final base = resolver != null
        ? await resolver()
        : await getApplicationSupportDirectory();
    return ManagedPathSafety.validateRealDirectory(base);
  }

  Future<File> _createTemporaryFile(File destination) async {
    final random = Random.secure();
    for (var attempt = 0; attempt < 20; attempt++) {
      final suffix = random.nextInt(0x7fffffff).toRadixString(16);
      final file = File('${destination.path}.$suffix.partial');
      if (!await file.exists()) return file;
    }
    throw FileSystemException(
      'Unable to allocate a private-photo temporary path',
      destination.path,
    );
  }

  Future<void> _deleteEmptyOperationDirectory(QuarantinedPhotoCopy copy) async {
    final directory = copy.operationDirectory;
    if (!await directory.exists()) return;
    if (await directory.list(followLinks: false).isEmpty) {
      await _deleteLeasedOperationDirectory(
        copy.lease,
        directory,
        recursive: false,
      );
    }
  }

  Future<void> _deleteLeasedOperationDirectory(
    ManagedOperationLease lease,
    Directory directory, {
    required bool recursive,
  }) async {
    final normalized = p.normalize(directory.absolute.path);
    if (!lease.isActive ||
        lease.type != ManagedOperationType.photoDeleteQuarantine ||
        lease.managedRoot != p.dirname(normalized) ||
        lease.managedPath != normalized ||
        lease.operationId != p.basename(normalized)) {
      throw SecureManagedFileException(
        'Refusing to clean a quarantine directory outside its active lease.',
        path: normalized,
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    await directory.delete(recursive: recursive);
  }

  String _randomId() {
    final random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-'
        '${random.nextInt(0x7fffffff).toRadixString(16)}';
  }

  static String _safeBaseName(String fileName) {
    final withoutExtension = _stripExtension(_fileName(fileName));
    final sanitized = withoutExtension
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safe = sanitized.isEmpty ? 'photo' : sanitized;
    return safe.length <= 48 ? safe : safe.substring(0, 48);
  }

  static String _extension(String path) {
    final name = _fileName(path).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1);
  }

  static String _stripExtension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) return fileName;
    return fileName.substring(0, dot);
  }

  static String _fileName(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }
}
