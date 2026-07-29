import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/features/map/presentation/controllers/footprint_map_navigation_controller.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_map_marker.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_route_disclaimer.dart';

void main() {
  group('FootprintMapNavigationController selection and scope', () {
    test('starts with ordered scope but does not auto-select', () {
      final controller = _controller();

      expect(controller.currentFootprintId, isNull);
      expect(
        controller.state.navigationResult.orderedFootprintIds,
        ['a', 'b', 'c', 'outside'],
      );
      expect(controller.state.navigationResult.currentIndex, isNull);
      expect(controller.state.navigationResult.totalCount, 4);

      controller.dispose();
    });

    test('marker click synchronizes identity, global scope and index', () {
      String? selected;
      final controller = _controller(
        onCurrentFootprintChanged: (id) => selected = id,
      );

      expect(controller.selectMarker('b'), isTrue);

      expect(selected, 'b');
      expect(controller.currentFootprintId, 'b');
      expect(
        controller.state.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );
      expect(
        controller.state.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.defaultGlobal,
      );
      expect(controller.state.navigationResult.currentIndex, 1);
      expect(controller.state.navigationResult.totalCount, 4);
      expect(
        controller.state.pendingLatestTarget?.footprintId,
        controller.currentFootprintId,
      );

      controller.dispose();
    });

    test('previous and next stay in established scope and stop at boundaries',
        () {
      final controller = _controller(selectedFootprintId: 'b');
      final scope = controller.state.navigationResult.scope;

      expect(controller.selectPrevious(), isTrue);
      expect(controller.currentFootprintId, 'a');
      expect(controller.state.navigationResult.currentIndex, 0);
      expect(controller.state.navigationResult.scope, scope);
      expect(controller.selectPrevious(), isFalse);
      expect(controller.currentFootprintId, 'a');

      expect(controller.selectNext(), isTrue);
      expect(controller.currentFootprintId, 'b');
      expect(controller.selectNext(), isTrue);
      expect(controller.currentFootprintId, 'c');
      expect(controller.state.navigationResult.currentIndex, 2);
      expect(controller.selectNext(), isFalse);
      expect(controller.currentFootprintId, 'c');
      expect(controller.state.navigationResult.scope, scope);

      controller.dispose();
    });

    test('one-item scope reports 1/1 and disables both directions', () {
      final footprint = _footprint('only', tripId: 'one');
      final controller = FootprintMapNavigationController(
        footprints: [footprint],
        trips: [
          _trip('one', ['only']),
        ],
        selectedFootprintId: 'only',
      );

      expect(controller.state.navigationResult.currentIndex, 0);
      expect(controller.state.navigationResult.totalCount, 1);
      expect(controller.state.navigationResult.previousFootprintId, isNull);
      expect(controller.state.navigationResult.nextFootprintId, isNull);
      expect(controller.selectPrevious(), isFalse);
      expect(controller.selectNext(), isFalse);

      controller.dispose();
    });

    test('explicit scope rejects an outside marker without changing selection',
        () {
      final controller = _controller(
        selectedFootprintId: 'b',
        explicitTripId: 'trip',
      );
      final scope = controller.state.navigationResult.scope;
      final generation = controller.state.cameraGeneration;

      expect(controller.selectMarker('outside'), isFalse);

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.navigationResult.scope, scope);
      expect(
        controller.state.navigationResult.directSelectionRejectionReason,
        FootprintNavigationDirectSelectionRejectionReason.outsideScope,
      );
      expect(controller.state.cameraGeneration, generation);

      controller.dispose();
    });

    test('closing clears inferred scope while explicit scope remains idle', () {
      final inferred = _controller(selectedFootprintId: 'b');
      inferred.closeSelection();
      expect(inferred.currentFootprintId, isNull);
      expect(
        inferred.state.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );
      inferred.dispose();

      final explicit = _controller(
        selectedFootprintId: 'b',
        explicitTripId: 'trip',
      );
      explicit.closeSelection();
      expect(explicit.currentFootprintId, isNull);
      expect(explicit.state.navigationResult.scope.tripId, 'trip');
      expect(
        explicit.state.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      explicit.dispose();
    });

    test('refresh retains valid ID and clears a deleted current item', () {
      String? selected = 'b';
      final controller = _controller(
        selectedFootprintId: selected,
        onCurrentFootprintChanged: (id) => selected = id,
      );
      final inserted = _footprint(
        'inserted',
        tripId: 'trip',
        day: 1,
      );

      controller.updateData(
        footprints: [inserted, ..._footprints()],
        trips: [
          _trip('trip', ['a', 'b', 'c', 'inserted']),
        ],
      );

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.navigationResult.currentIndex, 2);

      controller.updateData(
        footprints: [
          inserted,
          ..._footprints().where((item) => item.id != 'b'),
        ],
        trips: [
          _trip('trip', ['a', 'c', 'inserted']),
        ],
      );

      expect(controller.currentFootprintId, isNull);
      expect(selected, isNull);
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);

      controller.dispose();
    });

    testWidgets(
        'refresh with unchanged current coordinates does not replay camera',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'b');
      controller.returnToCurrentFootprint();
      final generation = controller.state.cameraGeneration;
      final pending = controller.state.pendingLatestTarget;

      controller.updateData(
        footprints: [
          for (final footprint in _footprints())
            footprint.id == 'b'
                ? footprint.copyWith(note: 'metadata only')
                : footprint,
        ],
        trips: [
          _trip('trip', ['a', 'b', 'c']),
        ],
      );

      expect(controller.state.cameraGeneration, generation);
      expect(controller.state.pendingLatestTarget, same(pending));
      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.lat, pending?.lat);
      expect(controller.state.readyCameraTarget?.lng, pending?.lng);

      controller.dispose();
    });

    testWidgets(
        'pending refresh replaces old coordinates with one latest target',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'b');
      controller.returnToCurrentFootprint();
      final oldTarget = controller.state.pendingLatestTarget!;
      final refreshed = [
        for (final footprint in _footprints())
          footprint.id == 'b'
              ? footprint.copyWith(lat: 31.5, lng: 121.5)
              : footprint,
      ];

      controller.updateData(
        footprints: refreshed,
        trips: [
          _trip('trip', ['a', 'b', 'c']),
        ],
      );

      expect(
        controller.state.cameraGeneration,
        greaterThan(oldTarget.generation),
      );
      expect(controller.state.pendingLatestTarget?.lat, 31.5);
      expect(controller.state.pendingLatestTarget?.lng, 121.5);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);

      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.lat, 31.5);
      expect(controller.state.readyCameraTarget?.lng, 121.5);
      expect(
        controller.beginCameraExecution(oldTarget),
        isFalse,
      );

      controller.dispose();
    });

    test('invalid external selection is cleared even from an idle session', () {
      String? selected = 'missing';
      final controller = _controller(
        onCurrentFootprintChanged: (id) => selected = id,
      );

      controller.selectExternal(selected);

      expect(controller.currentFootprintId, isNull);
      expect(selected, isNull);
      expect(
        controller.state.navigationResult.currentSelectionClearReason,
        isNotNull,
      );
      controller.dispose();
    });
  });

  group('latest target, gesture, motion and lifecycle', () {
    testWidgets('five rapid Next actions execute only the latest target',
        (tester) async {
      final footprints = [
        for (var index = 0; index < 7; index++)
          _footprint('f$index', tripId: 'rapid', day: index + 1),
      ];
      final controller = FootprintMapNavigationController(
        footprints: footprints,
        trips: [
          _trip('rapid', [for (var i = 0; i < 7; i++) 'f$i']),
        ],
        selectedFootprintId: 'f0',
      );

      for (var index = 0; index < 5; index++) {
        expect(controller.selectNext(), isTrue);
      }

      expect(controller.currentFootprintId, 'f5');
      expect(controller.state.navigationResult.currentIndex, 5);
      expect(controller.state.pendingLatestTarget?.footprintId, 'f5');
      expect(controller.state.readyCameraTarget, isNull);

      await tester.pump(
        FootprintMapNavigationController.cameraCoalescingDuration +
            const Duration(milliseconds: 1),
      );

      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget?.footprintId, 'f5');
      expect(
        controller.state.readyCameraTarget?.generation,
        controller.state.cameraGeneration,
      );

      controller.dispose();
    });

    testWidgets('twenty rapid actions never create a camera queue',
        (tester) async {
      final footprints = [
        for (var index = 0; index < 25; index++)
          _footprint('f$index', tripId: 'rapid', day: index + 1),
      ];
      final controller = FootprintMapNavigationController(
        footprints: footprints,
        trips: [
          _trip('rapid', [for (var i = 0; i < 25; i++) 'f$i']),
        ],
        selectedFootprintId: 'f0',
      );

      for (var index = 0; index < 20; index++) {
        controller.selectNext();
        expect(controller.state.readyCameraTarget, isNull);
      }
      expect(controller.currentFootprintId, 'f20');
      expect(controller.state.pendingLatestTarget?.footprintId, 'f20');

      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.footprintId, 'f20');

      controller.dispose();
    });

    testWidgets('alternating Next and Previous leaves one final target',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'b');

      controller.selectNext();
      controller.selectPrevious();
      controller.selectNext();
      controller.selectPrevious();

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.pendingLatestTarget?.footprintId, 'b');
      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.footprintId, 'b');

      controller.dispose();
    });

    testWidgets('gesture interrupts pending camera but preserves selection',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      final generation = controller.state.cameraGeneration;

      controller.userGestureStarted();

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.userGestureOverride, isTrue);
      expect(
        controller.state.cameraPhase,
        FootprintMapCameraPhase.gestureOverride,
      );
      expect(controller.state.cameraGeneration, greaterThan(generation));

      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.state.readyCameraTarget, isNull);

      controller.dispose();
    });

    testWidgets('next navigation and return action reacquire camera',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.userGestureStarted();

      expect(controller.selectNext(), isTrue);
      expect(controller.state.userGestureOverride, isFalse);
      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.footprintId, 'b');

      controller.userGestureStarted();
      controller.setCurrentOutsideSafeViewport(true);
      expect(controller.returnToCurrentFootprint(), isTrue);
      await tester.pump(const Duration(milliseconds: 101));
      expect(controller.state.readyCameraTarget?.footprintId, 'b');
      expect(
        controller.state.readyCameraTarget?.cause,
        FootprintMapSelectionCause.returnToCurrent,
      );

      controller.dispose();
    });

    testWidgets('enabling Reduce Motion invalidates active generation',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      final oldTarget = controller.state.readyCameraTarget!;

      controller.setReduceMotion(true);

      expect(controller.state.reduceMotion, isTrue);
      expect(
        controller.state.cameraGeneration,
        greaterThan(oldTarget.generation),
      );
      expect(controller.state.readyCameraTarget?.footprintId, 'b');
      expect(
        controller.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );

      final generation = controller.state.cameraGeneration;
      controller.setReduceMotion(false);
      expect(controller.state.reduceMotion, isFalse);
      expect(controller.state.cameraGeneration, generation);

      controller.dispose();
    });

    testWidgets('completion requires the exact online executing target',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      final target = controller.state.readyCameraTarget!;

      expect(
        controller.completeCamera(
          generation: target.generation,
          footprintId: target.footprintId,
        ),
        isFalse,
      );
      expect(controller.beginCameraExecution(target), isTrue);
      expect(controller.state.executingCameraTarget, same(target));
      expect(
        controller.completeCamera(
          generation: target.generation,
          footprintId: 'a',
        ),
        isFalse,
      );
      expect(controller.state.executingCameraTarget, same(target));
      expect(
        controller.completeCamera(
          generation: target.generation,
          footprintId: target.footprintId,
        ),
        isTrue,
      );
      expect(controller.state.executingCameraTarget, isNull);
      expect(controller.currentFootprintId, 'b');

      controller.dispose();
    });

    testWidgets(
        'active refresh invalidates executing target and stale completion',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      final oldTarget = controller.state.readyCameraTarget!;
      expect(controller.beginCameraExecution(oldTarget), isTrue);

      controller.updateData(
        footprints: [
          for (final footprint in _footprints())
            footprint.id == 'b'
                ? footprint.copyWith(lat: 32, lng: 122)
                : footprint,
        ],
        trips: [
          _trip('trip', ['a', 'b', 'c']),
        ],
      );

      expect(controller.state.executingCameraTarget, isNull);
      expect(controller.state.pendingLatestTarget?.lat, 32);
      expect(controller.state.pendingLatestTarget?.lng, 122);
      expect(
        controller.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );
      expect(controller.currentFootprintId, 'b');

      controller.dispose();
    });

    test('gesture override refresh updates data without reclaiming camera', () {
      final controller = _controller(selectedFootprintId: 'a');
      controller.userGestureStarted();
      final generation = controller.state.cameraGeneration;

      controller.updateData(
        footprints: [
          for (final footprint in _footprints())
            footprint.id == 'a'
                ? footprint.copyWith(lat: 31.75, lng: 121.75)
                : footprint,
        ],
        trips: [
          _trip('trip', ['a', 'b', 'c']),
        ],
      );

      expect(controller.currentFootprintId, 'a');
      expect(controller.state.userGestureOverride, isTrue);
      expect(
        controller.state.cameraPhase,
        FootprintMapCameraPhase.gestureOverride,
      );
      expect(controller.state.cameraGeneration, greaterThan(generation));
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);

      controller.dispose();
    });

    testWidgets('inactive refresh retains only latest coordinates for resume',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.setLifecycle(FootprintMapLifecycle.inactive);
      controller.updateData(
        footprints: [
          for (final footprint in _footprints())
            footprint.id == 'a'
                ? footprint.copyWith(lat: 31.8, lng: 121.8)
                : footprint,
        ],
        trips: [
          _trip('trip', ['a', 'b', 'c']),
        ],
      );

      expect(controller.state.cameraPhase, FootprintMapCameraPhase.suspended);
      expect(controller.state.pendingLatestTarget?.lat, 31.8);
      expect(controller.state.pendingLatestTarget?.lng, 121.8);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);

      controller.setLifecycle(FootprintMapLifecycle.active);
      await tester.pump(const Duration(milliseconds: 101));

      expect(controller.state.readyCameraTarget?.lat, 31.8);
      expect(controller.state.readyCameraTarget?.lng, 121.8);
      expect(controller.state.executingCameraTarget, isNull);

      controller.dispose();
    });

    testWidgets('failed move clears only the matching executing target',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      final target = controller.state.readyCameraTarget!;
      expect(controller.beginCameraExecution(target), isTrue);
      controller.setCurrentOutsideSafeViewport(true);

      expect(
        controller.failCameraExecution(
          generation: target.generation,
          footprintId: target.footprintId,
        ),
        isTrue,
      );
      expect(controller.state.executingCameraTarget, isNull);
      expect(controller.state.cameraPhase, FootprintMapCameraPhase.idle);
      expect(controller.state.isCurrentFootprintOutsideSafeViewport, isTrue);
      expect(controller.currentFootprintId, 'b');

      controller.dispose();
    });

    testWidgets('preview has navigation without any camera target',
        (tester) async {
      final controller = _controller(
        selectedFootprintId: 'a',
        mapMode: FootprintMapMode.preview,
      );

      expect(controller.selectNext(), isTrue);
      await tester.pump(const Duration(milliseconds: 150));

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(
        controller.state.cameraPhase,
        FootprintMapCameraPhase.notApplicable,
      );

      controller.dispose();
    });

    test('preview rejects even a matching current completion callback', () {
      final controller = _controller(
        selectedFootprintId: 'a',
        mapMode: FootprintMapMode.preview,
      );
      final generation = controller.state.cameraGeneration;

      expect(
        controller.completeCamera(
          generation: generation,
          footprintId: 'a',
        ),
        isFalse,
      );
      expect(
        controller.state.cameraPhase,
        FootprintMapCameraPhase.notApplicable,
      );
      expect(controller.currentFootprintId, 'a');

      controller.dispose();
    });

    testWidgets('inactive and dispose cancel timers and stale callbacks',
        (tester) async {
      final controller = _controller(selectedFootprintId: 'a');
      controller.selectNext();
      final generation = controller.state.cameraGeneration;
      controller.setLifecycle(FootprintMapLifecycle.inactive);

      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.state.readyCameraTarget, isNull);
      expect(
        controller.completeCamera(
          generation: generation,
          footprintId: 'b',
        ),
        isFalse,
      );

      controller.setLifecycle(FootprintMapLifecycle.active);
      expect(controller.currentFootprintId, 'b');
      expect(controller.state.readyCameraTarget, isNull);
      controller.selectNext();
      controller.dispose();
      await tester.pump(const Duration(milliseconds: 150));
    });
  });

  group('map marker accessibility', () {
    testWidgets('selected marker exposes identity, role and selected state',
        (tester) async {
      final footprint = _footprint('museum', day: 8);
      var taps = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FootprintMapMarker(
              footprint: footprint,
              selected: true,
              reduceMotion: false,
              onTap: () => taps++,
            ),
          ),
        ),
      );

      expect(
        find.bySemanticsLabel(
          'MUSEUM，景点，2025年1月8日，已选中',
        ),
        findsOneWidget,
      );
      final animated = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(
        animated.duration,
        FootprintMapNavigationController.markerSelectionDuration,
      );
      await tester.tap(find.byType(FootprintMapMarker));
      expect(taps, 1);
    });

    testWidgets('Reduce Motion makes marker selection change immediate',
        (tester) async {
      final footprint = _footprint('quiet', day: 9);
      await tester.pumpWidget(
        MaterialApp(
          home: FootprintMapMarker(
            footprint: footprint,
            selected: true,
            reduceMotion: true,
            onTap: () {},
          ),
        ),
      );

      final animated = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(animated.duration, Duration.zero);
    });

    testWidgets('route disclaimer states grouped lines are illustrative',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: FootprintRouteDisclaimer()),
      );

      expect(find.text(FootprintRouteDisclaimer.text), findsOneWidget);
    });
  });
}

