/// 应用常量
class AppConstants {
  AppConstants._();

  /// 应用名
  static const String appName = '足迹';

  /// 与 pubspec.yaml 保持同步，供本地归档 manifest 使用。
  static const String appVersion = '0.35.0+3';

  /// 高德地图 API Key
  /// 通过编译参数注入：--dart-define=AMAP_KEY=xxx
  /// 未配置时移动端继续使用在线开放地图
  static const String amapKey = String.fromEnvironment('AMAP_KEY');

  /// 在线开放地图瓦片地址。生产环境可通过编译参数替换为已授权供应商。
  static const String openMapTileUrl = String.fromEnvironment(
    'OPEN_MAP_TILE_URL',
    defaultValue: 'https://tile.openstreetmap.de/{z}/{x}/{y}.png',
  );

  /// 在线开放地图备用瓦片地址。
  static const String openMapFallbackTileUrl = String.fromEnvironment(
    'OPEN_MAP_FALLBACK_TILE_URL',
    defaultValue: 'https://a.tile.openstreetmap.fr/hot/{z}/{x}/{y}.png',
  );

  /// 默认地图缩放级别
  static const double defaultMapZoom = 4.2;

  /// 默认地图中心（中国区域视野）
  static const double defaultMapCenterLng = 104.1954;
  static const double defaultMapCenterLat = 35.8617;

  /// 单次导入照片上限
  static const int maxImportPhotos = 200;

  /// 圆形头像默认大小
  static const double avatarSize = 40.0;

  /// 是否配置了高德 Key
  static bool get hasAmapKey => amapKey.isNotEmpty;
}
