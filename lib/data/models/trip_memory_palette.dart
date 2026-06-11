import 'package:flutter/material.dart';

/// 一趟旅行的回忆调色盘。
///
/// 第一版先使用本地预设与手动选择；后续照片取色也写入同一结构。
class TripMemoryPalette {
  const TripMemoryPalette({
    required this.id,
    required this.name,
    required this.primaryValue,
    required this.secondaryValue,
    required this.surfaceValue,
    required this.routeValue,
  });

  final String id;
  final String name;
  final int primaryValue;
  final int secondaryValue;
  final int surfaceValue;
  final int routeValue;

  Color get primary => Color(primaryValue);
  Color get secondary => Color(secondaryValue);
  Color get surface => Color(surfaceValue);
  Color get route => Color(routeValue);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'primaryValue': primaryValue,
        'secondaryValue': secondaryValue,
        'surfaceValue': surfaceValue,
        'routeValue': routeValue,
      };

  factory TripMemoryPalette.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaultPalette;

    final id = json['id'] as String?;
    final preset = presets.where((p) => p.id == id).firstOrNull;
    if (preset != null) return preset;

    return TripMemoryPalette(
      id: id ?? 'custom',
      name: json['name'] as String? ?? '自定义回忆色',
      primaryValue: json['primaryValue'] as int? ?? defaultPalette.primaryValue,
      secondaryValue:
          json['secondaryValue'] as int? ?? defaultPalette.secondaryValue,
      surfaceValue: json['surfaceValue'] as int? ?? defaultPalette.surfaceValue,
      routeValue: json['routeValue'] as int? ?? defaultPalette.routeValue,
    );
  }

  static const defaultPalette = mistSage;

  static const mistSage = TripMemoryPalette(
    id: 'mist_sage',
    name: '雾绿山海',
    primaryValue: 0xFF6B9080,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFEFF4EA,
    routeValue: 0xFF7DA9C4,
  );

  static const sunsetCoral = TripMemoryPalette(
    id: 'sunset_coral',
    name: '日落海岸',
    primaryValue: 0xFFE07A5F,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFFFF1E8,
    routeValue: 0xFFC96F5D,
  );

  static const lakeBlue = TripMemoryPalette(
    id: 'lake_blue',
    name: '湖蓝晴日',
    primaryValue: 0xFF5E8FA8,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFEEF6F7,
    routeValue: 0xFF6B9080,
  );

  static const cherryPink = TripMemoryPalette(
    id: 'cherry_pink',
    name: '樱粉微风',
    primaryValue: 0xFFD98A9F,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFFFF1F5,
    routeValue: 0xFF7DA9C4,
  );

  static const snowPine = TripMemoryPalette(
    id: 'snow_pine',
    name: '雪山松影',
    primaryValue: 0xFF647A75,
    secondaryValue: 0xFFB9C5C1,
    surfaceValue: 0xFFF3F6F5,
    routeValue: 0xFF7DA9C4,
  );

  static const cityNight = TripMemoryPalette(
    id: 'city_night',
    name: '城市夜色',
    primaryValue: 0xFF4D5B73,
    secondaryValue: 0xFFD5A76C,
    surfaceValue: 0xFFF0F2F5,
    routeValue: 0xFFE07A5F,
  );

  static const presets = [
    mistSage,
    sunsetCoral,
    lakeBlue,
    cherryPink,
    snowPine,
    cityNight,
  ];
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
