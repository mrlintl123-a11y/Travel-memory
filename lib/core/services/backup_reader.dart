import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'backup_archive_validator.dart';
import 'backup_manifest.dart';

class BackupReadException implements Exception {
  const BackupReadException(this.message);

  final String message;

  @override
  String toString() => 'BackupReadException: $message';
}

class BackupEntry {
  const BackupEntry({required this.key, required this.value});

  final Object? key;
  final Object? value;
}

class BackupData {
  const BackupData({
    required this.trips,
    required this.footprints,
    required this.photos,
    required this.guides,
    required this.settings,
    required this.metadata,
  });

  final List<BackupEntry> trips;
  final List<BackupEntry> footprints;
  final List<BackupEntry> photos;
  final List<BackupEntry> guides;
  final List<BackupEntry> settings;
  final List<BackupEntry> metadata;
}

class BackupPrivatePhoto {
  const BackupPrivatePhoto({required this.path, required this.sizeBytes});

  final String path;
  final int sizeBytes;
}

class BackupReadResult {
  const BackupReadResult({
    required this.manifest,
    required this.data,
    required this.privatePhotos,
  });

  final BackupManifest manifest;
  final BackupData data;
  final List<BackupPrivatePhoto> privatePhotos;

  int get privatePhotoSizeBytes =>
      privatePhotos.fold(0, (total, photo) => total + photo.sizeBytes);
}

/// Reads a backup only after the complete archive has passed validation.
///
/// This class never opens Hive boxes and never extracts private photos.
class BackupReader {
  const BackupReader({
    BackupArchiveValidator validator = const BackupArchiveValidator(),
  }) : _validator = validator;

  static const String fileExtension = '.travelmate-backup';

  final BackupArchiveValidator _validator;

  Future<BackupReadResult> read(File file) async {
    if (!file.path.endsWith(fileExtension)) {
      throw const BackupReadException(
        'Backup file must end with .travelmate-backup.',
      );
    }

    final validated = await _validator.validate(file);
    final privatePhotos = validated.privatePhotoFiles.entries
        .map(
          (entry) =>
              BackupPrivatePhoto(path: entry.key, sizeBytes: entry.value),
        )
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    return BackupReadResult(
      manifest: validated.manifest,
      data: BackupData(
        trips: _readEntries(validated, 'data/trips.json'),
        footprints: _readEntries(validated, 'data/footprints.json'),
        photos: _readEntries(validated, 'data/photos.json'),
        guides: _readEntries(validated, 'data/guides.json'),
        settings: _readEntries(validated, 'data/settings.json'),
        metadata: _readEntries(validated, 'data/metadata.json'),
      ),
      privatePhotos: List.unmodifiable(privatePhotos),
    );
  }

  List<BackupEntry> _readEntries(
    BackupValidationResult validated,
    String path,
  ) {
    final rawEntries = validated.dataDocuments[path]!['entries'] as List;
    return List.unmodifiable(
      rawEntries.map((raw) {
        final entry = Map<String, dynamic>.from(raw as Map);
        return BackupEntry(
          key: _decodeValue(entry['key']),
          value: _decodeValue(entry['value']),
        );
      }),
    );
  }

  Object? _decodeValue(Object? value) {
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_decodeValue));
    }
    if (value is Map) {
      final map = Map<Object?, Object?>.from(value);
      final type = map['_travelMateBackupType'];
      if (type is String) {
        if (type == 'double' && map.length == 2 && map['value'] is String) {
          return double.parse(map['value']! as String);
        }
        if (type == 'dateTime' && map.length == 2 && map['value'] is String) {
          return DateTime.parse(map['value']! as String).toUtc();
        }
        if (type == 'bytes' && map.length == 2 && map['value'] is String) {
          return Uint8List.fromList(base64Decode(map['value']! as String));
        }
        if (type == 'map' && map.length == 2 && map['entries'] is List) {
          final result = <Object?, Object?>{};
          for (final rawEntry in map['entries']! as List) {
            final entry = Map<Object?, Object?>.from(rawEntry as Map);
            result[_decodeValue(entry['key'])] = _decodeValue(entry['value']);
          }
          return Map<Object?, Object?>.unmodifiable(result);
        }
      }
      return Map<Object?, Object?>.unmodifiable(
        map.map(
          (key, item) => MapEntry(_decodeValue(key), _decodeValue(item)),
        ),
      );
    }
    return value;
  }
}
