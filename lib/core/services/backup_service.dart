import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/storage_keys.dart';
import 'backup_archive_validator.dart';
import 'backup_manifest.dart';
import 'migration_service.dart';

class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => 'BackupException: $message';
}

class BackupCreationResult {
  const BackupCreationResult({
    required this.file,
    required this.manifest,
    required this.privatePhotoCount,
  });

  final File file;
  final BackupManifest manifest;
  final int privatePhotoCount;
}

/// Creates a validated `.travelmate-backup` ZIP without touching live data.
class BackupService {
  BackupService({
    Box<dynamic>? tripsBox,
    Box<dynamic>? footprintsBox,
    Box<dynamic>? photosBox,
    Box<dynamic>? guidesBox,
    Box<dynamic>? settingsBox,
    Box<dynamic>? metadataBox,
    Future<Directory> Function()? importedPhotosDirectoryResolver,
    DateTime Function()? clock,
    BackupArchiveValidator validator = const BackupArchiveValidator(),
  })  : _tripsBox = tripsBox,
        _footprintsBox = footprintsBox,
        _photosBox = photosBox,
        _guidesBox = guidesBox,
        _settingsBox = settingsBox,
        _metadataBox = metadataBox,
        _importedPhotosDirectoryResolver =
            importedPhotosDirectoryResolver ?? _defaultPhotoDirectory,
        _clock = clock ?? DateTime.now,
        _validator = validator;

  static const String fileExtension = '.travelmate-backup';

  final Box<dynamic>? _tripsBox;
  final Box<dynamic>? _footprintsBox;
  final Box<dynamic>? _photosBox;
  final Box<dynamic>? _guidesBox;
  final Box<dynamic>? _settingsBox;
  final Box<dynamic>? _metadataBox;
  final Future<Directory> Function() _importedPhotosDirectoryResolver;
  final DateTime Function() _clock;
  final BackupArchiveValidator _validator;

