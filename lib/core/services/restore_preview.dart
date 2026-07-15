import 'dart:io';

import 'backup_reader.dart';
import 'migration_service.dart';

class RestorePreview {
  const RestorePreview({
    required this.backupCreatedAt,
    required this.appVersion,
    required this.dataSchemaVersion,
    required this.tripCount,
    required this.footprintCount,
    required this.photoCount,
    required this.guideCount,
    required this.settingsCount,
    required this.metadataCount,
    required this.privatePhotoCount,
    required this.privatePhotoSizeBytes,
    required this.warnings,
  });

  final DateTime backupCreatedAt;
  final String appVersion;
  final int dataSchemaVersion;
  final int tripCount;
  final int footprintCount;
  final int photoCount;
  final int guideCount;
  final int settingsCount;
  final int metadataCount;
  final int privatePhotoCount;
  final int privatePhotoSizeBytes;
  final List<String> warnings;

  int get userDataCount => tripCount + footprintCount + photoCount + guideCount;

  int get totalDataCount => userDataCount + settingsCount + metadataCount;

  bool get hasWarnings => warnings.isNotEmpty;

  factory RestorePreview.fromBackup(BackupReadResult backup) {
    final warnings = <String>[];
    final data = backup.data;
    final userDataCount = data.trips.length +
        data.footprints.length +
        data.photos.length +
        data.guides.length;
    if (userDataCount == 0) {
      warnings.add('Backup contains no trips, footprints, photos, or guides.');
    }
    if (backup.manifest.dataSchemaVersion <
        MigrationService.currentDataSchemaVersion) {
      warnings.add(
        'Backup uses an older data schema and will require migration before '
        'a future restore.',
      );
    }

    return RestorePreview(
      backupCreatedAt: backup.manifest.createdAt,
      appVersion: backup.manifest.appVersion,
      dataSchemaVersion: backup.manifest.dataSchemaVersion,
      tripCount: data.trips.length,
      footprintCount: data.footprints.length,
      photoCount: data.photos.length,
      guideCount: data.guides.length,
      settingsCount: data.settings.length,
      metadataCount: data.metadata.length,
      privatePhotoCount: backup.privatePhotos.length,
      privatePhotoSizeBytes: backup.privatePhotoSizeBytes,
      warnings: List.unmodifiable(warnings),
    );
  }
}

/// Read-only Phase 1 entry point for a future Settings restore flow.
class RestorePreviewService {
  const RestorePreviewService({BackupReader reader = const BackupReader()})
      : _reader = reader;

  final BackupReader _reader;

  Future<RestorePreview> create(File file) async =>
      RestorePreview.fromBackup(await _reader.read(file));
}
