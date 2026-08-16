import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/core/services/footprint_route_service.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/core/services/travel_playback_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

void main() {
  const service = TravelPlaybackService();

  group('buildSnapshot scope and trip identity', () {
    test('explicit Trip succeeds and exposes immutable IDs', () {
      final footprints = [_footprint('a'), _footprint('b')];
      final trips = [
        _trip('trip', ['a', 'b']),
      ];
      final result = _build(
        service,
        footprints: footprints,
        trips: trips,
        orderedIds: ['b', 'a'],
      );

      expect(result.isSuccess, isTrue);
      expect(result.snapshot!.tripId, 'trip');
      expect(result.snapshot!.orderedPlayableIds, ['b', 'a']);
      expect(result.snapshot!.playableCount, 2);
      expect(
        () => result.snapshot!.orderedPlayableIds.add('c'),
        throwsUnsupportedError,
      );
      expect(() => result.orderedPlayableIds.clear(), throwsUnsupportedError);
    });

    test('global scope is rejected', () {
      final result = _build(
        service,
        footprints: [_footprint('a'), _footprint('b')],
        trips: [
          _trip('trip', ['a', 'b']),
        ],
        orderedIds: ['a', 'b'],
        scope: FootprintNavigationScope.global(),
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.invalidRequestedScope,
      );
    });

    test('inferred Trip scope is rejected', () {
      final result = _build(
        service,
        footprints: [_footprint('a'), _footprint('b')],
        trips: [
          _trip('trip', ['a', 'b']),
        ],
        orderedIds: ['a', 'b'],
        scope: FootprintNavigationScope.trip(
          tripId: 'trip',
          label: 'Trip',
          origin: FootprintNavigationScopeOrigin.inferredTrip,
        ),
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.invalidRequestedScope,
      );
    });

    test('Trip ID mismatch is rejected', () {
      final result = _build(
        service,
        requestedTripId: 'other',
        footprints: [_footprint('a'), _footprint('b')],
        trips: [
          _trip('trip', ['a', 'b']),
        ],
        orderedIds: ['a', 'b'],
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.invalidRequestedScope,
      );
    });

    test('missing Trip returns tripNotFound', () {
      final result = _build(
        service,
        footprints: const [],
        trips: const [],
        orderedIds: const [],
      );
      expect(result.failure, TravelPlaybackSnapshotFailure.tripNotFound);
    });

    test('duplicate requested Trip returns ambiguousTrip', () {
      final trips = [_trip('trip', const []), _trip('trip', const [])];
      final result = _build(
        service,
        footprints: const [],
        trips: trips,
        orderedIds: const [],
      );
      expect(result.failure, TravelPlaybackSnapshotFailure.ambiguousTrip);
    });

    test('inconsistent relationship index invalidates Trip identity', () {
      final trip = _trip('trip', const []);
      final result = service.buildSnapshot(
        requestedTripId: 'trip',
        navigationResult: _navigation(['a', 'b']),
        footprints: const [],
        trips: [trip],
        relationshipIndex: FootprintTripRelationshipIndex.build(
          footprints: const [],
          trips: [trip, trip],
        ),
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.invalidTripRelationship,
      );
    });
  });

  group('buildSnapshot filtering and ordering', () {
    test('relationship-invalid Footprint is excluded, not fatal', () {
      final footprints = [
        _footprint('a'),
        _footprint('b'),
        _footprint('ambiguous'),
      ];
      final trips = [
        _trip('trip', ['a', 'b', 'ambiguous']),
        _trip('other', ['ambiguous']),
      ];
      final result = _build(
        service,
        footprints: footprints,
        trips: trips,
        orderedIds: ['a', 'ambiguous', 'b'],
      );

      expect(result.orderedPlayableIds, ['a', 'b']);
      expect(result.excludedRelationshipInvalidCount, 1);
    });

    test('missing Trip reference is relationship-invalid exclusion', () {
      final result = _build(
        service,
        footprints: [_footprint('a'), _footprint('b')],
        trips: [
          _trip('trip', ['a', 'missing', 'b']),
        ],
        orderedIds: ['a', 'b'],
      );
      expect(result.isSuccess, isTrue);
      expect(result.excludedRelationshipInvalidCount, 1);
    });

    test('invalid coordinate is excluded before time classification', () {
      final footprints = [
        _footprint('a'),
        _footprint('invalid', lat: 91, time: FlexibleTime.year(2024)),
        _footprint('b'),
      ];
      final result = _build(
        service,
        footprints: footprints,
        trips: [
          _trip('trip', ['a', 'invalid', 'b']),
        ],
        orderedIds: ['a', 'invalid', 'b'],
      );
      expect(result.orderedPlayableIds, ['a', 'b']);
      expect(result.excludedInvalidCoordinateCount, 1);
      expect(result.excludedPartialCount, 0);
    });

    test('date and exact stay, partial and unknown are excluded', () {
      final footprints = [
        _footprint('date', time: FlexibleTime.date(2024, 1, 1)),
        _footprint(
          'exact',
          time: FlexibleTime.exact(DateTime(2024, 1, 1, 9)),
        ),
        _footprint('year', time: FlexibleTime.year(2024)),
        _footprint('month', time: FlexibleTime.yearMonth(2024, 2)),
        _footprint('unknown', time: const FlexibleTime.unknown()),
      ];
      final ids = footprints.map((item) => item.id).toList();
      final result = _build(
        service,
        footprints: footprints,
        trips: [_trip('trip', ids)],
        orderedIds: ids,
      );
      expect(result.orderedPlayableIds, ['date', 'exact']);
      expect(result.excludedPartialCount, 2);
      expect(result.excludedUnknownCount, 1);
    });

    test('malformed stored date is classified once as unknown', () {
      final malformed = Footprint(
        id: 'malformed',
        name: 'malformed',
        lat: 1,
        lng: 1,
        tripId: 'trip',
        timePrecision: TimePrecision.date,
        visitedYear: 2024,
        visitedMonth: 2,
        visitedDay: 31,
      );
      final footprints = [_footprint('a'), malformed, _footprint('b')];
      final result = _build(
        service,
        footprints: footprints,
        trips: [
          _trip('trip', ['a', 'malformed', 'b']),
        ],
        orderedIds: ['a', 'malformed', 'b'],
      );
      expect(result.excludedUnknownCount, 1);
      expect(result.excludedPartialCount, 0);
      expect(result.playableCount, 2);
    });

    test('classification priority prevents duplicate exclusion counts', () {
      final invalidRelationship = Footprint(
        id: 'bad',
        name: 'bad',
        lat: 100,
        lng: 1,
        tripId: 'other',
        timePrecision: TimePrecision.unknown,
      );
      final footprints = [
        _footprint('a'),
        invalidRelationship,
        _footprint('b'),
      ];
      final result = _build(
        service,
        footprints: footprints,
        trips: [
          _trip('trip', ['a', 'bad', 'b']),
        ],
        orderedIds: ['a', 'bad', 'b'],
      );
      expect(result.excludedRelationshipInvalidCount, 1);
      expect(result.excludedInvalidCoordinateCount, 0);
      expect(result.excludedPartialCount, 0);
      expect(result.excludedUnknownCount, 0);
    });

    test('zero playable items has typed failure', () {
      final result = _build(
        service,
        footprints: [_footprint('year', time: FlexibleTime.year(2020))],
        trips: [
          _trip('trip', ['year']),
        ],
        orderedIds: ['year'],
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.noPlayableFootprints,
      );
      expect(result.playableCount, 0);
    });

    test('one playable item has typed failure but reports candidate', () {
      final result = _build(
        service,
        footprints: [_footprint('only')],
        trips: [
          _trip('trip', ['only']),
        ],
        orderedIds: ['only'],
      );
      expect(
        result.failure,
        TravelPlaybackSnapshotFailure.insufficientPlayableFootprints,
      );
      expect(result.orderedPlayableIds, ['only']);
    });

    test('N items preserve Navigation order, including same-day order', () {
      final ids = ['same-z', 'same-a', 'later', 'early'];
      final footprints = [
        for (final id in ids)
          _footprint(id, time: FlexibleTime.date(2024, 1, 1)),
      ];
      final result = _build(
        service,
        footprints: footprints.reversed,
        trips: [_trip('trip', ids.reversed.toList())],
        orderedIds: ids,
      );
      expect(result.orderedPlayableIds, ids);
    });

    test('random repository order never changes snapshot order', () {
      final ids = List.generate(40, (index) => 'id-$index');
      final footprints = [for (final id in ids) _footprint(id)];
      final expectedOrder = ids.reversed.toList();
      final random = Random(4402);
      for (var iteration = 0; iteration < 30; iteration++) {
        final shuffled = [...footprints]..shuffle(random);
        final result = _build(
          service,
          footprints: shuffled,
          trips: [_trip('trip', ids)],
          orderedIds: expectedOrder,
        );
        expect(result.orderedPlayableIds, expectedOrder);
      }
    });

    for (final size in [100, 500, 1000]) {
      test('$size playable IDs build without another ordering source', () {
        final ids = List.generate(size, (index) => 'build-$index');
        final footprints = [for (final id in ids) _footprint(id)];
        final navigationOrder = ids.reversed.toList();
        final result = _build(
          service,
          footprints: footprints,
          trips: [_trip('trip', ids)],
          orderedIds: navigationOrder,
        );
        expect(result.isSuccess, isTrue);
        expect(result.orderedPlayableIds, navigationOrder);
      });
    }
  });

  group('reconcileSnapshot', () {
    test('does not add new IDs or reorder retained IDs', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['c', 'a', 'b']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['new', 'b', 'c'],
        ),
        navigationCurrentId: 'c',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.retainedIds, ['c', 'b']);
      expect(result.removedIds, ['a']);
      expect(
        result.disposition,
        TravelPlaybackReconcileDisposition.continueCurrentDwell,
      );
    });

    test('current removal selects the next surviving resume anchor', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'c'],
        ),
        navigationCurrentId: 'b',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.currentWasRemoved, isTrue);
      expect(result.removedCurrentOriginalIndex, 1);
      expect(result.normalizedResumeIndex, 1);
      expect(result.retainedIds[1], 'c');
      expect(
        result.disposition,
        TravelPlaybackReconcileDisposition.pauseResumable,
      );
    });

    test('removed last current falls back to its nearest predecessor', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'b'],
        ),
        navigationCurrentId: 'c',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.currentWasRemoved, isTrue);
      expect(result.removedCurrentOriginalIndex, 2);
      expect(result.normalizedResumeIndex, 1);
      expect(result.retainedIds[result.normalizedResumeIndex!], 'b');
    });

    test('removed current skips multiple invalid successors', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c', 'd']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'd'],
        ),
        navigationCurrentId: 'b',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.removedCurrentOriginalIndex, 1);
      expect(result.normalizedResumeIndex, 1);
      expect(result.retainedIds[result.normalizedResumeIndex!], 'd');
    });

    test('removed current uses predecessor when it is the only survivor', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a']),
        navigationCurrentId: 'b',
        pendingNextIndex: null,
        resumeIndex: 2,
      );
      expect(result.normalizedResumeIndex, 0);
      expect(result.retainedIds.single, 'a');
    });

    test('next removal keeps current and normalizes indexes by ID', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a', 'c']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.currentWasRemoved, isFalse);
      expect(result.normalizedResumeIndex, 0);
      expect(result.retainedIds, ['a', 'c']);
    });

    test('pending target removal resolves only a later successor', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c', 'd']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a', 'd']),
        navigationCurrentId: 'a',
        pendingNextIndex: 1,
        resumeIndex: 0,
      );
      expect(result.pendingTargetWasRemoved, isTrue);
      expect(result.retargetedPendingIndex, 1);
      expect(result.retainedIds[result.retargetedPendingIndex!], 'd');
      expect(
        result.disposition,
        TravelPlaybackReconcileDisposition.retargetPendingSelection,
      );
    });

    test('single degradation and empty session are typed', () {
      final single = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      final empty = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: const []),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(
        single.disposition,
        TravelPlaybackReconcileDisposition.degradedToSingle,
      );
      expect(
        empty.disposition,
        TravelPlaybackReconcileDisposition.sessionEmpty,
      );
      expect(empty.normalizedResumeIndex, isNull);
    });

    test('Trip invalidation removes the full session', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'b'],
          tripIsValid: false,
        ),
        navigationCurrentId: 'a',
        pendingNextIndex: 1,
        resumeIndex: 0,
      );
      expect(result.retainedIds, isEmpty);
      expect(result.removedIds, ['a', 'b']);
      expect(
        result.disposition,
        TravelPlaybackReconcileDisposition.tripInvalidated,
      );
    });

    test('coordinate change is a resumable typed fact', () {
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'b'],
          currentCoordinatesChanged: true,
        ),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.currentCoordinatesChanged, isTrue);
      expect(
        result.disposition,
        TravelPlaybackReconcileDisposition.pauseResumable,
      );
    });

    test('Snapshot copies its source list before external mutation', () {
      final source = ['a', 'b', 'c'];
      final snapshot = TravelPlaybackSnapshot(
        tripId: 'trip',
        orderedPlayableIds: source,
      );
      source
        ..clear()
        ..add('mutated');

      expect(snapshot.orderedPlayableIds, ['a', 'b', 'c']);
      final result = service.reconcileSnapshot(
        snapshot: snapshot,
        validity: TravelPlaybackValidityFacts(
          stillPlayableIds: ['a', 'b', 'c'],
        ),
        navigationCurrentId: 'b',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      expect(result.retainedIds, ['a', 'b', 'c']);
      expect(result.normalizedResumeIndex, 1);
    });

    test('resolveResumeIndex prefers current then clamps stored anchor', () {
      expect(
        service.resolveResumeIndex(
          orderedPlayableIds: ['a', 'b', 'c'],
          navigationCurrentId: 'b',
          resumeIndex: 99,
        ),
        1,
      );
      expect(
        service.resolveResumeIndex(
          orderedPlayableIds: ['a', 'b', 'c'],
          navigationCurrentId: 'outside',
          resumeIndex: 99,
        ),
        2,
      );
      expect(
        service.resolveResumeIndex(
          orderedPlayableIds: const [],
          navigationCurrentId: null,
          resumeIndex: 0,
        ),
        isNull,
      );
    });

    for (final size in [100, 500, 1000]) {
      test('$size IDs reconcile in original order', () {
        final ids = List.generate(size, (index) => 'id-$index');
        final retainedSet = {
          for (var index = 0; index < size; index += 2) ids[index],
          'new-id',
        };
        final result = service.reconcileSnapshot(
          snapshot: _snapshot(ids),
          validity: TravelPlaybackValidityFacts(
            stillPlayableIds: retainedSet,
          ),
          navigationCurrentId: ids.first,
          pendingNextIndex: null,
          resumeIndex: 0,
        );
        expect(result.retainedIds, [
          for (var index = 0; index < size; index += 2) ids[index],
        ]);
        expect(result.retainedIds, isNot(contains('new-id')));
      });
    }
  });
}

