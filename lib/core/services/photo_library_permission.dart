import 'package:photo_manager/photo_manager.dart';

class PhotoLibraryPermissionStatus {
  const PhotoLibraryPermissionStatus(this.state);

  final PermissionState state;

  bool get hasAccess =>
      state == PermissionState.authorized || state == PermissionState.limited;

  bool get requiresSystemSettings =>
      state == PermissionState.denied || state == PermissionState.restricted;

  bool get canRequest => state == PermissionState.notDetermined;

  String get message {
    switch (state) {
      case PermissionState.authorized:
      case PermissionState.limited:
        return '已获得系统相册权限。';
      case PermissionState.notDetermined:
        return '需要授权访问系统相册后，才能选择 iPhone / iCloud 照片。';
      case PermissionState.restricted:
        return '系统限制了 Travel mate 访问相册，请在 macOS 系统设置中检查“照片”权限。';
      case PermissionState.denied:
        return '系统相册权限已被拒绝。请在 macOS 系统设置 > 隐私与安全性 > 照片 中允许 Travel mate 访问，然后回到本页重新检查。';
    }
  }
}

PhotoLibraryPermissionStatus classifyPhotoLibraryPermission(
  PermissionState state,
) {
  return PhotoLibraryPermissionStatus(state);
}
