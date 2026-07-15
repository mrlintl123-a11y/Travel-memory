import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../constants/storage_keys.dart';
import 'backup_manifest.dart';
import 'migration_service.dart';

class BackupValidationException implements Exception {
  const BackupValidationException(this.message);

  final String message;

  @override
  String toString() => 'BackupValidationException: $message';
}

class BackupValidationResult {
  const BackupValidationResult({
    required this.manifest,
    required this.dataDocuments,
    required this.privatePhotoFiles,
  });

  final BackupManifest manifest;
  final Map<String, Map<String, dynamic>> dataDocuments;
  final Map<String, int> privatePhotoFiles;

  int get privatePhotoCount => privatePhotoFiles.length;

  int get privatePhotoSizeBytes =>
      privatePhotoFiles.values.fold(0, (total, size) => total + size);
}

/// Validates the portable, restore-facing contract of a Travel Mate backup.
class BackupArchiveValidator {
  const BackupArchiveValidator();

  static const Map<String, String> requiredDataFiles = {
    'data/trips.json': StorageKeys.boxTrips,
    'data/footprints.json': StorageKeys.boxFootprints,
    'data/photos.json': StorageKeys.boxPhotos,
    'data/guides.json': StorageKeys.boxGuides,
    'data/settings.json': StorageKeys.boxSettings,
    'data/metadata.json': StorageKeys.boxMetadata,
  };

  Future<BackupValidationResult> validate(File file) async {
    if (!await file.exists()) {
      throw const BackupValidationException('Backup file does not exist.');
    }

    late Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(
        await file.readAsBytes(),
        verify: true,
      );
    } catch (error) {
      throw BackupValidationException('Invalid ZIP container: $error');
    }

    final payloadEntries = <String, Uint8List>{};
    final archivePaths = <String>{};
    final privatePhotoFiles = <String, int>{};
    Uint8List? manifestBytes;

    for (final entry in archive) {
      _validateArchivePath(entry.name);
      if (!archivePaths.add(entry.name)) {
        throw BackupValidationException(
          'Duplicate archive path: ${entry.name}',
        );
      }
      if (entry.isSymbolicLink) {
        throw BackupValidationException(
          'Symbolic links are not allowed: ${entry.name}',
        );
      }
      if (entry.isDirectory) {
        if (entry.name != 'data/' && entry.name != 'photos/') {
          throw BackupValidationException(
            'Unexpected directory in backup: ${entry.name}',
          );
        }
        continue;
      }

      final bytes = entry.readBytes();
      if (bytes == null) {
        throw BackupValidationException('Cannot read ${entry.name}.');
      }
      if (entry.name == BackupManifest.fileName) {
        manifestBytes = bytes;
        continue;
      }
      if (!requiredDataFiles.containsKey(entry.name) &&
          !entry.name.startsWith('photos/')) {
        throw BackupValidationException(
          'Unexpected file in backup: ${entry.name}',
        );
      }
      if (entry.name.startsWith('photos/')) {
        if (entry.name == 'photos/') {
          throw const BackupValidationException(
            'Invalid private photo path: photos/.',
          );
        }
        privatePhotoFiles[entry.name] = bytes.length;
      }
      payloadEntries[entry.name] = bytes;
    }

    if (manifestBytes == null) {
      throw const BackupValidationException('manifest.json is missing.');
    }
    for (final path in requiredDataFiles.keys) {
      if (!payloadEntries.containsKey(path)) {
        throw BackupValidationException('$path is missing.');
      }
    }

    final manifest = _decodeManifest(manifestBytes);
    _validateManifestVersions(manifest);

    final documents = <String, Map<String, dynamic>>{};
    for (final item in requiredDataFiles.entries) {
      final document = _decodeDataDocument(payloadEntries[item.key]!, item.key);
      if (document['box'] != item.value) {
        throw BackupValidationException(
          '${item.key} declares the wrong Hive box.',
        );
      }
      documents[item.key] = document;
    }

    _validateCounts(manifest, documents);
    _validateMetadata(manifest, documents['data/metadata.json']!);
    _validatePortablePaths(documents, payloadEntries.keys.toSet());

    final calculated = BackupChecksum.compute(
      manifest: manifest,
      payloadEntries: payloadEntries,
    );
    if (manifest.checksum != calculated) {
      throw const BackupValidationException('SHA-256 checksum mismatch.');
    }

    return BackupValidationResult(
      manifest: manifest,
      dataDocuments: Map.unmodifiable(documents),
      privatePhotoFiles: Map.unmodifiable(privatePhotoFiles),
    );
  }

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

  static const Set<String> _portablePathFields = {
    'path',
    'sourcePath',
    'cover',
    'offlinePackPath',
  };

  static final RegExp _windowsDrivePath = RegExp(r'^[a-zA-Z]:');
}

/// A SHA-256 tree digest over canonical manifest fields and all payload bytes.
class BackupChecksum {
  BackupChecksum._();

  static String compute({
    required BackupManifest manifest,
    required Map<String, List<int>> payloadEntries,
  }) {
    final entries = <String, List<int>>{
      BackupManifest.fileName: utf8.encode(
        jsonEncode(manifest.toJson(includeChecksum: false)),
      ),
      ...payloadEntries,
    };
    final paths = entries.keys.toList()..sort();
    final index = StringBuffer();
    for (final path in paths) {
      final bytes = entries[path]!;
      index
        ..write(path)
        ..write('\u0000')
        ..write(bytes.length)
        ..write('\u0000')
        ..write(sha256.convert(bytes))
        ..write('\n');
    }
    return 'sha256:${sha256.convert(utf8.encode(index.toString()))}';
  }
}
