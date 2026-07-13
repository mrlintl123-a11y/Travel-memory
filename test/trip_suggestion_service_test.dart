import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/trip_suggestion_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

void main() {
  const service = TripSuggestionService();

  Footprint exact(
    String id,
    DateTime time, {
    double lat = 25.6065,
    double lng = 100.2676,
    String? name,
    String? city = '大理',
    String? region = '云南',
    String? country = '中国',
    String? tripId,
    DateTime? createdAt,
  }) {
    return Footprint(
      id: id,
      name: name ?? id,
      lat: lat,
      lng: lng,
      city: city,
      region: region,
      country: country,
      tripId: tripId,
      visitedAt: time,
      createdAt: createdAt,
    );
  }

  Footprint date(
    String id,
    int year,
    int month,
    int day, {
    double lat = 25.6065,
    double lng = 100.2676,
    String? name,
    String? city = '大理',
    String? region = '云南',
    String? country = '中国',
  }) {
    return Footprint(
      id: id,
      name: name ?? id,
      lat: lat,
      lng: lng,
      city: city,
      region: region,
      country: country,
      timePrecision: TimePrecision.date,
      visitedYear: year,
      visitedMonth: month,
      visitedDay: day,
    );
  }

  Footprint yearMonth(
    String id,
    int year,
    int month, {
    double lat = 25.6065,
    double lng = 100.2676,
    String? name,
    String? city = '大理',
    String? region = '云南',
    String? country = '中国',
  }) {
    return Footprint(
      id: id,
      name: name ?? id,
      lat: lat,
      lng: lng,
      city: city,
      region: region,
      country: country,
      timePrecision: TimePrecision.yearMonth,
      visitedYear: year,
      visitedMonth: month,
    );
  }

  test('Haversine calculator is local, symmetric and geographically plausible',
      () {
    const calculator = HaversineGeoDistanceCalculator();
    final forward = calculator.kilometers(
      lat1: 39.916345,
      lng1: 116.397155,
      lat2: 26.8721,
      lng2: 100.2299,
    );
    final reverse = calculator.kilometers(
      lat1: 26.8721,
      lng1: 100.2299,
      lat2: 39.916345,
      lng2: 116.397155,
    );

    expect(forward, closeTo(reverse, 0.000001));
    expect(forward, inInclusiveRange(1800, 2200));
    expect(
      calculator.kilometers(lat1: 1, lng1: 2, lat2: 1, lng2: 2),
      closeTo(0, 0.000001),
    );
  });

  test('clusters date and exact footprints by true time and GPS order', () {
    final footprints = [
      exact(
        'yulong',
        DateTime(2026, 2, 7, 9),
        lat: 27.1,
        lng: 100.18,
        name: '玉龙雪山',
        city: '丽江',
      ),
      date('dali', 2026, 2, 2, name: '大理古城'),
      exact(
        'lijiang',
        DateTime(2026, 2, 5, 15),
        lat: 26.8721,
        lng: 100.2299,
        name: '丽江古城',
        city: '丽江',
      ),
    ];

    final suggestion = service.buildSuggestions(footprints).single;

    expect(suggestion.orderedFootprintIds, ['dali', 'lijiang', 'yulong']);
    expect(suggestion.unorderedFootprintIds, isEmpty);
    expect(suggestion.placeSequence, ['大理古城', '丽江古城', '玉龙雪山']);
    expect(suggestion.defaultTitle, '2026年2月 · 云南旅行');
    expect(suggestion.startDate, DateTime(2026, 2, 2));
    expect(suggestion.endDate, DateTime(2026, 2, 7, 9));
    expect(suggestion.reasons, isNotEmpty);
  });

  test('breaks a precise cluster after the configurable seven-day gap', () {
    final suggestions = service.buildSuggestions([
      exact('first', DateTime(2026, 1, 1, 8)),
      exact('second', DateTime(2026, 1, 8, 8, 1)),
    ]);

    expect(suggestions, isEmpty);
  });

  test('breaks a cluster when adjacent GPS distance exceeds 500 km', () {
    final suggestions = service.buildSuggestions([
      exact('beijing', DateTime(2026, 2, 1), lat: 39.916, lng: 116.397),
      exact('lijiang', DateTime(2026, 2, 2), lat: 26.8721, lng: 100.2299),
    ]);

    expect(suggestions, isEmpty);
  });

  test('uses the conservative 200 km boundary without region context', () {
    final unstructured = service.buildSuggestions([
      exact(
        'unknown-a',
        DateTime(2026, 3, 1),
        lat: 10,
        lng: 10,
        city: null,
        region: null,
        country: null,
      ),
      exact(
        'unknown-b',
        DateTime(2026, 3, 2),
        lat: 12.25,
        lng: 10,
        city: null,
        region: null,
        country: null,
      ),
    ]);
    final structured = service.buildSuggestions([
      exact(
        'known-a',
        DateTime(2026, 3, 1),
        lat: 10,
        lng: 10,
        city: '甲城',
        region: '甲省',
      ),
      exact(
        'known-b',
        DateTime(2026, 3, 2),
        lat: 12.25,
        lng: 10,
        city: '乙城',
        region: '甲省',
      ),
    ]);

    expect(unstructured, isEmpty);
    expect(structured, hasLength(1));
  });

  test('known different countries always break a cluster', () {
    final suggestions = service.buildSuggestions([
      exact(
        'china',
        DateTime(2026, 4, 1),
        lat: 22.28,
        lng: 114.16,
        country: '中国',
      ),
      exact(
        'japan',
        DateTime(2026, 4, 2),
        lat: 22.29,
        lng: 114.17,
        country: '日本',
      ),
    ]);

    expect(suggestions, isEmpty);
  });

  test('an unknown-country point cannot bridge two known countries', () {
    final suggestions = service.buildSuggestions([
      exact(
        'china',
        DateTime(2026, 4, 1),
        lat: 22.28,
        lng: 114.16,
        country: '中国',
      ),
      exact(
        'unknown-country',
        DateTime(2026, 4, 2),
        lat: 22.29,
        lng: 114.17,
        country: null,
      ),
      exact(
        'japan',
        DateTime(2026, 4, 3),
        lat: 22.3,
        lng: 114.18,
        country: '日本',
      ),
    ]);

    expect(
      suggestions.any(
        (item) =>
            item.footprintIds.contains('china') &&
            item.footprintIds.contains('japan'),
      ),
      isFalse,
    );
  });

  test('excludes footprints linked through either side of formal trips', () {
    final linkedTrip = Trip(
      id: 'formal-trip',
      title: '已有行程',
      startDate: DateTime(2026, 5, 1),
      endDate: DateTime(2026, 5, 3),
      footprintIds: const ['linked-from-trip'],
    );
    final suggestions = service.buildSuggestions(
      [
        exact('linked-from-footprint', DateTime(2026, 5, 1), tripId: 'other'),
        exact('linked-from-trip', DateTime(2026, 5, 2)),
        exact('free-a', DateTime(2026, 5, 3)),
        exact('free-b', DateTime(2026, 5, 4)),
      ],
      existingTrips: [linkedTrip],
    );

    expect(suggestions, hasLength(1));
    expect(suggestions.single.footprintIds, ['free-a', 'free-b']);
  });

  test('year and unknown never participate and createdAt never fills time', () {
    final yearOnly = Footprint(
      id: 'year',
      name: '只知年份',
      lat: 25.61,
      lng: 100.27,
      timePrecision: TimePrecision.year,
      visitedYear: 2026,
      createdAt: DateTime(2026, 6, 1),
    );
    final unknown = Footprint(
      id: 'unknown',
      name: '时间未知',
      lat: 25.62,
      lng: 100.28,
      createdAt: DateTime(2026, 6, 2),
    );
    final oldVisit = exact(
      'old-visit',
      DateTime(2010, 1, 1),
      createdAt: DateTime(2026, 6, 3),
    );
    final newVisit = exact(
      'new-visit',
      DateTime(2026, 1, 1),
      createdAt: DateTime(2026, 6, 4),
    );

    expect(
      service.buildSuggestions([yearOnly, unknown, oldVisit, newVisit]),
      isEmpty,
    );
  });

  test('year-month-only footprints stay unordered and do not invent a date',
      () {
    final suggestion = service.buildSuggestions([
      yearMonth('month-a', 2026, 8, name: '大理'),
      yearMonth(
        'month-b',
        2026,
        8,
        lat: 26.8721,
        lng: 100.2299,
        name: '丽江',
        city: '丽江',
      ),
    ]).single;

    expect(suggestion.timeLabel, '2026年8月');
    expect(suggestion.startDate, isNull);
    expect(suggestion.endDate, isNull);
    expect(suggestion.orderedFootprintIds, isEmpty);
    expect(suggestion.placeSequence, isEmpty);
    expect(suggestion.unorderedFootprintIds, ['month-a', 'month-b']);
    expect(suggestion.unorderedPlaces, ['大理', '丽江']);
    expect(
      suggestion.reasons,
      contains('包含 2 个仅知年月的足迹，未推断组内时间顺序'),
    );
  });

  test('year-month records only join the same month within 300 km', () {
    final suggestions = service.buildSuggestions([
      yearMonth('aug-near', 2026, 8, lat: 10, lng: 10),
      yearMonth('sep-near', 2026, 9, lat: 10.1, lng: 10),
      yearMonth('aug-far', 2026, 8, lat: 13.1, lng: 10),
    ]);

    expect(suggestions, isEmpty);
  });

  test('same-month partial time can join but never changes known route order',
      () {
    final suggestion = service.buildSuggestions([
      exact('ordered', DateTime(2026, 9, 12, 14), name: '丽江古城'),
      yearMonth(
        'unordered',
        2026,
        9,
        lat: 27.1,
        lng: 100.18,
        name: '玉龙雪山',
        city: '丽江',
      ),
    ]).single;

    expect(suggestion.orderedFootprintIds, ['ordered']);
    expect(suggestion.unorderedFootprintIds, ['unordered']);
    expect(suggestion.placeSequence, ['丽江古城']);
    expect(suggestion.unorderedPlaces, ['玉龙雪山']);
    expect(suggestion.timeLabel, '2026年9月');
    expect(suggestion.startDate, DateTime(2026, 9, 12, 14));
    expect(suggestion.endDate, DateTime(2026, 9, 12, 14));
  });

  test('minimum footprint threshold is centralized in config', () {
    const stricter = TripSuggestionService(
      config: TripSuggestionConfig(minimumFootprints: 3),
    );
    final two = [
      exact('one', DateTime(2026, 10, 1)),
      exact('two', DateTime(2026, 10, 2)),
    ];
    final three = [...two, exact('three', DateTime(2026, 10, 3))];

    expect(stricter.buildSuggestions(two), isEmpty);
    expect(stricter.buildSuggestions(three), hasLength(1));
  });

  test('building suggestions is pure and leaves inputs unchanged', () {
    final footprints = [
      exact('pure-a', DateTime(2026, 11, 1)),
      exact('pure-b', DateTime(2026, 11, 2)),
    ];
    final trip = Trip(
      id: 'existing',
      title: '已有行程',
      startDate: DateTime(2025, 1, 1),
      endDate: DateTime(2025, 1, 2),
    );
    final beforeFootprints = jsonEncode(
      footprints.map((item) => item.toJson()).toList(),
    );
    final beforeTrip = jsonEncode(trip.toJson());

    final first = service.buildSuggestions(footprints, existingTrips: [trip]);
    final second = service.buildSuggestions(
      footprints.reversed,
      existingTrips: [trip],
    );

    expect(
      jsonEncode(footprints.map((item) => item.toJson()).toList()),
      beforeFootprints,
    );
    expect(jsonEncode(trip.toJson()), beforeTrip);
    expect(first.single.id, second.single.id);
    expect(first.single.footprintIds.toSet(), {'pure-a', 'pure-b'});
  });
}
