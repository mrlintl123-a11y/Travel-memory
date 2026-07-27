import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/core/services/footprint_navigation_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

void main() {
  const service = FootprintNavigationService();

  group('deterministic three-stage ordering', () {
    test('repository order does not affect result across 100 shuffles', () {
      final footprints = [
        _footprint(
          'exact',
          name: 'Exact',
          time: FlexibleTime.exact(DateTime(2024, 1, 2, 8)),
          tripId: 'trip-b',
        ),
        _footprint(
          'date',
          name: 'Date',
          time: FlexibleTime.date(2024, 1, 2),
          tripId: 'trip-b',
        ),
        _footprint(
          'month',
          name: 'Month',
          time: FlexibleTime.yearMonth(2023, 5),
          tripId: 'trip-a',
        ),
        _footprint(
          'year',
          name: 'Year',
          time: FlexibleTime.year(2023),
          tripId: 'trip-a',
        ),
        _footprint('unknown-b', name: 'beta'),
        _footprint('unknown-a', name: 'Alpha'),
      ];
      final trips = [
        _trip('trip-a', ['month', 'year']),
        _trip('trip-b', ['exact', 'date']),
      ];
      final expected = service
          .startSession(
            footprints: footprints,
            trips: trips,
            selectedFootprintId: 'unknown-a',
          )
          .toJson();
      final expectedExplicit = service
          .startSession(
            footprints: footprints,
            trips: trips,
            selectedFootprintId: 'date',
            explicitTripId: 'trip-b',
          )
          .toJson();

      final random = Random(412);
      for (var iteration = 0; iteration < 100; iteration++) {
        final shuffledFootprints = [...footprints]..shuffle(random);
        final shuffledTrips = [...trips]..shuffle(random);
        final actual = service
            .startSession(
              footprints: shuffledFootprints,
              trips: shuffledTrips,
              selectedFootprintId: 'unknown-a',
            )
            .toJson();
        expect(actual, expected, reason: 'shuffle $iteration');
        final actualExplicit = service
            .startSession(
              footprints: shuffledFootprints,
              trips: shuffledTrips,
              selectedFootprintId: 'date',
              explicitTripId: 'trip-b',
            )
            .toJson();
        expect(
          actualExplicit,
          expectedExplicit,
          reason: 'explicit shuffle $iteration',
        );
      }
    });

    test('orders dated, partial and unknown groups by their honest keys', () {
      final result = service.startSession(
        footprints: [
          _footprint(
            'exact-late',
            time: FlexibleTime.exact(DateTime(2024, 2, 3, 18)),
          ),
          _footprint(
            'exact-early',
            time: FlexibleTime.exact(DateTime(2024, 2, 3, 8)),
          ),
          _footprint(
            'date-b',
            time: FlexibleTime.date(2024, 2, 3),
          ),
          _footprint(
            'date-a',
            time: FlexibleTime.date(2024, 2, 3),
          ),
          _footprint(
            'month-12',
            time: FlexibleTime.yearMonth(2022, 12),
          ),
          _footprint(
            'year-2022',
            time: FlexibleTime.year(2022),
          ),
          _footprint(
            'month-01',
            time: FlexibleTime.yearMonth(2022, 1),
          ),
          _footprint(
            'month-01-b',
            time: FlexibleTime.yearMonth(2022, 1),
          ),
          _footprint('unknown-z', name: ' zulu '),
          _footprint('unknown-b', name: 'ALPHA'),
          _footprint('unknown-a', name: 'alpha'),
        ],
        trips: const [],
      );

      expect(result.orderedFootprintIds, [
        'date-a',
        'date-b',
        'exact-early',
        'exact-late',
        'month-01',
        'month-01-b',
        'month-12',
        'year-2022',
        'unknown-a',
        'unknown-b',
        'unknown-z',
      ]);
      expect(
        result.groupByFootprintId.values,
        [
          ...List.filled(4, FootprintNavigationTimeGroup.dated),
          ...List.filled(4, FootprintNavigationTimeGroup.partialDate),
          ...List.filled(3, FootprintNavigationTimeGroup.unknown),
        ],
      );
    });

    test('sort keys never invent missing time components', () {
      final result = service.startSession(
        footprints: [
          _footprint('year', time: FlexibleTime.year(2020)),
          _footprint(
            'month',
            time: FlexibleTime.yearMonth(2021, 7),
          ),
          _footprint('unknown-a', name: 'same', createdAt: DateTime(2000)),
          _footprint('unknown-b', name: 'same', createdAt: DateTime(1900)),
          _footprint('unknown-c', name: 'same', createdAt: DateTime(2099)),
        ],
        trips: const [],
      );

      final year = result.sortKeyByFootprintId['year']!;
      final month = result.sortKeyByFootprintId['month']!;
      final unknown = result.sortKeyByFootprintId['unknown-a']!;
      expect(
        (year.year, year.month, year.day, year.exact),
        (2020, null, null, null),
      );
      expect(
        (month.year, month.month, month.day, month.exact),
        (2021, 7, null, null),
      );
      expect(
        (unknown.year, unknown.month, unknown.day, unknown.exact),
        (null, null, null, null),
      );
      expect(
        result.orderedFootprintIds.sublist(2),
        ['unknown-a', 'unknown-b', 'unknown-c'],
        reason: 'createdAt must not participate in unknown ordering',
      );
    });

    test('unknown titles use trim, case-folding, NFC and stable ID tie-break',
        () {
      final longTitle = '界' * 20000;
      final result = service.startSession(
        footprints: [
          _footprint('nfd-z', name: ' e\u0301 '),
          _footprint('nfc-a', name: 'É'),
          _footprint('case-z', name: 'ALPHA'),
          _footprint('case-a', name: 'alpha'),
          _footprint('empty', name: '   '),
          _footprint('long', name: longTitle),
        ],
        trips: const [],
      );

      expect(
        result.sortKeyByFootprintId['nfd-z']!.normalizedTitle,
        result.sortKeyByFootprintId['nfc-a']!.normalizedTitle,
      );
      expect(
        result.orderedFootprintIds.indexOf('case-a'),
        lessThan(result.orderedFootprintIds.indexOf('case-z')),
      );
      expect(
        result.orderedFootprintIds.indexOf('nfc-a'),
        lessThan(result.orderedFootprintIds.indexOf('nfd-z')),
      );
      expect(result.orderedFootprintIds, containsAll(['empty', 'long']));
    });
  });

  group('scope resolution and direct selection', () {
    final fixtures = [
      _footprint(
        'a',
        tripId: 'trip-a',
        time: FlexibleTime.date(2020, 1, 1),
      ),
      _footprint(
        'b',
        tripId: 'trip-b',
        time: FlexibleTime.date(2020, 1, 2),
      ),
      _footprint(
        'free',
        time: FlexibleTime.date(2020, 1, 3),
      ),
    ];
    final trips = [
      _trip('trip-a', ['a'], title: '行程 A'),
      _trip('trip-b', ['b'], title: '行程 B'),
    ];

    test('valid explicit Trip has highest priority', () {
      final result = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
        explicitTripId: 'trip-b',
      );

      expect(result.scope.kind, FootprintNavigationScopeKind.trip);
      expect(result.scope.origin, FootprintNavigationScopeOrigin.explicitTrip);
      expect(result.scope.tripId, 'trip-b');
      expect(result.scope.label, '行程 B');
      expect(result.orderedFootprintIds, ['b']);
      expect(result.currentFootprintId, isNull);
      expect(
        result.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.outsideScope,
      );
    });

    test('selection infers valid Trip and invalid explicit ID does not', () {
      final inferred = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
      );
      final invalidExplicit = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
        explicitTripId: 'missing',
      );

      expect(
        inferred.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(inferred.orderedFootprintIds, ['a']);
      expect(
        invalidExplicit.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(
        invalidExplicit.diagnostics.map((issue) => issue.code),
        contains(FootprintNavigationValidationCode.invalidExplicitTrip),
      );
    });

    test('unassigned or invalid relationship resolves global', () {
      final invalidRelation = _footprint(
        'bad-link',
        tripId: 'trip-a',
        time: FlexibleTime.date(2020, 1, 4),
      );
      final unassigned = service.startSession(
        footprints: [...fixtures, invalidRelation],
        trips: trips,
        selectedFootprintId: 'free',
      );
      final inconsistent = service.startSession(
        footprints: [...fixtures, invalidRelation],
        trips: trips,
        selectedFootprintId: 'bad-link',
      );

      expect(unassigned.scope.kind, FootprintNavigationScopeKind.global);
      expect(unassigned.scope.label, '全部足迹');
      expect(unassigned.orderedFootprintIds, ['a', 'b', 'free', 'bad-link']);
      expect(inconsistent.scope.kind, FootprintNavigationScopeKind.global);
      expect(
        inconsistent.diagnostics.map((issue) => issue.code),
        contains(FootprintNavigationValidationCode.tripMembershipMismatch),
      );
    });

    test('rebuild and Previous/Next preserve established global scope', () {
      final initial = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'free',
      );
      expect(initial.scope.kind, FootprintNavigationScopeKind.global);
      expect(initial.previousFootprintId, 'b');

      final previous = service.rebuildInScope(
        scope: initial.scope,
        footprints: fixtures,
        trips: trips,
        currentFootprintId: initial.previousFootprintId,
      );

      expect(previous.scope, initial.scope);
      expect(previous.currentFootprintId, 'b');
      expect(previous.scope.kind, FootprintNavigationScopeKind.global);
      expect(previous.orderedFootprintIds, ['a', 'b', 'free']);
    });

    test('direct out-of-scope marker starts a new inferred session', () {
      final initial = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
      );
      final sameScope = service.resolveScopeForDirectSelection(
        currentScope: initial.scope,
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
      );
      final newScope = service.resolveScopeForDirectSelection(
        currentScope: initial.scope,
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'b',
      );

      expect(sameScope.scope, initial.scope);
      expect(newScope.scope.tripId, 'trip-b');
      expect(
        newScope.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(newScope.currentFootprintId, 'b');
    });

    test('explicit scope rejects outside marker without repeated filter ID',
        () {
      final initial = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
        explicitTripId: 'trip-a',
      );
      final result = service.resolveScopeForDirectSelection(
        currentScope: initial.scope,
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'b',
        currentFootprintId: 'a',
      );

      expect(result.scope.tripId, 'trip-a');
      expect(result.scope.origin, FootprintNavigationScopeOrigin.explicitTrip);
      expect(result.currentFootprintId, 'a');
      expect(
        result.directSelectionRejectionReason,
        FootprintNavigationDirectSelectionRejectionReason.outsideScope,
      );
      expect(result.currentSelectionClearReason, isNull);
    });

    test('explicit scope accepts in-scope marker without repeated filter ID',
        () {
      final initial = service.startSession(
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
        explicitTripId: 'trip-a',
      );
      final result = service.resolveScopeForDirectSelection(
        currentScope: initial.scope,
        footprints: fixtures,
        trips: trips,
        selectedFootprintId: 'a',
      );

      expect(result.scope, initial.scope);
      expect(result.scope.origin, FootprintNavigationScopeOrigin.explicitTrip);
      expect(result.currentFootprintId, 'a');
      expect(result.directSelectionRejectionReason, isNull);
    });
  });

  group('current identity reconciliation', () {
    test('insertion and sorting changes recompute index but retain ID', () {
      final current = _footprint(
        'current',
        time: FlexibleTime.date(2022, 1, 2),
      );
      final initial = service.startSession(
        footprints: [current],
        trips: const [],
        selectedFootprintId: 'current',
      );
      final inserted = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [
          _footprint('before', time: FlexibleTime.date(2022, 1, 1)),
          current,
        ],
        trips: const [],
        currentFootprintId: 'current',
      );
      final changedTime = service.reconcileAfterRefresh(
        existingScope: inserted.scope,
        footprints: [
          _footprint('before', time: FlexibleTime.date(2022, 1, 1)),
          _footprint(
            'current',
            time: FlexibleTime.exact(DateTime(2020, 1, 1)),
          ),
        ],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(
        (inserted.currentFootprintId, inserted.currentIndex),
        ('current', 1),
      );
      expect(
        (changedTime.currentFootprintId, changedTime.currentIndex),
        ('current', 0),
      );
    });

    test('deleting a non-current item retains current selection', () {
      final initial = service.startSession(
        footprints: [
          _footprint('other', time: FlexibleTime.date(2020, 1, 1)),
          _footprint('current', time: FlexibleTime.date(2020, 1, 2)),
        ],
        trips: const [],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [
          _footprint('current', time: FlexibleTime.date(2020, 1, 2)),
        ],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(refreshed.currentFootprintId, 'current');
      expect(refreshed.currentIndex, 0);
    });

    test('deleted current is cleared without selecting a neighbor', () {
      final initial = service.startSession(
        footprints: [
          _footprint('current'),
          _footprint('neighbor'),
        ],
        trips: const [],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [_footprint('neighbor')],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(refreshed.currentFootprintId, isNull);
      expect(refreshed.currentIndex, isNull);
      expect(
        refreshed.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.notFound,
      );
    });

    test('invalid current coordinate is cleared with typed reason', () {
      final initial = service.startSession(
        footprints: [_footprint('current')],
        trips: const [],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [_footprint('current', lat: double.nan)],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(refreshed.currentFootprintId, isNull);
      expect(
        refreshed.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.invalidCoordinate,
      );
    });

    test('unknown becoming exact retains ID and moves group/index', () {
      final initial = service.startSession(
        footprints: [
          _footprint('dated', time: FlexibleTime.date(2022, 1, 1)),
          _footprint('current', name: 'zulu'),
        ],
        trips: const [],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [
          _footprint('dated', time: FlexibleTime.date(2022, 1, 1)),
          _footprint(
            'current',
            time: FlexibleTime.exact(DateTime(2020, 1, 1)),
          ),
        ],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(initial.currentIndex, 1);
      expect(refreshed.currentFootprintId, 'current');
      expect(refreshed.currentIndex, 0);
      expect(
        refreshed.currentTimeGroup,
        FootprintNavigationTimeGroup.dated,
      );
    });

    test('deleted inferred Trip falls back global and retains current ID', () {
      final footprint = _footprint('current', tripId: 'trip-a');
      final initial = service.startSession(
        footprints: [footprint, _footprint('free')],
        trips: [
          _trip(
            'trip-a',
            ['current'],
          ),
        ],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [footprint, _footprint('free')],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.kind, FootprintNavigationScopeKind.global);
      expect(refreshed.currentFootprintId, 'current');
      expect(refreshed.orderedFootprintIds, ['current', 'free']);
    });

    test('inferred scope follows current footprint into another valid Trip',
        () {
      final initial = service.startSession(
        footprints: [_footprint('current', tripId: 'trip-a')],
        trips: [
          _trip('trip-a', ['current']),
          _trip('trip-b', const []),
        ],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [_footprint('current', tripId: 'trip-b')],
        trips: [
          _trip('trip-a', const []),
          _trip('trip-b', ['current']),
        ],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.tripId, 'trip-b');
      expect(
        refreshed.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(refreshed.currentFootprintId, 'current');
    });

    test('explicit scope does not follow current footprint to another Trip',
        () {
      final initial = service.startSession(
        footprints: [_footprint('current', tripId: 'trip-a')],
        trips: [
          _trip('trip-a', ['current']),
          _trip('trip-b', const []),
        ],
        selectedFootprintId: 'current',
        explicitTripId: 'trip-a',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [_footprint('current', tripId: 'trip-b')],
        trips: [
          _trip('trip-a', const []),
          _trip('trip-b', ['current']),
        ],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.tripId, 'trip-a');
      expect(
        refreshed.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(refreshed.currentFootprintId, isNull);
      expect(
        refreshed.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.outsideScope,
      );
    });

    test('deleted explicit Trip does not auto-switch to global', () {
      final footprint = _footprint('current', tripId: 'trip-a');
      final initial = service.startSession(
        footprints: [footprint],
        trips: [
          _trip(
            'trip-a',
            ['current'],
          ),
        ],
        selectedFootprintId: 'current',
        explicitTripId: 'trip-a',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [footprint],
        trips: const [],
        currentFootprintId: 'current',
      );
      final rebuilt = service.rebuildInScope(
        scope: initial.scope,
        footprints: [footprint],
        trips: const [],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.kind, FootprintNavigationScopeKind.trip);
      expect(refreshed.scope.tripId, 'trip-a');
      expect(
        refreshed.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(refreshed.orderedFootprintIds, isEmpty);
      expect(refreshed.currentFootprintId, isNull);
      expect(
        refreshed.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.outsideScope,
      );
      expect(
        refreshed.diagnostics.map((issue) => issue.code),
        contains(FootprintNavigationValidationCode.invalidExplicitTrip),
      );
      expect(rebuilt.scope, refreshed.scope);
      expect(rebuilt.orderedFootprintIds, isEmpty);
      expect(
        rebuilt.diagnostics.map((issue) => issue.code),
        contains(FootprintNavigationValidationCode.invalidExplicitTrip),
      );
    });

    test('valid explicit scope survives refresh and recomputes current index',
        () {
      final initialFootprints = [
        _footprint(
          'current',
          tripId: 'trip-a',
          time: FlexibleTime.date(2022, 1, 2),
        ),
      ];
      final initial = service.startSession(
        footprints: initialFootprints,
        trips: [
          _trip(
            'trip-a',
            ['current'],
          ),
        ],
        selectedFootprintId: 'current',
        explicitTripId: 'trip-a',
      );
      final refreshedFootprints = [
        _footprint(
          'before',
          tripId: 'trip-a',
          time: FlexibleTime.date(2022, 1, 1),
        ),
        ...initialFootprints,
      ];
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: refreshedFootprints,
        trips: [
          _trip(
            'trip-a',
            ['before', 'current'],
          ),
        ],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.tripId, 'trip-a');
      expect(
        refreshed.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(refreshed.currentFootprintId, 'current');
      expect(refreshed.currentIndex, 1);
      expect(refreshed.orderedFootprintIds, ['before', 'current']);
    });

    test('explicit replacement is distinct from omitted preservation', () {
      final footprints = [
        _footprint('a', tripId: 'trip-a'),
        _footprint('b', tripId: 'trip-b'),
      ];
      final trips = [
        _trip('trip-a', ['a']),
        _trip('trip-b', ['b']),
      ];
      final initial = service.startSession(
        footprints: footprints,
        trips: trips,
        selectedFootprintId: 'a',
        explicitTripId: 'trip-a',
      );
      final replaced = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: footprints,
        trips: trips,
        currentFootprintId: 'a',
        explicitTripId: 'trip-b',
      );

      expect(replaced.scope.tripId, 'trip-b');
      expect(
        replaced.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(replaced.orderedFootprintIds, ['b']);
      expect(replaced.currentFootprintId, isNull);
      expect(
        replaced.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.outsideScope,
      );
    });

    test('global scope survives Trip membership changes', () {
      final initial = service.startSession(
        footprints: [_footprint('current'), _footprint('other')],
        trips: [_trip('trip-a', const [])],
        selectedFootprintId: 'current',
      );
      final refreshed = service.reconcileAfterRefresh(
        existingScope: initial.scope,
        footprints: [
          _footprint('current', tripId: 'trip-a'),
          _footprint('other'),
        ],
        trips: [
          _trip(
            'trip-a',
            ['current'],
          ),
        ],
        currentFootprintId: 'current',
      );

      expect(refreshed.scope.kind, FootprintNavigationScopeKind.global);
      expect(refreshed.currentFootprintId, 'current');
      expect(refreshed.totalCount, 2);
    });
  });

  group('boundaries, coordinates and diagnostics', () {
    test('zero items and missing current are safe', () {
      final empty = service.startSession(
        footprints: const [],
        trips: const [],
      );
      final missing = service.startSession(
        footprints: const [],
        trips: const [],
        selectedFootprintId: 'missing',
      );

      expect(empty.totalCount, 0);
      expect(empty.previousFootprintId, isNull);
      expect(empty.nextFootprintId, isNull);
      expect(empty.isFirst, isFalse);
      expect(empty.isLast, isFalse);
      expect(missing.currentFootprintId, isNull);
      expect(
        missing.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.notFound,
      );
    });

    test('single item and first/last boundaries do not loop', () {
      final result = service.startSession(
        footprints: [_footprint('only')],
        trips: const [],
        selectedFootprintId: 'only',
      );

      expect(result.currentIndex, 0);
      expect(result.previousFootprintId, isNull);
      expect(result.nextFootprintId, isNull);
      expect(result.isFirst, isTrue);
      expect(result.isLast, isTrue);
    });

    test('coordinate boundaries are valid and bad values are excluded', () {
      final result = service.startSession(
        footprints: [
          _footprint('south-west', lat: -90, lng: -180),
          _footprint('north-east', lat: 90, lng: 180),
          _footprint('lat-low', lat: -90.0001),
          _footprint('lat-high', lat: 90.0001),
          _footprint('lng-low', lng: -180.0001),
          _footprint('lng-high', lng: 180.0001),
          _footprint('zero', lat: 0, lng: 0),
          _footprint('nan', lat: double.nan),
          _footprint('infinity', lng: double.infinity),
          _footprint('negative-infinity', lat: double.negativeInfinity),
        ],
        trips: const [],
      );

      expect(result.orderedFootprintIds, ['north-east', 'south-west']);
      expect(
        result.diagnostics
            .where(
              (issue) =>
                  issue.code ==
                  FootprintNavigationValidationCode.invalidCoordinate,
            )
            .length,
        8,
      );
    });

    test('duplicate and empty IDs are excluded with typed issues', () {
      final result = service.startSession(
        footprints: [
          _footprint('duplicate', name: 'first'),
          _footprint('duplicate', name: 'second'),
          _footprint('', name: 'empty'),
          _footprint('   ', name: 'spaces'),
          _footprint('valid'),
        ],
        trips: const [],
        selectedFootprintId: 'duplicate',
      );

      expect(result.orderedFootprintIds, ['valid']);
      expect(
        result.currentSelectionClearReason,
        FootprintNavigationSelectionClearReason.invalidIdentity,
      );
      expect(
        result.diagnostics.map((issue) => issue.code),
        containsAll([
          FootprintNavigationValidationCode.duplicateFootprintId,
          FootprintNavigationValidationCode.emptyFootprintId,
        ]),
      );
    });

    test('malformed FlexibleTime safely degrades to unknown with diagnostic',
        () {
      final malformed = Footprint(
        id: 'malformed',
        name: 'malformed',
        lat: 1,
        lng: 1,
        timePrecision: TimePrecision.yearMonth,
        visitedYear: 2020,
        visitedMonth: 13,
      );
      final result = service.startSession(
        footprints: [malformed],
        trips: const [],
      );

      expect(
        result.groupByFootprintId['malformed'],
        FootprintNavigationTimeGroup.unknown,
      );
      expect(result.sortKeyByFootprintId['malformed']!.exact, isNull);
      expect(
        result.diagnostics.map((issue) => issue.code),
        contains(FootprintNavigationValidationCode.invalidTime),
      );
    });

    test('duplicate Trips and broken references never infer membership', () {
      final result = service.startSession(
        footprints: [
          _footprint('current', tripId: 'duplicate-trip'),
          _footprint('unlisted', tripId: 'valid-trip'),
        ],
        trips: [
          _trip('duplicate-trip', ['current']),
          _trip('duplicate-trip', ['current']),
          _trip('valid-trip', ['missing']),
        ],
        selectedFootprintId: 'current',
      );

      expect(result.scope.kind, FootprintNavigationScopeKind.global);
      expect(
        result.diagnostics.map((issue) => issue.code),
        containsAll([
          FootprintNavigationValidationCode.duplicateTripId,
          FootprintNavigationValidationCode.missingTrip,
          FootprintNavigationValidationCode.tripMembershipMismatch,
          FootprintNavigationValidationCode.tripReferencesMissingFootprint,
        ]),
      );
    });

    test('ambiguous Trip claim stays globally navigable but never infers', () {
      final ambiguous = _footprint(
        'ambiguous',
        tripId: 'trip-a',
        time: FlexibleTime.date(2024, 1, 1),
      );
      final trips = [
        _trip('trip-a', ['ambiguous']),
        _trip('trip-b', ['ambiguous']),
      ];
      final global = service.startSession(
        footprints: [ambiguous],
        trips: trips,
        selectedFootprintId: 'ambiguous',
      );
      final explicitA = service.startSession(
        footprints: [ambiguous],
        trips: trips,
        explicitTripId: 'trip-a',
      );
      final explicitB = service.startSession(
        footprints: [ambiguous],
        trips: trips,
        explicitTripId: 'trip-b',
      );

      expect(global.scope.kind, FootprintNavigationScopeKind.global);
      expect(global.currentFootprintId, 'ambiguous');
      expect(global.orderedFootprintIds, ['ambiguous']);
      expect(explicitA.orderedFootprintIds, isEmpty);
      expect(explicitB.orderedFootprintIds, isEmpty);
      final issue = global.diagnostics.singleWhere(
        (item) =>
            item.code == FootprintNavigationValidationCode.ambiguousTripClaim,
      );
      expect(issue.footprintId, 'ambiguous');
      expect(issue.claimTripIds, ['trip-a', 'trip-b']);
    });

    test('direct ambiguous selection leaves inferred scope for global', () {
      final footprints = [
        _footprint('current', tripId: 'trip-a'),
        _footprint('ambiguous', tripId: 'trip-a'),
      ];
      final trips = [
        _trip('trip-a', ['current', 'ambiguous']),
        _trip('trip-b', ['ambiguous']),
      ];
      final initial = service.startSession(
        footprints: footprints,
        trips: trips,
        selectedFootprintId: 'current',
      );
      final selected = service.resolveScopeForDirectSelection(
        currentScope: initial.scope,
        footprints: footprints,
        trips: trips,
        selectedFootprintId: 'ambiguous',
        currentFootprintId: 'current',
      );

      expect(initial.scope.tripId, 'trip-a');
      expect(selected.scope.kind, FootprintNavigationScopeKind.global);
      expect(selected.currentFootprintId, 'ambiguous');
    });

    test('three ambiguous claims are deterministic and recover when removed',
        () {
      final footprints = [
        _footprint('ambiguous', tripId: 'trip-a'),
        _footprint('a-only', tripId: 'trip-a'),
        _footprint('b-only', tripId: 'trip-b'),
        _footprint('c-only', tripId: 'trip-c'),
      ];
      final baseClaims = <String, List<String>>{
        'trip-a': ['ambiguous', 'a-only'],
        'trip-b': ['ambiguous', 'b-only'],
        'trip-c': ['ambiguous', 'c-only'],
      };
      List<Trip> shuffledTrips(Random random) {
        final result = [
          for (final entry in baseClaims.entries)
            _trip(entry.key, [...entry.value]..shuffle(random)),
        ]..shuffle(random);
        return result;
      }

      final expected = service
          .startSession(
            footprints: footprints,
            trips: shuffledTrips(Random(1)),
            selectedFootprintId: 'ambiguous',
          )
          .toJson();
      final random = Random(720);
      for (var iteration = 0; iteration < 100; iteration++) {
        final shuffledFootprints = [...footprints]..shuffle(random);
        final actual = service
            .startSession(
              footprints: shuffledFootprints,
              trips: shuffledTrips(random),
              selectedFootprintId: 'ambiguous',
            )
            .toJson();
        expect(actual, expected, reason: 'ambiguous shuffle $iteration');
      }

      final recovered = service.startSession(
        footprints: footprints,
        trips: [
          _trip('trip-a', ['ambiguous', 'a-only']),
          _trip('trip-b', ['b-only']),
          _trip('trip-c', ['c-only']),
        ],
        selectedFootprintId: 'ambiguous',
      );
      expect(recovered.scope.tripId, 'trip-a');
      expect(
        recovered.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(
        recovered.diagnostics.map((issue) => issue.code),
        isNot(contains(FootprintNavigationValidationCode.ambiguousTripClaim)),
      );
    });

    test('public collections are immutable', () {
      final result = service.startSession(
        footprints: [_footprint('only')],
        trips: const [],
      );

      expect(
        () => result.orderedFootprintIds.add('other'),
        throwsUnsupportedError,
      );
      expect(
        () => result.groupByFootprintId['other'] =
            FootprintNavigationTimeGroup.unknown,
        throwsUnsupportedError,
      );
      expect(() => result.diagnostics.clear(), throwsUnsupportedError);
    });
  });

  group('large deterministic inputs', () {
    test('50, 1,000 and 10,000 footprints complete with stable output', () {
      for (final count in [50, 1000, 10000]) {
        final footprints = [
          for (var index = 0; index < count; index++)
            _footprint(
              'id-${index.toString().padLeft(5, '0')}',
              time: FlexibleTime.exact(
                DateTime(2020 + index % 5, 1 + index % 12, 1 + index % 28),
              ),
            ),
        ];
        final first = service.startSession(
          footprints: footprints,
          trips: const [],
        );
        final second = service.startSession(
          footprints: footprints.reversed,
          trips: const [],
        );

        expect(first.totalCount, count);
        expect(second.orderedFootprintIds, first.orderedFootprintIds);
        expect(second.groupByFootprintId, first.groupByFootprintId);
      }
    });
  });
}

Footprint _footprint(
  String id, {
  String? name,
  double lat = 1,
  double lng = 1,
  String? tripId,
  FlexibleTime time = const FlexibleTime.unknown(),
  DateTime? createdAt,
}) {
  return Footprint(
    id: id,
    name: name ?? id,
    lat: lat,
    lng: lng,
    tripId: tripId,
    createdAt: createdAt,
  ).withVisitTime(time);
}

Trip _trip(
  String id,
  List<String> footprintIds, {
  String? title,
}) {
  return Trip(
    id: id,
    title: title ?? id,
    startDate: DateTime(2020),
    endDate: DateTime(2020, 1, 2),
    footprintIds: footprintIds,
  );
}
