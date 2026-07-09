import 'package:photo_manager/photo_manager.dart';

import 'photo_asset_metadata.dart';
import 'photo_library_permission.dart';

/// Web 预览模式下的相册服务占位实现。
class PhotoService {
  PhotoService._();
  static final PhotoService instance = PhotoService._();

  Future<void> init() async {}

  Future<PermissionState> requestPermission() async => PermissionState.denied;

  Future<PhotoLibraryPermissionStatus> checkPhotoLibraryPermission() async {
    return const PhotoLibraryPermissionStatus(PermissionState.denied);
  }

  Future<PhotoLibraryPermissionStatus> requestPhotoLibraryPermission() async {
    return const PhotoLibraryPermissionStatus(PermissionState.denied);
  }

  Future<void> openPhotoLibrarySettings() async {}

  Future<List<AssetPathEntity>> getAlbums() async => const [];

  Future<List<AssetEntity>> getAssets(
    AssetPathEntity album, {
    int page = 0,
    int size = 60,
  }) async {
    return const [];
  }

  Future<AssetPathEntity?> albumForDateRange(
    AssetPathEntity album, {
    DateTime? startInclusive,
    DateTime? endExclusive,
  }) async {
    return album;
  }

  Future<int?> getAssetCount(AssetPathEntity album) async => 0;

  bool isScreenshot(AssetEntity asset) => false;

  bool hasValidTakenAt(AssetEntity asset) => false;

  ({double lat, double lng})? getGpsFromAsset(AssetEntity asset) => null;

  Future<({double lat, double lng})?> getGpsFromAssetAsync(
    AssetEntity asset,
  ) async {
    return null;
  }

  Future<PhotoAssetMetadata?> getNativeAssetMetadata(AssetEntity asset) async {
    return null;
  }

  Future<PhotoAssetMetadata?> getAssetMetadata(AssetEntity asset) async {
    return null;
  }

  Future<AssetEntity?> refreshAsset(AssetEntity asset) async => asset;

  Future<AssetEntity?> findById(String id) async => null;
}
