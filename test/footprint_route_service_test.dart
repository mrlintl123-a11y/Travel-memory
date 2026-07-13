import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_route_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';

void main() {
  test('unknown time remains a marker but is excluded from route', () {
    final unknown = Footprint(
      id: 'unknown',
      name: '未知时间',
      lat: 31.2,
      lng: 121.4,
    );
    final exact = Footprint(
      id: 'exact',
      name: '精确时间',
      lat: 35.6,
      lng: 139.7,
      visitedAt: DateTime(2024, 1, 2, 3, 4),
    );

    expect(mapMarkerFootprints([unknown, exact]), hasLength(2));
    expect(mapRouteFootprints([unknown, exact]).map((item) => item.id), [
      'exact',
    ]);
  });

  test('year and year-month do not create an arbitrary polyline order', () {
    final year = Footprint(
      id: 'year',
      name: '年份',
      lat: 31.2,
      lng: 121.4,
      timePrecision: TimePrecision.year,
      visitedYear: 2019,
    );
    final month = Footprint(
      id: 'month',
      name: '年月',
      lat: 32.2,
      lng: 120.4,
      timePrecision: TimePrecision.yearMonth,
      visitedYear: 2022,
      visitedMonth: 8,
    );

    expect(mapMarkerFootprints([year, month]), hasLength(2));
    expect(mapRouteFootprints([year, month]), isEmpty);
  });

  test('invalid and zero coordinates never become markers', () {
    final zero = Footprint(id: 'zero', name: 'zero', lat: 0, lng: 0);
    final invalid = Footprint(id: 'invalid', name: 'bad', lat: 91, lng: 0);
    expect(mapMarkerFootprints([zero, invalid]), isEmpty);
  });
}
