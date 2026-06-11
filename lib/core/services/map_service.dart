/// 地图服务 - 集中管理地图能力初始化
///
/// 初版桌面/Web 使用本地预览地图，不初始化原生地图 SDK。
/// iOS/Android 真机地图后续接入时，再在移动端实现里处理 SDK 初始化。
class MapService {
  MapService._();
  static final MapService instance = MapService._();

  /// 保留空方法以兼容现有 main.dart 初始化流程。
  Future<void> init() async {}
}
