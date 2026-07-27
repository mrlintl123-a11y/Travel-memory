import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_route_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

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
    final nan = Footprint(id: 'nan', name: 'nan', lat: double.nan, lng: 1);
    final infinity = Footprint(
      id: 'infinity',
      name: 'infinity',
      lat: 1,
      lng: double.infinity,
    );
    expect(mapMarkerFootprints([zero, invalid, nan, infinity]), isEmpty);
  });

  test('global route groups never connect different Trips', () {
    final footprints = [
      _routeFootprint('b-late', 'trip-b', DateTime(2024, 1, 3)),
      _routeFootprint('a-late', 'trip-a', DateTime(2024, 1, 2)),
      _routeFootprint('b-early', 'trip-b', DateTime(2024, 1, 1)),
      _routeFootprint('a-early', 'trip-a', DateTime(2024, 1, 1)),
    ];
    final trips = [
      _routeTrip('trip-b', ['b-late', 'b-early']),
      _routeTrip('trip-a', ['a-late', 'a-early']),
    ];

    final groups = mapFootprintRouteGroups(
      footprints: footprints,
      trips: trips,
    );

    expect(groups.map((group) => group.tripId), ['trip-a', 'trip-b']);
    expect(groups[0].orderedFootprintIds, ['a-early', 'a-late']);
    expect(groups[1].orderedFootprintIds, ['b-early', 'b-late']);
  });

  test('Trip route scope returns only the requested Trip', () {
    final groups = mapFootprintRouteGroups(
      footprints: [
        _routeFootprint('a', 'trip-a', DateTime(2024, 1, 1)),
        _routeFootprint('b', 'trip-b', DateTime(2024, 1, 2)),
      ],
      trips: [
        _routeTrip('trip-a', ['a']),
        _routeTrip('trip-b', ['b']),
      ],
      tripId: 'trip-b',
    );

    expect(groups, hasLength(1));
    expect(groups.single.tripId, 'trip-b');
    expect(groups.single.orderedFootprintIds, ['b']);
  });

  test('unassigned, partial, unknown and broken links do not create routes',
      () {
    final date = Footprint(
      id: 'date',
      name: 'date',
      lat: 1,
      lng: 1,
      tripId: 'trip',
      timePrecision: TimePrecision.date,
      visitedYear: 2024,
      visitedMonth: 1,
      visitedDay: 1,
    );
    final partial = Footprint(
      id: 'partial',
      name: 'partial',
      lat: 2,
      lng: 2,
      tripId: 'trip',
      timePrecision: TimePrecision.yearMonth,
      visitedYear: 2024,
      visitedMonth: 2,
    );
    final unknown = Footprint(
      id: 'unknown',
      name: 'unknown',
      lat: 3,
      lng: 3,
      tripId: 'trip',
    );
    final unassigned = Footprint(
      id: 'unassigned',
      name: 'unassigned',
      lat: 4,
      lng: 4,
      visitedAt: DateTime(2024),
    );
    final broken = Footprint(
      id: 'broken',
      name: 'broken',
      lat: 5,
      lng: 5,
      tripId: 'trip',
      visitedAt: DateTime(2024),
    );

    final groups = mapFootprintRouteGroups(
      footprints: [date, partial, unknown, unassigned, broken],
      trips: [
        _routeTrip(
          'trip',
          ['date', 'partial', 'unknown'],
        ),
      ],
    );

    expect(groups, hasLength(1));
    expect(groups.single.orderedFootprintIds, ['date']);
  });

  test('same route time uses stable ID and rejects duplicate identity', () {
    final time = DateTime(2024, 1, 1, 8);
    final groups = mapFootprintRouteGroups(
      footprints: [
        _routeFootprint('z', 'trip', time),
        _routeFootprint('a', 'trip', time),
        _routeFootprint('duplicate', 'trip', time),
        _routeFootprint('duplicate', 'trip', time),
      ],
      trips: [
        _routeTrip(
          'trip',
          ['z', 'a', 'duplicate'],
        ),
      ],
    );

    expect(groups.single.orderedFootprintIds, ['a', 'z']);
  });

  test('ambiguous Trip claim is excluded from global and Trip routes', () {
    final ambiguous = _routeFootprint(
      'ambiguous',
      'trip-a',
      DateTime(2024, 1, 1),
    );
    final trips = [
      _routeTrip('trip-a', ['ambiguous']),
      _routeTrip('trip-b', ['ambiguous']),
    ];

    final global = mapFootprintRouteGroups(
      footprints: [ambiguous],
      trips: trips,
    );
    final tripA = mapFootprintRouteGroups(
      footprints: [ambiguous],
      trips: trips,
      tripId: 'trip-a',
    );
    final tripB = mapFootprintRouteGroups(
      footprints: [ambiguous],
      trips: trips,
      tripId: 'trip-b',
    );

    expect(global, isEmpty);
    expect(tripA, isEmpty);
    expect(tripB, isEmpty);
  });

  test('three-Trip claims are deterministic and recover when unique', () {
    final time = DateTime(2024, 1, 1);
    final footprints = [
      _routeFootprint('ambiguous', 'trip-a', time),
      _routeFootprint('a-only', 'trip-a', time),
      _routeFootprint('b-only', 'trip-b', time),
      _routeFootprint('c-only', 'trip-c', time),
    ];
    final baseClaims = <String, List<String>>{
      'trip-a': ['ambiguous', 'a-only'],
      'trip-b': ['ambiguous', 'b-only'],
      'trip-c': ['ambiguous', 'c-only'],
    };
    List<Trip> shuffledTrips(Random random) {
      return [
        for (final entry in baseClaims.entries)
          _routeTrip(entry.key, [...entry.value]..shuffle(random)),
      ]..shuffle(random);
    }

    final expected = mapFootprintRouteGroups(
      footprints: footprints,
      trips: shuffledTrips(Random(1)),
    ).map((group) => group.toJson()).toList();
    final random = Random(810);
    for (var iteration = 0; iteration < 100; iteration++) {
      final shuffledFootprints = [...footprints]..shuffle(random);
      final actual = mapFootprintRouteGroups(
        footprints: shuffledFootprints,
        trips: shuffledTrips(random),
      ).map((group) => group.toJson()).toList();
      expect(actual, expected, reason: 'route shuffle $iteration');
    }

    final recovered = mapFootprintRouteGroups(
      footprints: footprints,
      trips: [
        _routeTrip('trip-a', ['ambiguous', 'a-only']),
        _routeTrip('trip-b', ['b-only']),
        _routeTrip('trip-c', ['c-only']),
      ],
      tripId: 'trip-a',
    );
    expect(recovered.single.orderedFootprintIds, ['a-only', 'ambiguous']);
    expect(() => recovered.add(recovered.single), throwsUnsupportedError);
  });
}

Footprint _routeFootprint(String id, String tripId, DateTime time) {
  return Footprint(
    id: id,
    name: id,
    lat: 1,
    lng: 1,
    tripId: tripId,
    visitedAt: time,
  );
}

Trip _routeTrip(String id, List<String> footprintIds) {
  return Trip(
    id: id,
    title: id,
    startDate: DateTime(2020),
    endDate: DateTime(2020, 1, 2),
    footprintIds: footprintIds,
  );
}
