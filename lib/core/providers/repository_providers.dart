import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/footprint_repository.dart';
import '../../data/repositories/admin_settings_repository.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/curated_guide_repository.dart';
import '../../data/repositories/guide_repository.dart';
import '../../data/repositories/photo_repository.dart';
import '../../data/repositories/trip_repository.dart';
import '../services/data_reset_service.dart';
import '../services/database_service.dart';
import '../services/backup_export_platform.dart';
import '../services/backup_service.dart';
import '../services/restore_execution_service.dart';
import '../services/restore_preview.dart';
import '../services/private_photo_import_service.dart';

final databaseServiceProvider = Provider<DatabaseService>(
  (ref) => DatabaseService.instance,
);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    businessWrites: ref.watch(databaseServiceProvider).businessWrites,
    managedOperations: ref.watch(databaseServiceProvider).managedOperations,
  ),
);

final backupExportPlatformProvider = Provider<BackupExportPlatform>(
  (ref) => const DefaultBackupExportPlatform(),
);

final privatePhotoImportServiceProvider = Provider<PrivatePhotoImportService>(
  (ref) => PrivatePhotoImportService(
    databaseService: ref.watch(databaseServiceProvider),
  ),
);

final dataResetServiceProvider = Provider<DataResetService>(
  (ref) => DataResetService(
    businessWrites: ref.watch(databaseServiceProvider).businessWrites,
    managedOperations: ref.watch(databaseServiceProvider).managedOperations,
  ),
);

final restoreExecutionServiceProvider = Provider<RestoreExecutionService>(
  (ref) => RestoreExecutionService(
    businessWrites: ref.watch(databaseServiceProvider).businessWrites,
  ),
);

final restorePreviewServiceProvider = Provider<RestorePreviewService>(
  (ref) => RestorePreviewService(
    businessWrites: ref.watch(databaseServiceProvider).businessWrites,
    managedOperations: ref.watch(databaseServiceProvider).managedOperations,
  ),
);

final tripRepositoryProvider = Provider<TripRepository>(
  (ref) => TripRepository(ref.watch(databaseServiceProvider)),
);

final footprintRepositoryProvider = Provider<FootprintRepository>(
  (ref) => FootprintRepository(ref.watch(databaseServiceProvider)),
);

final photoRepositoryProvider = Provider<PhotoRepository>(
  (ref) => PhotoRepository(ref.watch(databaseServiceProvider)),
);

final guideRepositoryProvider = Provider<GuideRepository>(
  (ref) => GuideRepository(ref.watch(databaseServiceProvider)),
);

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(databaseServiceProvider)),
);

final adminSettingsRepositoryProvider = Provider<AdminSettingsRepository>(
  (ref) => AdminSettingsRepository(ref.watch(databaseServiceProvider)),
);

final curatedGuideRepositoryProvider = Provider<CuratedGuideRepository>(
  (ref) => const CuratedGuideRepository(),
);
