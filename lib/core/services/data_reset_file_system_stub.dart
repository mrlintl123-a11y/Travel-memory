import 'data_reset_models.dart';

/// Browser builds do not expose native app-managed directories.
class DefaultDataResetFileSystem implements DataResetFileSystemAdapter {
  const DefaultDataResetFileSystem({
    Object? applicationSupportDirectoryResolver,
    Object? temporaryDirectoryResolver,
    Object? cacheDirectoryResolver,
  });

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clear() async =>
      DataResetFileSystemResult.empty;
}
