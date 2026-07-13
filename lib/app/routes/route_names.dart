/// 路由名称常量，统一管理便于跳转
class RouteNames {
  RouteNames._();

  // 根
  static const String splash = '/';
  static const String main = '/main';
  static const String onboarding = '/onboarding';
  static const String permission = '/permission';

  // 账号
  static const String authLogin = '/auth/login';
  static const String authRegister = '/auth/register';

  // 底部 Tab
  static const String map = '/map';
  static const String footprint = '/footprint';
  static const String trip = '/trip';
  static const String discover = '/discover';
  static const String profile = '/profile';

  // 行程
  static const String tripDetail = '/trip/detail';
  static const String tripEdit = '/trip/edit';
  static const String tripSuggestions = '/trip/suggestions';

  // 足迹
  static const String footprintDetail = '/footprint/detail';
  static const String footprintCreate = '/footprint/create';
  static const String checkinPlaces = '/checkins';
  static const String mapReadiness = '/map/readiness';
  static const String footprintLocationMaintenance =
      '/footprint/location-maintenance';

  // 相册
  static const String photoImport = '/photo/import';
  static const String photoGallery = '/photo/gallery';
  static const String photoDetail = '/photo/detail';
  static const String photoFootprintDraft = '/photo/footprint-draft';

  // 攻略
  static const String guideList = '/guide';
  static const String guideEdit = '/guide/edit';
  static const String guideDetail = '/guide/detail';

  // 分享
  static const String sharePreview = '/share/preview';
  static const String posterPreview = '/poster-preview';

  // 设置
  static const String settings = '/settings';
  static const String admin = '/admin';
}
