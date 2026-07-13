import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';

void main() {
  test('formats every precision without inventing missing date parts', () {
    expect(const FlexibleTime.unknown().label, '时间未知');
    expect(FlexibleTime.year(2019).label, '2019年');
    expect(FlexibleTime.yearMonth(2022, 8).label, '2022年8月');
    expect(FlexibleTime.date(2023, 5, 12).label, '2023年5月12日');
    expect(
      FlexibleTime.exact(DateTime(2024, 7, 8, 16, 35)).label,
      '2024年7月8日 16:35',
    );
    expect(FlexibleTime.year(2019).exact, isNull);
    expect(FlexibleTime.yearMonth(2022, 8).exact, isNull);
    expect(FlexibleTime.date(2023, 5, 12).exact, isNull);
  });

  test('legacy complete photo and footprint times infer exact precision', () {
    final photo = Photo.fromJson({
      'id': 'legacy-photo',
      'path': '/tmp/legacy.jpg',
      'takenAt': '2020-02-03T04:05:00.000',
      'source': 'gallery',
    });
    final footprint = Footprint.fromJson({
      'id': 'legacy-footprint',
      'name': '旧足迹',
      'lat': 31.2,
      'lng': 121.4,
      'visitedAt': '2020-02-03T04:05:00.000',
      'type': 'attraction',
    });

    expect(photo.captureTime.precision, TimePrecision.exact);
    expect(photo.takenAt, DateTime(2020, 2, 3, 4, 5));
    expect(footprint.visitTime.precision, TimePrecision.exact);
    expect(footprint.visitedAt, DateTime(2020, 2, 3, 4, 5));
  });

  test('partial time survives JSON without creating DateTime sentinels', () {
    final photo = Photo(
      id: 'year-month',
      path: '/tmp/photo.jpg',
      timePrecision: TimePrecision.yearMonth,
      takenYear: 2022,
      takenMonth: 8,
    );
    final decodedPhoto = Photo.fromJson(photo.toJson());
    final footprint = Footprint(
      id: 'year-only',
      name: '年份足迹',
      lat: 31.2,
      lng: 121.4,
      timePrecision: TimePrecision.year,
      visitedYear: 2019,
    );
    final decodedFootprint = Footprint.fromJson(footprint.toJson());

    expect(decodedPhoto.captureTime.label, '2022年8月');
    expect(decodedPhoto.takenAt, isNull);
    expect(decodedFootprint.visitTime.label, '2019年');
    expect(decodedFootprint.visitedAt, isNull);
  });

  test('known times sort by real components and unknown stays last', () {
    final values = [
      const FlexibleTime.unknown(),
      FlexibleTime.year(2019),
      FlexibleTime.yearMonth(2022, 8),
      FlexibleTime.exact(DateTime(2024, 1, 2, 3, 4)),
    ]..sort(FlexibleTime.compare);

    expect(values.map((item) => item.label), [
      '2019年',
      '2022年8月',
      '2024年1月2日 03:04',
      '时间未知',
    ]);
  });
}
