import 'data_reset_models.dart';

/// Browser builds do not expose native app-managed directories.
class DefaultDataResetFileSystem implements DataResetFileSystemAdapter {
  const DefaultDataResetFileSystem({
    Object? applicationSupportDirectoryResolver,
    Object? restoreSnapshotsDirectoryResolver,
    Object? restoreOperationsDirectoryResolver,
    Object? backupOperationsDirectoryResolver,
    Object? photoDeleteQuarantineDirectoryResolver,
    Object? temporaryDirectoryResolver,
    Object? cacheDirectoryResolver,
    Object? entityDeleter,
  });

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      DataResetFileSystemResult.empty;

  Future<DataResetFileSystemResult> clear() async =>
      DataResetFileSystemResult.empty;
}
