import 'package:photo_manager/photo_manager.dart';

/// 相册 / 照片服务
class PhotoService {
  PhotoService._();
  static final PhotoService instance = PhotoService._();

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    // photo_manager 3.9+ 不再需要 ensureInitialized
    _initialized = true;
  }

  /// 请求相册权限
  Future<PermissionState> requestPermission() {
    return PhotoManager.requestPermissionExtend();
  }

  /// 获取所有相册列表
  Future<List<AssetPathEntity>> getAlbums() {
    return PhotoManager.getAssetPathList(
      type: RequestType.image,
      hasAll: true,
    );
  }

  /// 获取某个相册中的照片
  Future<List<AssetEntity>> getAssets(
    AssetPathEntity album, {
    int page = 0,
    int size = 60,
  }) async {
    return album.getAssetListPaged(page: page, size: size);
  }

  /// 读取照片 GPS 信息
  /// photo_manager 3.9+ AssetEntity 提供 latitude / longitude 字段
  ({double? lat, double? lng})? getGpsFromAsset(AssetEntity asset) {
    final lat = asset.latitude;
    final lng = asset.longitude;
    if (lat == null || lng == null) return null;
    return (lat: lat, lng: lng);
  }

  /// 根据 ID 获取 Asset
  Future<AssetEntity?> findById(String id) {
    return AssetEntity.fromId(id);
  }
}