TravelPlaybackSnapshotBuildResult _build(
  TravelPlaybackService service, {
  String requestedTripId = 'trip',
  required Iterable<Footprint> footprints,
  required Iterable<Trip> trips,
  required Iterable<String> orderedIds,
  FootprintNavigationScope? scope,
}) {
  final footprintList = footprints.toList();
  final tripList = trips.toList();
  return service.buildSnapshot(
    requestedTripId: requestedTripId,
    navigationResult: _navigation(orderedIds, scope: scope),
    footprints: footprintList,
    trips: tripList,
    relationshipIndex: FootprintTripRelationshipIndex.build(
      footprints: footprintList,
      trips: tripList,
    ),
  );
}

FootprintNavigationResult _navigation(
  Iterable<String> orderedIds, {
  FootprintNavigationScope? scope,
}) {
  return FootprintNavigationResult(
    scope: scope ??
        FootprintNavigationScope.trip(
          tripId: 'trip',
          label: 'Trip',
          origin: FootprintNavigationScopeOrigin.explicitTrip,
        ),
    orderedFootprintIds: orderedIds,
    groupByFootprintId: const {},
    sortKeyByFootprintId: const {},
    currentFootprintId: null,
    currentIndex: null,
    diagnostics: const [],
  );
}

TravelPlaybackSnapshot _snapshot(List<String> ids) {
  return TravelPlaybackSnapshot(tripId: 'trip', orderedPlayableIds: ids);
}

Footprint _footprint(
  String id, {
  FlexibleTime? time,
  double lat = 1,
  double lng = 1,
  String tripId = 'trip',
}) {
  return Footprint(
    id: id,
    name: id,
    lat: lat,
    lng: lng,
    tripId: tripId,
  ).withVisitTime(time ?? FlexibleTime.date(2024, 1, 1));
}

Trip _trip(String id, List<String> footprintIds) {
  return Trip(
    id: id,
    title: id,
    startDate: DateTime(2024),
    endDate: DateTime(2024, 1, 2),
    footprintIds: footprintIds,
  );
}
