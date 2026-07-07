import 'package:photo_manager/photo_manager.dart';

/// Web 预览模式下的相册服务占位实现。
class PhotoService {
  PhotoService._();
  static final PhotoService instance = PhotoService._();

  Future<void> init() async {}

  Future<PermissionState> requestPermission() async => PermissionState.denied;

  Future<List<AssetPathEntity>> getAlbums() async => const [];

  Future<List<AssetEntity>> getAssets(
    AssetPathEntity album, {
    int page = 0,
    int size = 60,
  }) async {
    return const [];
  }

  ({double lat, double lng})? getGpsFromAsset(AssetEntity asset) => null;

  Future<({double lat, double lng})?> getGpsFromAssetAsync(
    AssetEntity asset,
  ) async {
    return null;
  }

  Future<AssetEntity?> findById(String id) async => null;
}
