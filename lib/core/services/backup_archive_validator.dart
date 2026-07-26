import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../constants/storage_keys.dart';
import 'backup_manifest.dart';
import 'migration_service.dart';
import 'secure_managed_file.dart';

enum BackupValidationFailureKind { invalid, cancelled, limit, crc, unsupported }

class BackupValidationException implements Exception {
  const BackupValidationException(
    this.message, {
    this.kind = BackupValidationFailureKind.invalid,
    this.entryName,
  });

  final String message;
  final BackupValidationFailureKind kind;
  final String? entryName;

  @override
  String toString() => 'BackupValidationException: $message';
}

abstract interface class BackupValidationCancellationToken {
  bool get isCancelled;
}

class BackupValidationProgress {
  const BackupValidationProgress({
    required this.processedBytes,
    required this.totalBytes,
    required this.processedEntries,
    required this.totalEntries,
  });

  final int processedBytes;
  final int totalBytes;
  final int processedEntries;
  final int totalEntries;
}

typedef BackupValidationProgressCallback = void Function(
  BackupValidationProgress progress,
);

class BackupValidationResult {
  const BackupValidationResult({
    required this.manifest,
    required this.dataDocuments,
    required this.privatePhotoFiles,
    required this.validatedSourceIdentity,
  });

  final BackupManifest manifest;
  final Map<String, Map<String, dynamic>> dataDocuments;
  final Map<String, int> privatePhotoFiles;
  final ValidatedManagedFileIdentity? validatedSourceIdentity;

  int get privatePhotoCount => privatePhotoFiles.length;

  int get privatePhotoSizeBytes =>
      privatePhotoFiles.values.fold(0, (total, size) => total + size);
}

/// Validates the portable, restore-facing contract of a Travel Mate backup.
class BackupArchiveValidator {
  const BackupArchiveValidator({
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
  }) : _secureFiles = secureFiles;

  final SecureManagedFileAccess _secureFiles;

  static const Map<String, String> requiredDataFiles = {
    'data/trips.json': StorageKeys.boxTrips,
    'data/footprints.json': StorageKeys.boxFootprints,
    'data/photos.json': StorageKeys.boxPhotos,
    'data/guides.json': StorageKeys.boxGuides,
    'data/settings.json': StorageKeys.boxSettings,
    'data/metadata.json': StorageKeys.boxMetadata,
  };

