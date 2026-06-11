import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 当前选中的足迹 ID（地图足迹点点击后同步）
final selectedFootprintIdProvider = StateProvider<String?>((ref) => null);

/// 当前定位 Provider
final currentLocationProvider = StateProvider<({double lat, double lng})?>(
  (ref) => null,
);
