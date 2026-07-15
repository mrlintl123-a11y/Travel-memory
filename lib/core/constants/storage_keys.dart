/// Hive Box 名称与 Key 统一管理
class StorageKeys {
  StorageKeys._();

  // Box 名
  static const String boxTrips = 'trips_box';
  static const String boxFootprints = 'footprints_box';
  static const String boxPhotos = 'photos_box';
  static const String boxGuides = 'guides_box';
  static const String boxSettings = 'settings_box';
  static const String boxAuth = 'auth_box';
  static const String boxAdmin = 'admin_box';
  static const String boxMetadata = 'metadata_box';

  /// Every Hive box owned by Travel Mate and covered by a full data reset.
  static const List<String> managedBoxNames = [
    boxTrips,
    boxFootprints,
    boxPhotos,
    boxGuides,
    boxSettings,
    boxAuth,
    boxAdmin,
    boxMetadata,
  ];

  // 全局数据生命周期元数据 Key（独立于 settings_box）
  static const String metadataDataSchemaVersion = 'dataSchemaVersion';
  static const String metadataBackupFormatVersion = 'backupFormatVersion';
  static const String metadataMigrationStatus = 'migrationStatus';
  static const String metadataLastMigration = 'lastMigration';

  // 设置 Key
  static const String settingFirstLaunch = 'first_launch';
  static const String settingThemeMode = 'theme_mode';
  static const String settingLastSyncTime = 'last_sync_time';
  static const String settingUserProfile = 'user_profile';
}