  Future<BackupValidationResult> validate(
    File file, {
    BackupValidationCancellationToken? cancellationToken,
    BackupValidationProgressCallback? onProgress,
  }) async {
    _throwIfCancelled(cancellationToken);
    if (!await file.exists()) {
      throw const BackupValidationException('Backup file does not exist.');
    }
    final initialSourceIdentity = await _identifySourceIfSupported(file);
    final archiveBytes = await file.length();
    if (archiveBytes <= 0 || archiveBytes > maxArchiveBytes) {
      throw BackupValidationException(
        'ZIP32 archive size is outside the supported release limit: '
        '$archiveBytes bytes.',
        kind: BackupValidationFailureKind.limit,
      );
    }
    try {
      await _preflightZip32(
        file,
        archiveBytes: archiveBytes,
        cancellationToken: cancellationToken,
      );
    } catch (error) {
      if (error is BackupValidationException) rethrow;
      throw BackupValidationException('Cannot preflight ZIP32 archive: $error');
    }

    final input = InputFileStream(file.path);
    late Archive archive;
    late ZipDecoder decoder;
    try {
      decoder = ZipDecoder();
      archive = decoder.decodeStream(input);
    } catch (error) {
      await input.close();
      throw BackupValidationException('Invalid ZIP container: $error');
    }

    final payloadDigests = <String, BackupEntryDigest>{};
    final dataBytes = <String, Uint8List>{};
    final privatePhotoFiles = <String, int>{};
    Uint8List? manifestBytes;
    var declaredTotalBytes = 0;
    try {
      final headers = decoder.directory.fileHeaders;
      if (headers.length > maxEntryCount) {
        throw const BackupValidationException(
          'Backup contains too many ZIP entries.',
          kind: BackupValidationFailureKind.limit,
        );
      }
      final archiveEntries = <String, ArchiveFile>{
        for (final entry in archive) entry.name: entry,
      };
      final rawNameSet = <String>{};
      var photoBytes = 0;
      for (final header in headers) {
        _throwIfCancelled(cancellationToken);
        final zipFile = header.file;
        final name = zipFile?.filename;
        if (name == null || name.isEmpty || !rawNameSet.add(name)) {
          throw BackupValidationException(
            'Duplicate archive path: $name',
          );
        }
        if (header.filename != name) {
          throw BackupValidationException(
            'ZIP local and central entry names differ: $name.',
            entryName: name,
          );
        }
        _validateArchivePath(name);
        if (name.contains('\ufffd')) {
          throw BackupValidationException(
            'Archive path is not valid UTF-8: $name',
          );
        }
        if (header.generalPurposeBitFlag & _encryptedFlag != 0 ||
            zipFile!.flags & _encryptedFlag != 0) {
          throw BackupValidationException(
            'Encrypted ZIP entries are unsupported: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (header.generalPurposeBitFlag & _utf8Flag == 0) {
          throw BackupValidationException(
            'ZIP entry name is not explicitly UTF-8: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (header.compressionMethod != ZipFile.zipCompressionStore ||
            zipFile.compressionMethod != CompressionType.none) {
          throw BackupValidationException(
            'Unsupported ZIP compression method for $name.',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (_containsZip64Extra(header.extraField) ||
            _containsZip64Extra(zipFile.extraField) ||
            header.versionNeededToExtract > 20) {
          throw BackupValidationException(
            'ZIP64 or unsupported ZIP version is not accepted: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        final size = header.uncompressedSize;
        final compressedSize = header.compressedSize;
        final localOffset = header.localHeaderOffset;
        if (size < 0 ||
            compressedSize < 0 ||
            size > _maxZip32Value ||
            compressedSize > _maxZip32Value ||
            localOffset >= _maxZip32Value) {
          throw BackupValidationException(
            'ZIP32 size or offset is invalid for $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        if (compressedSize != size) {
          throw BackupValidationException(
            'Stored ZIP entry has an invalid compression ratio: $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        final entry = archiveEntries[name];
        if (entry == null) {
          throw BackupValidationException('ZIP entry is unreadable: $name');
        }
        if (entry.isSymbolicLink) {
          throw BackupValidationException(
            'Symbolic links are not allowed: $name',
          );
        }
        if (entry.isDirectory) {
          if (name != 'data/' && name != 'photos/') {
            throw BackupValidationException(
              'Unexpected directory in backup: $name',
            );
          }
          continue;
        }
        final isManifest = name == BackupManifest.fileName;
        final isData = requiredDataFiles.containsKey(name);
        final isPhoto = name.startsWith('photos/');
        if (!isManifest && !isData && !isPhoto) {
          throw BackupValidationException('Unexpected file in backup: $name');
        }
        if (isManifest && size > maxManifestBytes ||
            isData && size > maxDataDocumentBytes ||
            isPhoto && size > maxPhotoEntryBytes) {
          throw BackupValidationException(
            'ZIP entry exceeds its release limit: $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        if (isPhoto) {
          photoBytes += size;
          if (photoBytes > maxPrivatePhotoBytes) {
            throw const BackupValidationException(
              'Private photo payload exceeds the release limit.',
              kind: BackupValidationFailureKind.limit,
            );
          }
        }
        declaredTotalBytes += size;
        if (declaredTotalBytes > maxUncompressedBytes) {
          throw const BackupValidationException(
            'Backup exceeds the maximum uncompressed size.',
            kind: BackupValidationFailureKind.limit,
          );
        }
        if (isPhoto && name == 'photos/') {
          throw const BackupValidationException(
            'Invalid private photo path: photos/.',
          );
        }
      }

      var processedBytes = 0;
      var processedEntries = 0;
      onProgress?.call(
        BackupValidationProgress(
          processedBytes: 0,
          totalBytes: declaredTotalBytes,
          processedEntries: 0,
          totalEntries: headers.length,
        ),
      );
      for (final header in headers) {
        _throwIfCancelled(cancellationToken);
        final zipFile = header.file!;
        final name = zipFile.filename;
        final entry = archiveEntries[name]!;
        if (entry.isDirectory) {
          if (header.crc32 != 0 || zipFile.crc32 != 0) {
            throw BackupValidationException(
              'ZIP CRC mismatch for $name.',
              kind: BackupValidationFailureKind.crc,
              entryName: name,
            );
          }
          processedEntries++;
          continue;
        }
        final isManifest = name == BackupManifest.fileName;
        final isData = requiredDataFiles.containsKey(name);
        final isPhoto = name.startsWith('photos/');
        final captureLimit = isManifest
            ? maxManifestBytes
            : isData
                ? maxDataDocumentBytes
                : null;
        final output = _DigestingOutputStream(
          captureBytes: isManifest || isData,
          maximumBytes: captureLimit ?? header.uncompressedSize,
          cancellationToken: cancellationToken,
          onBytes: (count) {
            processedBytes += count;
            onProgress?.call(
              BackupValidationProgress(
                processedBytes: processedBytes,
                totalBytes: declaredTotalBytes,
                processedEntries: processedEntries,
                totalEntries: headers.length,
              ),
            );
          },
        );
        try {
          final rawContent = entry.rawContent;
          if (rawContent == null) {
            throw BackupValidationException('ZIP entry is unreadable: $name');
          }
          await output.consume(rawContent.getStream(decompress: true));
          output.finish();
        } catch (error) {
          if (error is BackupValidationException) rethrow;
          throw BackupValidationException(
            'Cannot stream/read $name: $error',
          );
        }
        if (output.length != header.uncompressedSize) {
          throw BackupValidationException(
            'Entry size changed while reading $name.',
          );
        }
        if (output.crc32Value != header.crc32 ||
            output.crc32Value != zipFile.crc32) {
          throw BackupValidationException(
            'ZIP CRC mismatch for $name.',
            kind: BackupValidationFailureKind.crc,
            entryName: name,
          );
        }
        final bytes = output.capturedBytes;
        if (isManifest) {
          manifestBytes = bytes;
        } else {
          payloadDigests[name] = BackupEntryDigest(
            sizeBytes: output.length,
            sha256Value: output.digestValue,
          );
          if (isData) dataBytes[name] = bytes;
          if (isPhoto) privatePhotoFiles[name] = output.length;
        }
        processedEntries++;
        onProgress?.call(
          BackupValidationProgress(
            processedBytes: processedBytes,
            totalBytes: declaredTotalBytes,
            processedEntries: processedEntries,
            totalEntries: headers.length,
          ),
        );
      }
    } finally {
      for (final entry in archive) {
        await entry.close();
      }
      await input.close();
    }

    if (manifestBytes == null) {
      throw const BackupValidationException('manifest.json is missing.');
    }
    for (final path in requiredDataFiles.keys) {
      if (!dataBytes.containsKey(path)) {
        throw BackupValidationException('$path is missing.');
      }
    }

    final manifest = _decodeManifest(manifestBytes);
    _validateManifestVersions(manifest);

    final documents = <String, Map<String, dynamic>>{};
    for (final item in requiredDataFiles.entries) {
      final document = _decodeDataDocument(dataBytes[item.key]!, item.key);
      if (document['box'] != item.value) {
        throw BackupValidationException(
          '${item.key} declares the wrong Hive box.',
        );
      }
      documents[item.key] = document;
    }

    _validateCounts(manifest, documents);
    _validateMetadata(manifest, documents['data/metadata.json']!);
    _validatePortablePaths(documents, payloadDigests.keys.toSet());

    final calculated = BackupChecksum.computeFromDigests(
      manifest: manifest,
      payloadEntries: payloadDigests,
    );
    if (manifest.checksum != calculated) {
      throw const BackupValidationException('SHA-256 checksum mismatch.');
    }

    final validatedSourceIdentity = await _identifySourceIfSupported(file);
    if (initialSourceIdentity != null &&
        (validatedSourceIdentity == null ||
            !_sameValidatedSource(
              initialSourceIdentity,
              validatedSourceIdentity,
            ))) {
      throw const BackupValidationException(
        'Backup source identity changed during validation.',
      );
    }

    return BackupValidationResult(
      manifest: manifest,
      dataDocuments: Map.unmodifiable(documents),
      privatePhotoFiles: Map.unmodifiable(privatePhotoFiles),
      validatedSourceIdentity: validatedSourceIdentity,
    );
  }

  Future<ValidatedManagedFileIdentity?> _identifySourceIfSupported(
    File file,
  ) async {
    if (_secureFiles.capability !=
        SecureLocalFileCapability.macOsDescriptorSafe) {
      return null;
    }
    try {
      return await _secureFiles.identifyFileForCommit(file);
    } on SecureManagedFileException catch (error) {
      throw BackupValidationException(
        'Cannot establish validated backup source identity: $error',
      );
    }
  }

  bool _sameValidatedSource(
    ValidatedManagedFileIdentity first,
    ValidatedManagedFileIdentity second,
  ) =>
      first.canonicalParentPath == second.canonicalParentPath &&
      first.parentDevice == second.parentDevice &&
      first.parentInode == second.parentInode &&
      first.leafName == second.leafName &&
      first.file.sameVersion(second.file) &&
      first.file.linkCount == second.file.linkCount &&
      first.file.sha256Value == second.file.sha256Value;

  BackupManifest _decodeManifest(Uint8List bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map) throw const FormatException('Expected an object.');
      return BackupManifest.fromJson(Map<String, dynamic>.from(json));
    } catch (error) {
      throw BackupValidationException('Invalid manifest.json: $error');
    }
  }

  Map<String, dynamic> _decodeDataDocument(Uint8List bytes, String path) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map) throw const FormatException('Expected an object.');
      final document = Map<String, dynamic>.from(json);
      if (document['entries'] is! List) {
        throw const FormatException('entries must be an array.');
      }
      for (final entry in document['entries'] as List) {
        if (entry is! Map ||
            !entry.containsKey('key') ||
            !entry.containsKey('value')) {
          throw const FormatException('Every entry needs key and value.');
        }
      }
      return document;
    } catch (error) {
      throw BackupValidationException('Invalid $path: $error');
    }
  }

  void _validateManifestVersions(BackupManifest manifest) {
    if (manifest.backupFormatVersion !=
        MigrationService.currentBackupFormatVersion) {
      throw BackupValidationException(
        'Unsupported backup format ${manifest.backupFormatVersion}.',
      );
    }
    if (manifest.dataSchemaVersion < 0 ||
        manifest.dataSchemaVersion >
            MigrationService.currentDataSchemaVersion) {
      throw BackupValidationException(
        'Unsupported data schema ${manifest.dataSchemaVersion}.',
      );
    }
    if (manifest.tripCount < 0 ||
        manifest.footprintCount < 0 ||
        manifest.photoCount < 0) {
      throw const BackupValidationException(
        'Manifest record counts cannot be negative.',
      );
    }
  }

  void _validateCounts(
    BackupManifest manifest,
    Map<String, Map<String, dynamic>> documents,
  ) {
    final actualTrips =
        (documents['data/trips.json']!['entries'] as List).length;
    final actualFootprints =
        (documents['data/footprints.json']!['entries'] as List).length;
    final actualPhotos =
        (documents['data/photos.json']!['entries'] as List).length;
    if (manifest.tripCount != actualTrips ||
        manifest.footprintCount != actualFootprints ||
        manifest.photoCount != actualPhotos) {
      throw const BackupValidationException(
        'Manifest record counts do not match data files.',
      );
    }
  }

  void _validateMetadata(
    BackupManifest manifest,
    Map<String, dynamic> metadataDocument,
  ) {
    final schemaVersion = _valueForStringKey(
      metadataDocument,
      StorageKeys.metadataDataSchemaVersion,
    );
    final backupFormatVersion = _valueForStringKey(
      metadataDocument,
      StorageKeys.metadataBackupFormatVersion,
    );
    if (schemaVersion != manifest.dataSchemaVersion ||
        backupFormatVersion != manifest.backupFormatVersion) {
      throw const BackupValidationException(
        'metadata.json versions do not match manifest.json.',
      );
    }
  }

  Object? _valueForStringKey(Map<String, dynamic> document, String key) {
    for (final raw in document['entries'] as List) {
      final entry = Map<String, dynamic>.from(raw as Map);
      if (entry['key'] == key) return entry['value'];
    }
    return null;
  }

  void _validatePortablePaths(
    Map<String, Map<String, dynamic>> documents,
    Set<String> payloadPaths,
  ) {
    for (final document in documents.values) {
      _visitPathFields(document, (field, value) {
        if (_isAbsoluteFilePath(value) || _windowsDrivePath.hasMatch(value)) {
          throw BackupValidationException(
            'Absolute path found in portable data field $field.',
          );
        }
        final uri = Uri.tryParse(value);
        if (uri?.scheme == 'file') {
          throw BackupValidationException(
            'File URI found in portable data field $field.',
          );
        }
        if (uri?.hasScheme == true) return;
        _validatePortableRelativePath(field, value);
        if (value.startsWith('photos/') && !payloadPaths.contains(value)) {
          throw BackupValidationException(
            'Portable data references a missing private file: $value',
          );
        }
      });
    }
  }

  void _validatePortableRelativePath(String field, String value) {
    if (value.contains('\\')) {
      throw BackupValidationException(
        'Unsafe path found in portable data field $field.',
      );
    }
    final segments = value.split('/');
    if (segments.any((segment) => segment == '..' || segment == '.')) {
      throw BackupValidationException(
        'Unsafe path found in portable data field $field.',
      );
    }
  }

  void _visitPathFields(
    Object? value,
    void Function(String field, String value) visitor, {
    String? field,
  }) {
    if (value is Map) {
      for (final item in value.entries) {
        final nextField = item.key is String ? item.key as String : null;
        _visitPathFields(item.value, visitor, field: nextField);
      }
      return;
    }
    if (value is List) {
      for (final item in value) {
        _visitPathFields(item, visitor, field: field);
      }
      return;
    }
    if (value is String &&
        field != null &&
        _portablePathFields.contains(field)) {
      visitor(field, value);
    }
  }

  void _validateArchivePath(String value) {
    if (value.isEmpty ||
        value.contains('\u0000') ||
        value.startsWith('/') ||
        value.startsWith('\\') ||
        value.contains('\\') ||
        _windowsDrivePath.hasMatch(value) ||
        p.windows.isAbsolute(value)) {
      throw BackupValidationException('Unsafe archive path: $value');
    }
    final segments = value.split('/');
    final pathSegments =
        value.endsWith('/') ? segments.take(segments.length - 1) : segments;
    if (pathSegments.isEmpty ||
        pathSegments.any(
          (segment) => segment.isEmpty || segment == '..' || segment == '.',
        )) {
      throw BackupValidationException('Unsafe archive path: $value');
    }
  }

  bool _isAbsoluteFilePath(String value) =>
      p.isAbsolute(value) || p.windows.isAbsolute(value);

  void _throwIfCancelled(
    BackupValidationCancellationToken? cancellationToken,
  ) {
    if (cancellationToken?.isCancelled ?? false) {
      throw const BackupValidationException(
        'Backup archive validation was cancelled.',
        kind: BackupValidationFailureKind.cancelled,
      );
    }
  }

  bool _containsZip64Extra(List<int>? bytes) {
    if (bytes == null || bytes.isEmpty) return false;
    var offset = 0;
    while (offset + 4 <= bytes.length) {
      final id = bytes[offset] | bytes[offset + 1] << 8;
      final size = bytes[offset + 2] | bytes[offset + 3] << 8;
      if (id == 1) return true;
      offset += 4 + size;
      if (offset > bytes.length) return true;
    }
    return offset != bytes.length;
  }

  /// Reads only the EOCD, central directory, and fixed local headers before
  /// archive decoding. This makes ZIP32 offset/size failures explicit without
  /// asking the third-party decoder to seek to an attacker-declared offset.
  Future<void> _preflightZip32(
    File file, {
    required int archiveBytes,
    required BackupValidationCancellationToken? cancellationToken,
  }) async {
    final handle = await file.open();
    try {
      final tailLength = archiveBytes < _maxEocdSearchBytes
          ? archiveBytes
          : _maxEocdSearchBytes;
      await handle.setPosition(archiveBytes - tailLength);
      final tail = await _readExact(handle, tailLength, 'ZIP trailer');
      var eocdInTail = -1;
      for (var offset = tail.length - _eocdFixedBytes; offset >= 0; offset--) {
        if (_readUint32(tail, offset) != _eocdSignature) continue;
        final commentLength = _readUint16(tail, offset + 20);
        if (offset + _eocdFixedBytes + commentLength == tail.length) {
          eocdInTail = offset;
          break;
        }
      }
      if (eocdInTail < 0) {
        throw const BackupValidationException(
          'ZIP32 end-of-central-directory record is missing or truncated.',
          kind: BackupValidationFailureKind.limit,
        );
      }
      final eocdOffset = archiveBytes - tailLength + eocdInTail;
      final disk = _readUint16(tail, eocdInTail + 4);
      final centralDisk = _readUint16(tail, eocdInTail + 6);
      final diskEntries = _readUint16(tail, eocdInTail + 8);
      final totalEntries = _readUint16(tail, eocdInTail + 10);
      final centralSize = _readUint32(tail, eocdInTail + 12);
      final centralOffset = _readUint32(tail, eocdInTail + 16);
      if (disk != 0 || centralDisk != 0 || diskEntries != totalEntries) {
        throw const BackupValidationException(
          'Multi-disk ZIP archives are unsupported.',
          kind: BackupValidationFailureKind.unsupported,
        );
      }
      if (totalEntries == 0xffff ||
          centralSize == _maxZip32Value ||
          centralOffset == _maxZip32Value) {
        throw const BackupValidationException(
          'ZIP64 entry/offset markers are unsupported.',
          kind: BackupValidationFailureKind.limit,
        );
      }
      if (totalEntries > maxEntryCount ||
          centralSize > maxCentralDirectoryBytes ||
          centralOffset < 0 ||
          centralOffset + centralSize != eocdOffset) {
        throw const BackupValidationException(
          'ZIP32 central-directory bounds exceed the release limit.',
          kind: BackupValidationFailureKind.limit,
        );
      }

      await handle.setPosition(centralOffset);
      final names = <String>{};
      final entryExtents = <({String name, int start, int end})>[];
      var parsedCentralBytes = 0;
      var declaredTotalBytes = 0;
      var declaredPhotoBytes = 0;
      for (var index = 0; index < totalEntries; index++) {
        _throwIfCancelled(cancellationToken);
        final fixed = await _readExact(
          handle,
          _centralHeaderBytes,
          'ZIP central header #$index',
        );
        parsedCentralBytes += fixed.length;
        if (_readUint32(fixed, 0) != _centralHeaderSignature) {
          throw const BackupValidationException(
            'ZIP central-directory signature is invalid.',
          );
        }
        final versionMadeBy = _readUint16(fixed, 4);
        final versionNeeded = _readUint16(fixed, 6);
        final flags = _readUint16(fixed, 8);
        final method = _readUint16(fixed, 10);
        final crc = _readUint32(fixed, 16);
        final compressedSize = _readUint32(fixed, 20);
        final uncompressedSize = _readUint32(fixed, 24);
        final nameLength = _readUint16(fixed, 28);
        final extraLength = _readUint16(fixed, 30);
        final commentLength = _readUint16(fixed, 32);
        final externalAttributes = _readUint32(fixed, 38);
        final localOffset = _readUint32(fixed, 42);
        final variableLength = nameLength + extraLength + commentLength;
        if (parsedCentralBytes + variableLength > centralSize) {
          throw const BackupValidationException(
            'ZIP central-directory entry is truncated.',
          );
        }
        final variable = await _readExact(
          handle,
          variableLength,
          'ZIP central entry #$index',
        );
        parsedCentralBytes += variableLength;
        final nameBytes = variable.sublist(0, nameLength);
        late final String name;
        try {
          name = utf8.decode(nameBytes, allowMalformed: false);
        } catch (_) {
          throw const BackupValidationException(
            'ZIP entry name is not valid UTF-8.',
            kind: BackupValidationFailureKind.unsupported,
          );
        }
        if (!names.add(name)) {
          throw BackupValidationException('Duplicate archive path: $name');
        }
        _validateArchivePath(name);
        if (flags & _encryptedFlag != 0) {
          throw BackupValidationException(
            'Encrypted ZIP entries are unsupported: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (flags & _utf8Flag == 0) {
          throw BackupValidationException(
            'ZIP entry name is not explicitly UTF-8: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (method != ZipFile.zipCompressionStore) {
          throw BackupValidationException(
            'Unsupported ZIP compression method for $name.',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        final extra = variable.sublist(nameLength, nameLength + extraLength);
        if (versionNeeded > 20 ||
            _containsZip64Extra(extra) ||
            compressedSize == _maxZip32Value ||
            uncompressedSize == _maxZip32Value ||
            localOffset == _maxZip32Value) {
          throw BackupValidationException(
            'ZIP64 or unsupported ZIP version is not accepted: $name',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        if (compressedSize != uncompressedSize ||
            localOffset + _localHeaderBytes > centralOffset) {
          throw BackupValidationException(
            'ZIP32 size or offset is invalid for $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        final unixFileType = externalAttributes >> 16 & 0xf000;
        if (versionMadeBy >> 8 == 3 && unixFileType == 0xa000) {
          throw BackupValidationException(
            'Symbolic links are not allowed: $name',
            entryName: name,
          );
        }
        final isDirectory = name.endsWith('/');
        final isManifest = name == BackupManifest.fileName;
        final isData = requiredDataFiles.containsKey(name);
        final isPhoto = name.startsWith('photos/') && !isDirectory;
        if (!isDirectory && !isManifest && !isData && !isPhoto) {
          throw BackupValidationException('Unexpected file in backup: $name');
        }
        if ((isManifest && uncompressedSize > maxManifestBytes) ||
            (isData && uncompressedSize > maxDataDocumentBytes) ||
            (isPhoto && uncompressedSize > maxPhotoEntryBytes)) {
          throw BackupValidationException(
            'ZIP entry exceeds its release limit: $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        declaredTotalBytes += uncompressedSize;
        if (isPhoto) declaredPhotoBytes += uncompressedSize;
        if (declaredTotalBytes > maxUncompressedBytes ||
            declaredPhotoBytes > maxPrivatePhotoBytes) {
          throw const BackupValidationException(
            'Backup uncompressed payload exceeds the release limit.',
            kind: BackupValidationFailureKind.limit,
          );
        }

        final returnPosition = centralOffset + parsedCentralBytes;
        await handle.setPosition(localOffset);
        final local = await _readExact(
          handle,
          _localHeaderBytes,
          'ZIP local header for $name',
        );
        if (_readUint32(local, 0) != _localHeaderSignature) {
          throw BackupValidationException(
            'ZIP local-header signature is invalid for $name.',
            entryName: name,
          );
        }
        final localFlags = _readUint16(local, 6);
        final localMethod = _readUint16(local, 8);
        final localCrc = _readUint32(local, 14);
        final localCompressedSize = _readUint32(local, 18);
        final localUncompressedSize = _readUint32(local, 22);
        final localNameLength = _readUint16(local, 26);
        final localExtraLength = _readUint16(local, 28);
        final localNameBytes = await _readExact(
          handle,
          localNameLength,
          'ZIP local name for $name',
        );
        final localExtra = await _readExact(
          handle,
          localExtraLength,
          'ZIP local extra field for $name',
        );
        late final String localName;
        try {
          localName = utf8.decode(localNameBytes, allowMalformed: false);
        } catch (_) {
          throw BackupValidationException(
            'ZIP local entry name is not valid UTF-8: $name',
            kind: BackupValidationFailureKind.unsupported,
            entryName: name,
          );
        }
        if (localName != name || localFlags != flags || localMethod != method) {
          throw BackupValidationException(
            'ZIP local and central headers differ for $name.',
            entryName: name,
          );
        }
        final usesDescriptor = flags & _dataDescriptorFlag != 0;
        if (_containsZip64Extra(localExtra) ||
            localCompressedSize == _maxZip32Value ||
            localUncompressedSize == _maxZip32Value) {
          throw BackupValidationException(
            'ZIP64 local header/descriptor markers are unsupported: $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        if (usesDescriptor) {
          if (localCrc != 0 && localCrc != crc) {
            throw _descriptorMismatch(
              name,
              'local header CRC',
              crc,
              localCrc,
              kind: BackupValidationFailureKind.crc,
            );
          }
          if (localCompressedSize != 0 &&
              localCompressedSize != compressedSize) {
            throw _descriptorMismatch(
              name,
              'local header compressed size',
              compressedSize,
              localCompressedSize,
            );
          }
          if (localUncompressedSize != 0 &&
              localUncompressedSize != uncompressedSize) {
            throw _descriptorMismatch(
              name,
              'local header uncompressed size',
              uncompressedSize,
              localUncompressedSize,
            );
          }
        } else if (localCrc != crc ||
            localCompressedSize != compressedSize ||
            localUncompressedSize != uncompressedSize) {
          throw BackupValidationException(
            'ZIP local and central CRC/size differ for $name.',
            kind: BackupValidationFailureKind.crc,
            entryName: name,
          );
        }
        final dataOffset = localOffset +
            _localHeaderBytes +
            localNameLength +
            localExtraLength;
        if (dataOffset + compressedSize > centralOffset) {
          throw BackupValidationException(
            'ZIP entry data exceeds ZIP32 bounds: $name.',
            kind: BackupValidationFailureKind.limit,
            entryName: name,
          );
        }
        var entryEnd = dataOffset + compressedSize;
        if (usesDescriptor) {
          if (entryEnd + 12 > centralOffset) {
            throw BackupValidationException(
              'ZIP data descriptor is truncated for $name.',
              entryName: name,
            );
          }
          await handle.setPosition(entryEnd);
          final descriptorPrefix = await _readExact(
            handle,
            4,
            'ZIP data descriptor for $name',
          );
          final hasSignature =
              _readUint32(descriptorPrefix, 0) == _dataDescriptorSignature;
          if (entryEnd + (hasSignature ? 16 : 12) > centralOffset) {
            throw BackupValidationException(
              'ZIP data descriptor is truncated for $name.',
              entryName: name,
            );
          }
          final descriptorTail = await _readExact(
            handle,
            hasSignature ? 12 : 8,
            'ZIP data descriptor for $name',
          );
          final descriptor = hasSignature
              ? <int>[...descriptorPrefix, ...descriptorTail]
              : <int>[...descriptorPrefix, ...descriptorTail];
          final valueOffset = hasSignature ? 4 : 0;
          final descriptorCrc = _readUint32(descriptor, valueOffset);
          final descriptorCompressed = _readUint32(descriptor, valueOffset + 4);
          final descriptorUncompressed =
              _readUint32(descriptor, valueOffset + 8);
          if (descriptorCompressed == _maxZip32Value ||
              descriptorUncompressed == _maxZip32Value) {
            throw BackupValidationException(
              'ZIP64 data descriptor markers are unsupported: $name.',
              kind: BackupValidationFailureKind.limit,
              entryName: name,
            );
          }
          if (descriptorCrc != crc) {
            throw _descriptorMismatch(
              name,
              'descriptor CRC',
              crc,
              descriptorCrc,
              kind: BackupValidationFailureKind.crc,
            );
          }
          if (descriptorCompressed != compressedSize) {
            throw _descriptorMismatch(
              name,
              'descriptor compressed size',
              compressedSize,
              descriptorCompressed,
            );
          }
          if (descriptorUncompressed != uncompressedSize) {
            throw _descriptorMismatch(
              name,
              'descriptor uncompressed size',
              uncompressedSize,
              descriptorUncompressed,
            );
          }
          if (descriptorCompressed != descriptorUncompressed) {
            throw _descriptorMismatch(
              name,
              'stored descriptor uncompressed size',
              descriptorCompressed,
              descriptorUncompressed,
            );
          }
          entryEnd += hasSignature ? 16 : 12;
          if (entryEnd > centralOffset) {
            throw BackupValidationException(
              'ZIP data descriptor is truncated for $name.',
              entryName: name,
            );
          }
        }
        entryExtents.add((name: name, start: localOffset, end: entryEnd));
        await handle.setPosition(returnPosition);
      }
      if (parsedCentralBytes != centralSize) {
        throw const BackupValidationException(
          'ZIP central-directory size is inconsistent.',
        );
      }
      entryExtents.sort((a, b) => a.start.compareTo(b.start));
      for (var index = 0; index < entryExtents.length; index++) {
        final entry = entryExtents[index];
        final expectedEnd = index + 1 < entryExtents.length
            ? entryExtents[index + 1].start
            : centralOffset;
        if (entry.end != expectedEnd) {
          throw BackupValidationException(
            'ZIP entry ${entry.name} has unexpected bytes after its '
            'payload/data descriptor: expected next offset $expectedEnd, '
            'actual ${entry.end}.',
            entryName: entry.name,
          );
        }
      }
    } finally {
      await handle.close();
    }
  }

  Future<Uint8List> _readExact(
    RandomAccessFile handle,
    int length,
    String label,
  ) async {
    final bytes = BytesBuilder(copy: false);
    while (bytes.length < length) {
      final chunk = await handle.read(length - bytes.length);
      if (chunk.isEmpty) {
        throw BackupValidationException('$label is truncated.');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  int _readUint16(List<int> bytes, int offset) =>
      bytes[offset] | bytes[offset + 1] << 8;

  int _readUint32(List<int> bytes, int offset) =>
      bytes[offset] |
      bytes[offset + 1] << 8 |
      bytes[offset + 2] << 16 |
      bytes[offset + 3] << 24;

  BackupValidationException _descriptorMismatch(
    String entryName,
    String field,
    int expected,
    int actual, {
    BackupValidationFailureKind kind = BackupValidationFailureKind.invalid,
  }) =>
      BackupValidationException(
        'ZIP $field mismatch for $entryName: expected $expected, '
        'actual $actual.',
        kind: kind,
        entryName: entryName,
      );

  static const Set<String> _portablePathFields = {
    'path',
    'sourcePath',
    'cover',
    'offlinePackPath',
  };

  static final RegExp _windowsDrivePath = RegExp(r'^[a-zA-Z]:');

  static const int _utf8Flag = 0x0800;
  static const int _encryptedFlag = 0x0001;
  static const int _dataDescriptorFlag = 0x0008;
  static const int _dataDescriptorSignature = 0x08074b50;
  static const int _localHeaderSignature = 0x04034b50;
  static const int _centralHeaderSignature = 0x02014b50;
  static const int _eocdSignature = 0x06054b50;
  static const int _localHeaderBytes = 30;
  static const int _centralHeaderBytes = 46;
  static const int _eocdFixedBytes = 22;
  static const int _maxEocdSearchBytes = 65557;
  static const int _maxZip32Value = 0xffffffff;
  static const int maxEntryCount = 50000;
  static const int maxCentralDirectoryBytes = 64 * 1024 * 1024;
  static const int maxManifestBytes = 1024 * 1024;
  static const int maxDataDocumentBytes = 64 * 1024 * 1024;
  static const int maxPhotoEntryBytes = 2 * 1024 * 1024 * 1024;
  static const int maxPrivatePhotoBytes = 3 * 1024 * 1024 * 1024;
  static const int maxUncompressedBytes = 0xffffffff;
  static const int maxArchiveBytes = 0xffffffff;
}

class BackupEntryDigest {
  const BackupEntryDigest({
    required this.sizeBytes,
    required this.sha256Value,
  });

  final int sizeBytes;
  final String sha256Value;
}

/// A SHA-256 tree digest over canonical manifest fields and all payload bytes.
class BackupChecksum {
  BackupChecksum._();

  static String compute({
    required BackupManifest manifest,
    required Map<String, List<int>> payloadEntries,
  }) {
    return computeFromDigests(
      manifest: manifest,
      payloadEntries: {
        for (final entry in payloadEntries.entries)
          entry.key: BackupEntryDigest(
            sizeBytes: entry.value.length,
            sha256Value: sha256.convert(entry.value).toString(),
          ),
      },
    );
  }

  static String computeFromDigests({
    required BackupManifest manifest,
    required Map<String, BackupEntryDigest> payloadEntries,
  }) {
    final manifestBytes = utf8.encode(
      jsonEncode(manifest.toJson(includeChecksum: false)),
    );
    final entries = <String, BackupEntryDigest>{
      BackupManifest.fileName: BackupEntryDigest(
        sizeBytes: manifestBytes.length,
        sha256Value: sha256.convert(manifestBytes).toString(),
      ),
      ...payloadEntries,
    };
    final paths = entries.keys.toList()..sort();
    final index = StringBuffer();
    for (final path in paths) {
      final entry = entries[path]!;
      index
        ..write(path)
        ..write('\u0000')
        ..write(entry.sizeBytes)
        ..write('\u0000')
        ..write(entry.sha256Value)
        ..write('\n');
    }
    return 'sha256:${sha256.convert(utf8.encode(index.toString()))}';
  }
}

class _DigestingOutputStream extends OutputStream {
  _DigestingOutputStream({
    required this.captureBytes,
    required this.maximumBytes,
    required this.cancellationToken,
    required this.onBytes,
  }) : super(byteOrder: ByteOrder.littleEndian) {
    _hashSink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (values) => _digest = values.single,
      ),
    );
  }

  final bool captureBytes;
  final int maximumBytes;
  final BackupValidationCancellationToken? cancellationToken;
  final void Function(int bytes)? onBytes;
  final BytesBuilder _captured = BytesBuilder(copy: false);
  late final ByteConversionSink _hashSink;
  Digest? _digest;
  int _length = 0;
  int _crc32 = 0;
  bool _finished = false;

  @override
  int get length => _length;

  String get digestValue {
    if (!_finished || _digest == null) {
      throw StateError('Streaming digest is not finished.');
    }
    return _digest.toString();
  }

  int get crc32Value => _crc32;

  Uint8List get capturedBytes =>
      captureBytes ? _captured.takeBytes() : Uint8List(0);

  void finish() {
    if (_finished) return;
    _finished = true;
    _hashSink.close();
  }

  @override
  void clear() => throw UnsupportedError('Digest stream cannot be cleared.');

  @override
  void flush() {}

  @override
  void writeByte(int value) => writeBytes([value]);

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (count < 0 || count > bytes.length) {
      throw RangeError.range(count, 0, bytes.length);
    }
    if (_length + count > maximumBytes) {
      throw const BackupValidationException(
        'Decompressed entry exceeded its declared or configured size.',
      );
    }
    final chunk = count == bytes.length ? bytes : bytes.sublist(0, count);
    _hashSink.add(chunk);
    _crc32 = getCrc32(chunk, _crc32);
    if (captureBytes) _captured.add(chunk);
    _length += count;
    onBytes?.call(count);
  }

  Future<void> consume(InputStream stream) async {
    const chunkSize = 1024 * 1024;
    while (!stream.isEOS) {
      if (cancellationToken?.isCancelled ?? false) {
        throw const BackupValidationException(
          'Backup archive validation was cancelled.',
          kind: BackupValidationFailureKind.cancelled,
        );
      }
      final count = stream.length < chunkSize ? stream.length : chunkSize;
      if (count <= 0) break;
      writeBytes(stream.readBytes(count).toUint8List());
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  void writeStream(InputStream stream) {
    const chunkSize = 1024 * 1024;
    while (!stream.isEOS) {
      final count = stream.length < chunkSize ? stream.length : chunkSize;
      if (count <= 0) break;
      writeBytes(stream.readBytes(count).toUint8List());
    }
  }

  @override
  Uint8List subset(int start, [int? end]) {
    if (!captureBytes) {
      throw UnsupportedError('Bytes are not captured for this entry.');
    }
    final bytes = _captured.toBytes();
    return Uint8List.sublistView(bytes, start, end);
  }
}