  Future<BackupCreationResult> createBackup({
    required File destination,
    required String appVersion,
  }) async {
    if (!destination.path.endsWith(fileExtension)) {
      throw const BackupException(
        'Backup destination must end with .travelmate-backup.',
      );
    }
    if (appVersion.trim().isEmpty) {
      throw const BackupException('appVersion cannot be empty.');
    }
    if (await destination.exists()) {
      throw BackupException(
        'Refusing to overwrite existing backup: ${destination.path}',
      );
    }

    final boxes = _openBoxes();
    final versions = _validatedVersions(boxes.metadata);
    final photoDirectory = await _importedPhotosDirectoryResolver();
    final photoPayload = await _readPrivatePhotos(photoDirectory);
    final payload = <String, Uint8List>{
      'data/trips.json': _encodeBox(
        box: boxes.trips,
        boxName: StorageKeys.boxTrips,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      'data/footprints.json': _encodeBox(
        box: boxes.footprints,
        boxName: StorageKeys.boxFootprints,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      'data/photos.json': _encodeBox(
        box: boxes.photos,
        boxName: StorageKeys.boxPhotos,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      'data/guides.json': _encodeBox(
        box: boxes.guides,
        boxName: StorageKeys.boxGuides,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      'data/settings.json': _encodeBox(
        box: boxes.settings,
        boxName: StorageKeys.boxSettings,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      'data/metadata.json': _encodeBox(
        box: boxes.metadata,
        boxName: StorageKeys.boxMetadata,
        privatePhotoDirectory: photoDirectory,
        privatePhotoPaths: photoPayload.keys.toSet(),
      ),
      ...photoPayload,
    };

    final createdAt = _clock().toUtc();
    var manifest = BackupManifest(
      backupFormatVersion: versions.backupFormatVersion,
      dataSchemaVersion: versions.dataSchemaVersion,
      appVersion: appVersion.trim(),
      createdAt: createdAt,
      tripCount: boxes.trips.length,
      footprintCount: boxes.footprints.length,
      photoCount: boxes.photos.length,
      checksum: 'pending',
    );
    manifest = manifest.copyWithChecksum(
      BackupChecksum.compute(manifest: manifest, payloadEntries: payload),
    );

    final archiveBytes = _buildArchive(
      manifest: manifest,
      payload: payload,
      modified: createdAt,
    );

    await destination.parent.create(recursive: true);
    final temporary = await _createTemporaryFile(destination);
    try {
      await temporary.writeAsBytes(archiveBytes, flush: true);
      final validation = await _validator.validate(temporary);

      // Keep the no-overwrite rule even if another writer raced creation.
      if (await destination.exists()) {
        throw BackupException(
          'Refusing to overwrite existing backup: ${destination.path}',
        );
      }
      await temporary.rename(destination.path);
      return BackupCreationResult(
        file: destination,
        manifest: validation.manifest,
        privatePhotoCount: validation.privatePhotoCount,
      );
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  _BackupBoxes _openBoxes() => _BackupBoxes(
        trips: _tripsBox ?? Hive.box<dynamic>(StorageKeys.boxTrips),
        footprints:
            _footprintsBox ?? Hive.box<dynamic>(StorageKeys.boxFootprints),
        photos: _photosBox ?? Hive.box<dynamic>(StorageKeys.boxPhotos),
        guides: _guidesBox ?? Hive.box<dynamic>(StorageKeys.boxGuides),
        settings: _settingsBox ?? Hive.box<dynamic>(StorageKeys.boxSettings),
        metadata: _metadataBox ?? Hive.box<dynamic>(StorageKeys.boxMetadata),
      );

  _BackupVersions _validatedVersions(Box<dynamic> metadata) {
    final dataSchemaVersion = metadata.get(
      StorageKeys.metadataDataSchemaVersion,
    );
    final backupFormatVersion = metadata.get(
      StorageKeys.metadataBackupFormatVersion,
    );
    final migrationStatus = metadata.get(StorageKeys.metadataMigrationStatus);
    if (dataSchemaVersion != MigrationService.currentDataSchemaVersion ||
        backupFormatVersion != MigrationService.currentBackupFormatVersion ||
        migrationStatus != MigrationStatus.completed.storedValue) {
      throw const BackupException(
        'Backup requires a completed MigrationService schema state.',
      );
    }
    return _BackupVersions(
      dataSchemaVersion: dataSchemaVersion as int,
      backupFormatVersion: backupFormatVersion as int,
    );
  }

  Future<Map<String, Uint8List>> _readPrivatePhotos(Directory root) async {
    if (!await root.exists()) return {};
    final rootPath = p.normalize(root.absolute.path);
    final result = <String, Uint8List>{};
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final filePath = p.normalize(entity.absolute.path);
      if (!p.isWithin(rootPath, filePath)) {
        throw BackupException(
          'Private photo escaped imported_photos: $filePath',
        );
      }
      final relative = p.relative(filePath, from: rootPath);
      final archivePath = p.posix.joinAll(['photos', ...p.split(relative)]);
      _ensureSafeRelativePath(archivePath);
      result[archivePath] = await entity.readAsBytes();
    }
    return result;
  }

  Uint8List _encodeBox({
    required Box<dynamic> box,
    required String boxName,
    required Directory privatePhotoDirectory,
    required Set<String> privatePhotoPaths,
  }) {
    final entries = <Map<String, dynamic>>[];
    for (final key in box.keys) {
      final sanitized = _sanitizePortablePaths(
        box.get(key),
        privatePhotoDirectory: privatePhotoDirectory,
        privatePhotoPaths: privatePhotoPaths,
      );
      entries.add({
        'key': _encodeJsonValue(key),
        'value': _encodeJsonValue(sanitized),
      });
    }
    entries.sort(
      (a, b) => jsonEncode(a['key']).compareTo(jsonEncode(b['key'])),
    );
    return _prettyJsonBytes({'box': boxName, 'entries': entries});
  }

  Object? _sanitizePortablePaths(
    Object? value, {
    required Directory privatePhotoDirectory,
    required Set<String> privatePhotoPaths,
    String? field,
  }) {
    if (value is Uint8List) return value;
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(
          key,
          _sanitizePortablePaths(
            item,
            privatePhotoDirectory: privatePhotoDirectory,
            privatePhotoPaths: privatePhotoPaths,
            field: key is String ? key : null,
          ),
        ),
      );
    }
    if (value is List) {
      return value
          .map(
            (item) => _sanitizePortablePaths(
              item,
              privatePhotoDirectory: privatePhotoDirectory,
              privatePhotoPaths: privatePhotoPaths,
              field: field,
            ),
          )
          .toList();
    }
    if (value is String && _portablePathFields.contains(field)) {
      return _portablePath(
        value,
        privatePhotoDirectory: privatePhotoDirectory,
        privatePhotoPaths: privatePhotoPaths,
      );
    }
    return value;
  }

  String? _portablePath(
    String value, {
    required Directory privatePhotoDirectory,
    required Set<String> privatePhotoPaths,
  }) {
    if (!_isAbsoluteFilePath(value)) return value;
    final rootPath = p.normalize(privatePhotoDirectory.absolute.path);
    final candidate = p.normalize(File(value).absolute.path);
    if (!p.isWithin(rootPath, candidate)) return null;

    final relative = p.relative(candidate, from: rootPath);
    final archivePath = p.posix.joinAll(['photos', ...p.split(relative)]);
    _ensureSafeRelativePath(archivePath);
    if (!privatePhotoPaths.contains(archivePath)) {
      throw BackupException(
        'Referenced private photo is missing: $candidate',
      );
    }
    return archivePath;
  }

  Object? _encodeJsonValue(Object? value) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      if (value.isFinite) return value;
      return {
        '_travelMateBackupType': 'double',
        'value': value.toString(),
      };
    }
    if (value is DateTime) {
      return {
        '_travelMateBackupType': 'dateTime',
        'value': value.toUtc().toIso8601String(),
      };
    }
    if (value is Uint8List) {
      return {
        '_travelMateBackupType': 'bytes',
        'value': base64Encode(value),
      };
    }
    if (value is List) return value.map(_encodeJsonValue).toList();
    if (value is Map) {
      if (value.keys.every((key) => key is String)) {
        return value.map(
          (key, item) => MapEntry(key as String, _encodeJsonValue(item)),
        );
      }
      return {
        '_travelMateBackupType': 'map',
        'entries': [
          for (final item in value.entries)
            {
              'key': _encodeJsonValue(item.key),
              'value': _encodeJsonValue(item.value),
            },
        ],
      };
    }
    throw BackupException(
      'Unsupported Hive value type in backup: ${value.runtimeType}',
    );
  }

  Uint8List _buildArchive({
    required BackupManifest manifest,
    required Map<String, Uint8List> payload,
    required DateTime modified,
  }) {
    final archive = Archive()
      ..add(
        ArchiveFile.bytes(
          BackupManifest.fileName,
          _prettyJsonBytes(manifest.toJson()),
        ),
      )
      ..add(ArchiveFile.directory('data/'))
      ..add(ArchiveFile.directory('photos/'));
    final paths = payload.keys.toList()..sort();
    for (final path in paths) {
      archive.add(ArchiveFile.bytes(path, payload[path]!));
    }
    return ZipEncoder().encodeBytes(archive, modified: modified);
  }

  Future<File> _createTemporaryFile(File destination) async {
    final random = Random.secure();
    for (var attempt = 0; attempt < 20; attempt++) {
      final suffix = random.nextInt(0x7fffffff).toRadixString(16);
      final file = File(
        p.join(
          destination.parent.path,
          '.${p.basename(destination.path)}.$suffix.tmp',
        ),
      );
      try {
        return await file.create(exclusive: true);
      } on FileSystemException {
        // Try another random name without touching the destination.
      }
    }
    throw const BackupException('Unable to create a temporary backup file.');
  }

  bool _isAbsoluteFilePath(String value) =>
      p.isAbsolute(value) || p.windows.isAbsolute(value);

  void _ensureSafeRelativePath(String value) {
    if (value.startsWith('/') ||
        value.contains('\\') ||
        value.split('/').any((part) => part == '..' || part == '.')) {
      throw BackupException('Unsafe backup-relative path: $value');
    }
  }

  static Uint8List _prettyJsonBytes(Object? value) => Uint8List.fromList(
        utf8.encode('${const JsonEncoder.withIndent('  ').convert(value)}\n'),
      );

  static Future<Directory> _defaultPhotoDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'imported_photos'));
  }

  static const Set<String> _portablePathFields = {
    'path',
    'sourcePath',
    'cover',
    'offlinePackPath',
  };
}

class _BackupBoxes {
  const _BackupBoxes({
    required this.trips,
    required this.footprints,
    required this.photos,
    required this.guides,
    required this.settings,
    required this.metadata,
  });

  final Box<dynamic> trips;
  final Box<dynamic> footprints;
  final Box<dynamic> photos;
  final Box<dynamic> guides;
  final Box<dynamic> settings;
  final Box<dynamic> metadata;
}

class _BackupVersions {
  const _BackupVersions({
    required this.dataSchemaVersion,
    required this.backupFormatVersion,
  });

  final int dataSchemaVersion;
  final int backupFormatVersion;
}
