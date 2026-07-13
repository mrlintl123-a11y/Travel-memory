import 'dart:math' as math;

import '../../data/models/location_metadata.dart';

/// Travel Mate 数据库内坐标的唯一标准。
///
/// EXIF、系统相册和开放地图使用的坐标都必须以 WGS84 持久化。需要 GCJ-02
/// 的地图或地理编码供应商只能在自己的 adapter 边界显式转换。
const CoordinateReferenceSystem databaseCoordinateReferenceSystem =
    CoordinateReferenceSystem.wgs84;

/// 一组带明确坐标系的经纬度，避免裸 `double` 在服务边界被重复转换。
class CoordinatePoint {
  const CoordinatePoint({
    required this.lat,
    required this.lng,
    required this.referenceSystem,
  });

  final double lat;
  final double lng;
  final CoordinateReferenceSystem referenceSystem;

  @override
  bool operator ==(Object other) {
    return other is CoordinatePoint &&
        other.lat == lat &&
        other.lng == lng &&
        other.referenceSystem == referenceSystem;
  }

  @override
  int get hashCode => Object.hash(lat, lng, referenceSystem);
}

/// WGS84 与 GCJ-02 的显式转换服务。
///
/// [transform] 不猜测来源坐标系，也不会自动转换已属于目标坐标系的值。调用方
/// 必须在 [CoordinatePoint.referenceSystem] 标明来源，并显式传入 [target]。
class CoordinateTransformService {
  const CoordinateTransformService();

  static const double _semiMajorAxis = 6378245.0;
  static const double _eccentricitySquared = 0.00669342162296594323;

  /// GCJ-02 常用适用范围的粗边界。
  ///
  /// 这是用于决定是否执行数学偏移的矩形边界，不是行政边界或国界判断。边界外
  /// 的 WGS84/GCJ-02 数值保持不变。
  bool isWithinGcj02ChinaRegion(double lat, double lng) {
    if (!isValidCoordinate(lat, lng)) return false;
    return lng >= 72.004 && lng <= 137.8347 && lat >= 0.8293 && lat <= 55.8271;
  }

  /// 有效经纬度必须有限、在合法范围内，且不能是无定位占位值 `0,0`。
  bool isValidCoordinate(double lat, double lng) {
    return lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180 &&
        !(lat == 0 && lng == 0);
  }

  CoordinatePoint transform(
    CoordinatePoint source, {
    required CoordinateReferenceSystem target,
  }) {
    _requireValid(source.lat, source.lng);
    if (source.referenceSystem == target) return source;

    return switch ((source.referenceSystem, target)) {
      (CoordinateReferenceSystem.wgs84, CoordinateReferenceSystem.gcj02) =>
        _wgs84ToGcj02(source.lat, source.lng),
      (CoordinateReferenceSystem.gcj02, CoordinateReferenceSystem.wgs84) =>
        _gcj02ToWgs84(source.lat, source.lng),
      _ => throw UnsupportedError(
          'Unsupported coordinate transform: '
          '${source.referenceSystem.name} -> ${target.name}',
        ),
    };
  }

  /// 将供应商坐标显式归一化为数据库标准。
  CoordinatePoint toDatabaseStandard(CoordinatePoint source) {
    return transform(source, target: databaseCoordinateReferenceSystem);
  }

  /// 将数据库 WGS84 坐标显式转换为供应商所需标准。
  CoordinatePoint fromDatabaseStandard(
    CoordinatePoint source, {
    required CoordinateReferenceSystem target,
  }) {
    if (source.referenceSystem != databaseCoordinateReferenceSystem) {
      throw ArgumentError.value(
        source.referenceSystem,
        'source.referenceSystem',
        'Database coordinates must be WGS84 before provider conversion.',
      );
    }
    return transform(source, target: target);
  }

  CoordinatePoint _wgs84ToGcj02(double lat, double lng) {
    if (!isWithinGcj02ChinaRegion(lat, lng)) {
      return CoordinatePoint(
        lat: lat,
        lng: lng,
        referenceSystem: CoordinateReferenceSystem.gcj02,
      );
    }

    final offset = _gcjOffset(lat, lng);
    return CoordinatePoint(
      lat: lat + offset.$1,
      lng: lng + offset.$2,
      referenceSystem: CoordinateReferenceSystem.gcj02,
    );
  }

  CoordinatePoint _gcj02ToWgs84(double lat, double lng) {
    if (!isWithinGcj02ChinaRegion(lat, lng)) {
      return CoordinatePoint(
        lat: lat,
        lng: lng,
        referenceSystem: CoordinateReferenceSystem.wgs84,
      );
    }

    // 以 GCJ 坐标作为 WGS 初值，反复消除正向转换误差。相比一次近似反算，
    // 该方式能把中国常见地点的往返误差稳定收敛到数米以内。
    var estimatedLat = lat;
    var estimatedLng = lng;
    for (var iteration = 0; iteration < 10; iteration++) {
      final projected = _wgs84ToGcj02(estimatedLat, estimatedLng);
      final latError = projected.lat - lat;
      final lngError = projected.lng - lng;
      estimatedLat -= latError;
      estimatedLng -= lngError;
      if (latError.abs() < 1e-9 && lngError.abs() < 1e-9) break;
    }

    return CoordinatePoint(
      lat: estimatedLat,
      lng: estimatedLng,
      referenceSystem: CoordinateReferenceSystem.wgs84,
    );
  }

  (double, double) _gcjOffset(double lat, double lng) {
    var deltaLat = _transformLat(lng - 105.0, lat - 35.0);
    var deltaLng = _transformLng(lng - 105.0, lat - 35.0);
    final radians = lat / 180.0 * math.pi;
    final sine = math.sin(radians);
    final magic = 1 - _eccentricitySquared * sine * sine;
    final squareRootMagic = math.sqrt(magic);
    deltaLat = deltaLat *
        180.0 /
        ((_semiMajorAxis * (1 - _eccentricitySquared)) /
            (magic * squareRootMagic) *
            math.pi);
    deltaLng = deltaLng *
        180.0 /
        (_semiMajorAxis / squareRootMagic * math.cos(radians) * math.pi);
    return (deltaLat, deltaLng);
  }

  double _transformLat(double x, double y) {
    var result = -100.0 +
        2.0 * x +
        3.0 * y +
        0.2 * y * y +
        0.1 * x * y +
        0.2 * math.sqrt(x.abs());
    result += (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    result +=
        (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) *
            2.0 /
            3.0;
    result += (160.0 * math.sin(y / 12.0 * math.pi) +
            320 * math.sin(y * math.pi / 30.0)) *
        2.0 /
        3.0;
    return result;
  }

  double _transformLng(double x, double y) {
    var result = 300.0 +
        x +
        2.0 * y +
        0.1 * x * x +
        0.1 * x * y +
        0.1 * math.sqrt(x.abs());
    result += (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    result +=
        (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) *
            2.0 /
            3.0;
    result += (150.0 * math.sin(x / 12.0 * math.pi) +
            300.0 * math.sin(x / 30.0 * math.pi)) *
        2.0 /
        3.0;
    return result;
  }

  void _requireValid(double lat, double lng) {
    if (!isValidCoordinate(lat, lng)) {
      throw ArgumentError.value(
        '$lat,$lng',
        'coordinate',
        'Coordinates must be finite, in range, and not 0,0.',
      );
    }
  }
}
