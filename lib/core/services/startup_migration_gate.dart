import 'package:hive/hive.dart';

import '../constants/storage_keys.dart';
import 'migration_service.dart';

typedef MetadataBoxOpener = Future<Box<dynamic>> Function();
typedef MigrationServiceFactory =
    MigrationService Function(Box<dynamic> metadataBox);

/// Prevents repositories and providers from loading before data is compatible.
class StartupMigrationGate {
  StartupMigrationGate({
    MetadataBoxOpener? openMetadataBox,
    MigrationServiceFactory? createMigrationService,
  }) : _openMetadataBox = openMetadataBox ?? _openDefaultMetadataBox,
       _createMigrationService =
           createMigrationService ?? _createDefaultMigrationService;

  final MetadataBoxOpener _openMetadataBox;
  final MigrationServiceFactory _createMigrationService;

  Future<MigrationResult> ensureReady() async {
    try {
      final metadataBox = await _openMetadataBox();
      return _createMigrationService(metadataBox).migrate();
    } catch (error) {
      return MigrationResult.failure(
        fromVersion: null,
        schemaVersion: null,
        error: error,
        failureStatusPersisted: false,
      );
    }
  }

  static Future<Box<dynamic>> _openDefaultMetadataBox() {
    if (Hive.isBoxOpen(StorageKeys.boxMetadata)) {
      return Future.value(Hive.box<dynamic>(StorageKeys.boxMetadata));
    }
    return Hive.openBox<dynamic>(StorageKeys.boxMetadata);
  }

  static MigrationService _createDefaultMigrationService(
    Box<dynamic> metadataBox,
  ) {
    return MigrationService(metadataBox: metadataBox);
  }
}