FootprintMapNavigationController _controller({
  String? selectedFootprintId,
  String? explicitTripId,
  FootprintMapMode mapMode = FootprintMapMode.online,
  void Function(String?)? onCurrentFootprintChanged,
}) {
  return FootprintMapNavigationController(
    footprints: _footprints(),
    trips: [
      _trip('trip', ['a', 'b', 'c']),
    ],
    selectedFootprintId: selectedFootprintId,
    explicitTripId: explicitTripId,
    mapMode: mapMode,
    onCurrentFootprintChanged: onCurrentFootprintChanged,
  );
}

List<Footprint> _footprints() => [
      _footprint('a', tripId: 'trip', day: 2),
      _footprint('b', tripId: 'trip', day: 3),
      _footprint('c', tripId: 'trip', day: 4),
      _footprint('outside', day: 5),
    ];

Footprint _footprint(
  String id, {
  String? tripId,
  int day = 1,
}) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: 30 + day / 100,
    lng: 120 + day / 100,
    tripId: tripId,
  ).withVisitTime(FlexibleTime.date(2025, 1, day));
}

Trip _trip(String id, List<String> footprintIds) {
  return Trip(
    id: id,
    title: 'Trip $id',
    startDate: DateTime(2025),
    endDate: DateTime(2025, 1, 31),
    footprintIds: footprintIds,
  );
}
