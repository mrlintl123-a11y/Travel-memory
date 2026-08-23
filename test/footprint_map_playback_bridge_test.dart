import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/features/map/presentation/controllers/footprint_map_navigation_controller.dart';

void main() {
  group('selectForPlayback typed ack', () {
    test('accepts a valid selection in the explicit Trip', () {
      final controller = _controller();
      const token = FootprintMapRequestToken(1);

      final ack = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: token,
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionAccepted;

      expect(ack.requestToken, token);
      expect(ack.currentFootprintId, 'b');
      expect(ack.navigationScopeTripId, 'trip-a');
      expect(
        ack.navigationScope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(ack.navigationGeneration, controller.state.navigationGeneration);
      expect(ack.cameraGeneration, controller.state.cameraGeneration);
      expect(
        ack.cameraDisposition,
        FootprintMapPlaybackCameraDisposition.cameraPending,
      );
      expect(controller.currentFootprintId, 'b');
      controller.dispose();
    });

    test('rejects a wrong or non-explicit Trip scope', () {
      final explicit = _controller();
      final wrongTrip = explicit.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-b',
        requestToken: const FootprintMapRequestToken(2),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;
      expect(
        wrongTrip.reason,
        FootprintMapPlaybackSelectionRejectionReason.invalidTripScope,
      );
      explicit.dispose();

      final inferred = _controller(explicitTripId: null);
      final inferredScope = inferred.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(3),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;
      expect(
        inferredScope.reason,
        FootprintMapPlaybackSelectionRejectionReason.invalidTripScope,
      );
      inferred.dispose();
    });

    test('rejects a valid Footprint outside the explicit Trip', () {
      final controller = _controller();

      final ack = controller.selectForPlayback(
        footprintId: 'outside',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(4),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        ack.reason,
        FootprintMapPlaybackSelectionRejectionReason.outsideScope,
      );
      expect(controller.currentFootprintId, 'a');
      controller.dispose();
    });

    test('rejects an unavailable Footprint', () {
      final controller = _controller();

      final ack = controller.selectForPlayback(
        footprintId: 'missing',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(5),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        ack.reason,
        FootprintMapPlaybackSelectionRejectionReason.footprintUnavailable,
      );
      controller.dispose();
    });

    test('rejects invalid coordinates with a typed reason', () {
      final footprints = [
        ..._footprints(),
        _footprint('invalid-coordinate', 'trip-a', 0, 0, 5),
      ];
      final trips = [
        _trip('trip-a', ['a', 'b', 'c', 'invalid-coordinate']),
        _trip('trip-b', ['outside']),
      ];
      final controller = _controller(footprints: footprints, trips: trips);

      final ack = controller.selectForPlayback(
        footprintId: 'invalid-coordinate',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(6),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        ack.reason,
        FootprintMapPlaybackSelectionRejectionReason.invalidCoordinate,
      );
      controller.dispose();
    });

    test('rejects an invalid Trip relationship', () {
      final controller = _controller(
        footprints: [
          ..._footprints(),
          _footprint('relationship-invalid', 'trip-a', 31.9, 121.9, 6),
        ],
      );

      final ack = controller.selectForPlayback(
        footprintId: 'relationship-invalid',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(7),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        ack.reason,
        FootprintMapPlaybackSelectionRejectionReason.relationshipInvalid,
      );
      controller.dispose();
    });

    test('current-already-target still returns accepted and reacquires camera',
        () {
      final controller = _controller(selectedFootprintId: 'b');
      const token = FootprintMapRequestToken(8);

      final ack = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: token,
        isMapReady: false,
      ) as FootprintMapPlaybackSelectionAccepted;

      expect(ack.currentFootprintId, 'b');
      expect(
        ack.cameraDisposition,
        FootprintMapPlaybackCameraDisposition.waitingForMap,
      );
      expect(controller.state.pendingLatestTarget?.requestToken, token);
      expect(
        controller.state.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.playback,
      );
      controller.dispose();
    });

    test('rejects a superseded request token', () {
      final controller = _controller();
      const oldToken = FootprintMapRequestToken(9);
      const newToken = FootprintMapRequestToken(10);
      controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: oldToken,
        isMapReady: true,
      );
      controller.selectForPlayback(
        footprintId: 'c',
        expectedTripId: 'trip-a',
        requestToken: newToken,
        isMapReady: true,
      );

      final stale = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: oldToken,
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        stale.reason,
        FootprintMapPlaybackSelectionRejectionReason.requestSuperseded,
      );
      expect(controller.currentFootprintId, 'c');
      controller.dispose();
    });

    test('disposed controller returns a typed rejection', () {
      final controller = _controller()..dispose();

      final ack = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(11),
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;

      expect(
        ack.reason,
        FootprintMapPlaybackSelectionRejectionReason.disposed,
      );
    });

    test('preview selection requires a frame and does not create camera work',
        () {
      final controller = _controller(mapMode: FootprintMapMode.preview);

      final ack = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: const FootprintMapRequestToken(12),
        isMapReady: false,
      ) as FootprintMapPlaybackSelectionAccepted;

      expect(
        ack.cameraDisposition,
        FootprintMapPlaybackCameraDisposition.previewFrameRequired,
      );
      expect(ack.cameraGeneration, isNull);
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      controller.dispose();
    });
  });

  group('Playback camera token pipeline', () {
    test('pending target retains token and playback cause', () {
      final controller = _controller();
      const token = FootprintMapRequestToken(20);
      _select(controller, token: token);

      final target = controller.state.pendingLatestTarget!;
      expect(target.requestToken, token);
      expect(target.cause, FootprintMapSelectionCause.playback);
      expect(
        target.navigationGeneration,
        controller.state.navigationGeneration,
      );
      controller.dispose();
    });

    testWidgets('ready target retains token', (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(21);
      _select(controller, token: token);

      await tester.pump(const Duration(milliseconds: 101));

      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget?.requestToken, token);
      expect(
        controller.state.readyCameraTarget?.cause,
        FootprintMapSelectionCause.playback,
      );
      controller.dispose();
    });

    testWidgets('executing target retains token', (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(22);
      _select(controller, token: token);
      final target = await _readyTarget(tester, controller);

      expect(controller.beginCameraExecution(target), isTrue);

      expect(controller.state.executingCameraTarget?.requestToken, token);
      expect(
        controller.state.executingCameraTarget?.cause,
        FootprintMapSelectionCause.playback,
      );
      controller.dispose();
    });

    testWidgets('completion fact retains token, IDs and generations',
        (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(23);
      _select(controller, token: token);
      final target = await _readyTarget(tester, controller);
      controller.beginCameraExecution(target);

      final fact = controller.completeCameraWithFact(
        generation: target.generation,
        footprintId: target.footprintId,
        kind: FootprintMapCameraStableKind.cameraAnimated,
      )!;

      expect(fact.requestToken, token);
      expect(fact.footprintId, 'b');
      expect(fact.cameraGeneration, target.generation);
      expect(fact.navigationGeneration, target.navigationGeneration);
      expect(fact.cause, FootprintMapSelectionCause.playback);
      controller.dispose();
    });

    testWidgets('waiting-for-map target becomes ready with the same token',
        (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(24);

      final ack = _select(
        controller,
        token: token,
        isMapReady: false,
      );
      expect(
        ack.cameraDisposition,
        FootprintMapPlaybackCameraDisposition.waitingForMap,
      );

      await tester.pump(const Duration(milliseconds: 101));

      expect(controller.state.readyCameraTarget?.requestToken, token);
      controller.dispose();
    });

    testWidgets('cancel before map-ready prevents later target execution',
        (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(25);
      _select(controller, token: token, isMapReady: false);

      expect(
        controller.cancelAutomaticCamera(requestToken: token),
        FootprintMapAutomaticCameraCancelResult.cancelled,
      );
      await tester.pump(const Duration(milliseconds: 150));

      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);
      controller.dispose();
    });
  });

  group('precise Playback camera cancellation', () {
    test('matching pending target is cancelled and current is preserved', () {
      final controller = _controller();
      const token = FootprintMapRequestToken(30);
      _select(controller, token: token);
      final generation = controller.state.cameraGeneration;

      expect(
        controller.cancelAutomaticCamera(requestToken: token),
        FootprintMapAutomaticCameraCancelResult.cancelled,
      );

      expect(controller.currentFootprintId, 'b');
      expect(controller.state.cameraGeneration, greaterThan(generation));
      expect(controller.state.pendingLatestTarget, isNull);
      controller.dispose();
    });

    testWidgets('matching ready target is cancelled', (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(31);
      _select(controller, token: token);
      await _readyTarget(tester, controller);

      expect(
        controller.cancelAutomaticCamera(requestToken: token),
        FootprintMapAutomaticCameraCancelResult.cancelled,
      );
      expect(controller.state.readyCameraTarget, isNull);
      controller.dispose();
    });

    testWidgets('matching executing target is cancelled', (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(32);
      _select(controller, token: token);
      final target = await _readyTarget(tester, controller);
      controller.beginCameraExecution(target);

      expect(
        controller.cancelAutomaticCamera(requestToken: token),
        FootprintMapAutomaticCameraCancelResult.cancelled,
      );

      expect(controller.state.executingCameraTarget, isNull);
      expect(
        controller.completeCamera(
          generation: target.generation,
          footprintId: target.footprintId,
        ),
        isFalse,
      );
      controller.dispose();
    });

    test('wrong token is a generation-preserving no-op', () {
      final controller = _controller();
      _select(controller, token: const FootprintMapRequestToken(33));
      final generation = controller.state.cameraGeneration;

      expect(
        controller.cancelAutomaticCamera(
          requestToken: const FootprintMapRequestToken(999),
        ),
        FootprintMapAutomaticCameraCancelResult.noMatchingTarget,
      );

      expect(controller.state.cameraGeneration, generation);
      expect(controller.state.pendingLatestTarget, isNotNull);
      controller.dispose();
    });

    test('non-Playback Camera is protected from cancellation', () {
      final controller = _controller();
      controller.selectMarker('b');
      final generation = controller.state.cameraGeneration;

      expect(
        controller.cancelAutomaticCamera(
          requestToken: const FootprintMapRequestToken(34),
        ),
        FootprintMapAutomaticCameraCancelResult.noMatchingTarget,
      );

      expect(controller.state.cameraGeneration, generation);
      expect(
        controller.state.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.marker,
      );
      controller.dispose();
    });

    test('newer manual Camera cannot be cancelled by old Playback token', () {
      final controller = _controller();
      const token = FootprintMapRequestToken(35);
      _select(controller, token: token);
      controller.selectMarker('c');
      final manualTarget = controller.state.pendingLatestTarget!;

      expect(
        controller.cancelAutomaticCamera(requestToken: token),
        FootprintMapAutomaticCameraCancelResult.noMatchingTarget,
      );

      expect(controller.state.pendingLatestTarget, same(manualTarget));
      expect(manualTarget.cause, FootprintMapSelectionCause.marker);
      expect(manualTarget.requestToken, isNull);
      final lateSelection = controller.selectForPlayback(
        footprintId: 'b',
        expectedTripId: 'trip-a',
        requestToken: token,
        isMapReady: true,
      ) as FootprintMapPlaybackSelectionRejected;
      expect(
        lateSelection.reason,
        FootprintMapPlaybackSelectionRejectionReason.requestSuperseded,
      );
      expect(controller.state.pendingLatestTarget, same(manualTarget));
      controller.dispose();
    });
  });

  group('typed stable and failure facts', () {
    for (final kind in FootprintMapCameraStableKind.values) {
      testWidgets('stable ${kind.name} reports the exact Playback target',
          (tester) async {
        final controller = _controller();
        final token = FootprintMapRequestToken(40 + kind.index);
        _select(controller, token: token);
        final target = await _readyTarget(tester, controller);
        controller.beginCameraExecution(target);

        final fact = controller.completeCameraWithFact(
          generation: target.generation,
          footprintId: target.footprintId,
          kind: kind,
        )!;

        expect(fact.kind, kind);
        expect(fact.requestToken, token);
        expect(fact.footprintId, target.footprintId);
        expect(fact.cameraGeneration, target.generation);
        expect(fact.cause, FootprintMapSelectionCause.playback);
        controller.dispose();
      });
    }

    testWidgets('move rejection produces a typed failure fact', (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(44);
      _select(controller, token: token);
      final target = await _readyTarget(tester, controller);
      controller.beginCameraExecution(target);

      final fact = controller.failCameraExecutionWithFact(
        generation: target.generation,
        footprintId: target.footprintId,
        reason: FootprintMapCameraFailureReason.moveRejected,
      )!;

      expect(fact.reason, FootprintMapCameraFailureReason.moveRejected);
      expect(fact.requestToken, token);
      expect(fact.cameraGeneration, target.generation);
      expect(fact.footprintId, target.footprintId);
      controller.dispose();
    });

    testWidgets('animation without an accepted move has a distinct reason',
        (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(45);
      _select(controller, token: token);
      final target = await _readyTarget(tester, controller);
      controller.beginCameraExecution(target);

      final fact = controller.failCameraExecutionWithFact(
        generation: target.generation,
        footprintId: target.footprintId,
        reason: FootprintMapCameraFailureReason.animationProducedNoAcceptedMove,
      )!;

      expect(
        fact.reason,
        FootprintMapCameraFailureReason.animationProducedNoAcceptedMove,
      );
      expect(fact.requestToken, token);
      controller.dispose();
    });

    testWidgets('stale completion and failure produce no typed fact',
        (tester) async {
      final controller = _controller();
      const oldToken = FootprintMapRequestToken(46);
      _select(controller, token: oldToken);
      final oldTarget = await _readyTarget(tester, controller);
      controller.beginCameraExecution(oldTarget);
      _select(
        controller,
        footprintId: 'c',
        token: const FootprintMapRequestToken(47),
      );

      expect(
        controller.completeCameraWithFact(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
          kind: FootprintMapCameraStableKind.cameraAnimated,
        ),
        isNull,
      );
      expect(
        controller.failCameraExecutionWithFact(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
          reason: FootprintMapCameraFailureReason.unknown,
        ),
        isNull,
      );
      controller.dispose();
    });
  });

  group('refresh and lifecycle suppression', () {
    testWidgets('coordinate refresh defaults to a latest Camera target',
        (tester) async {
      final controller = _controller();
      const token = FootprintMapRequestToken(50);
      _select(controller, footprintId: 'a', token: token);

      controller.updateData(
        footprints: _updatedCoordinate('a', 32.1, 122.1),
        trips: _trips(),
      );
      await tester.pump(const Duration(milliseconds: 101));

      final target = controller.state.readyCameraTarget!;
      expect(target.lat, 32.1);
      expect(target.lng, 122.1);
      expect(target.requestToken, token);
      expect(target.cause, FootprintMapSelectionCause.playback);
      controller.dispose();
    });

    test('coordinate refresh suppression invalidates old Camera only', () {
      final controller = _controller();
      const token = FootprintMapRequestToken(51);
      _select(controller, footprintId: 'a', token: token);
      final generation = controller.state.cameraGeneration;

      controller.updateData(
        footprints: _updatedCoordinate('a', 32.2, 122.2),
        trips: _trips(),
        refreshCurrentCamera: false,
      );

      expect(controller.currentFootprintId, 'a');
      expect(controller.state.cameraGeneration, greaterThan(generation));
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);

      controller.returnToCurrentFootprint();
      expect(controller.state.pendingLatestTarget?.lat, 32.2);
      expect(controller.state.pendingLatestTarget?.lng, 122.2);
      controller.dispose();
    });

    test('lifecycle restore defaults to return-to-current', () {
      final controller = _controller();
      controller.setLifecycle(FootprintMapLifecycle.inactive);

      controller.setLifecycle(FootprintMapLifecycle.active);

      expect(controller.state.pendingLatestTarget?.footprintId, 'a');
      expect(
        controller.state.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.returnToCurrent,
      );
      controller.dispose();
    });

    test('lifecycle restore suppression does not return-to-current', () {
      final controller = _controller();
      controller.setLifecycle(FootprintMapLifecycle.inactive);

      controller.setLifecycle(
        FootprintMapLifecycle.active,
        restoreCurrentCamera: false,
      );

      expect(controller.currentFootprintId, 'a');
      expect(controller.state.cameraPhase, FootprintMapCameraPhase.idle);
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      expect(controller.state.executingCameraTarget, isNull);
      controller.dispose();
    });
  });

  group('exit explicit Trip scope', () {
    test('exits to Global, preserves valid current and does not focus Camera',
        () {
      final controller = _controller(selectedFootprintId: 'b');

      final result = controller.exitExplicitTripScopeToGlobal(
        expectedTripId: 'trip-a',
      ) as FootprintMapExitExplicitTripScopeAccepted;

      expect(result.navigationScope.kind, FootprintNavigationScopeKind.global);
      expect(
        result.navigationScope.origin,
        FootprintNavigationScopeOrigin.defaultGlobal,
      );
      expect(result.currentFootprintId, 'b');
      expect(
        controller.state.navigationResult.orderedFootprintIds,
        contains('outside'),
      );
      expect(controller.state.pendingLatestTarget, isNull);
      expect(controller.state.readyCameraTarget, isNull);
      controller.dispose();
    });

    test('does not auto-select the first Global item', () {
      final controller = _controller(selectedFootprintId: null);

      final result = controller.exitExplicitTripScopeToGlobal(
        expectedTripId: 'trip-a',
      ) as FootprintMapExitExplicitTripScopeAccepted;

      expect(result.navigationScope.kind, FootprintNavigationScopeKind.global);
      expect(result.currentFootprintId, isNull);
      expect(controller.currentFootprintId, isNull);
      controller.dispose();
    });

    test('clears an invalid current after the explicit Trip is deleted', () {
      final controller = _controller();
      controller.updateData(
        footprints: _footprints(),
        trips: [
          _trip('trip-b', ['outside']),
        ],
        refreshCurrentCamera: false,
      );
      expect(controller.currentFootprintId, isNull);

      final result = controller.exitExplicitTripScopeToGlobal(
        expectedTripId: 'trip-a',
      ) as FootprintMapExitExplicitTripScopeAccepted;

      expect(result.navigationScope.kind, FootprintNavigationScopeKind.global);
      expect(result.currentFootprintId, isNull);
      expect(controller.state.pendingLatestTarget, isNull);
      controller.dispose();
    });

    test('rejects an unexpected explicit Trip without changing scope', () {
      final controller = _controller();

      final result = controller.exitExplicitTripScopeToGlobal(
        expectedTripId: 'trip-b',
      ) as FootprintMapExitExplicitTripScopeRejected;

      expect(
        result.reason,
        FootprintMapExitExplicitTripScopeRejectionReason.unexpectedTripScope,
      );
      expect(
        controller.state.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      controller.dispose();
    });
  });
}

FootprintMapNavigationController _controller({
  String? selectedFootprintId = 'a',
  String? explicitTripId = 'trip-a',
  FootprintMapMode mapMode = FootprintMapMode.online,
  List<Footprint>? footprints,
  List<Trip>? trips,
}) {
  return FootprintMapNavigationController(
    footprints: footprints ?? _footprints(),
    trips: trips ?? _trips(),
    selectedFootprintId: selectedFootprintId,
    explicitTripId: explicitTripId,
    mapMode: mapMode,
  );
}

FootprintMapPlaybackSelectionAccepted _select(
  FootprintMapNavigationController controller, {
  String footprintId = 'b',
  required FootprintMapRequestToken token,
  bool isMapReady = true,
}) {
  return controller.selectForPlayback(
    footprintId: footprintId,
    expectedTripId: 'trip-a',
    requestToken: token,
    isMapReady: isMapReady,
  ) as FootprintMapPlaybackSelectionAccepted;
}

Future<FootprintMapCameraTarget> _readyTarget(
  WidgetTester tester,
  FootprintMapNavigationController controller,
) async {
  await tester.pump(const Duration(milliseconds: 101));
  return controller.state.readyCameraTarget!;
}

List<Footprint> _updatedCoordinate(
  String footprintId,
  double lat,
  double lng,
) {
  return [
    for (final footprint in _footprints())
      footprint.id == footprintId
          ? footprint.copyWith(lat: lat, lng: lng)
          : footprint,
  ];
}

List<Footprint> _footprints() => [
      _footprint('a', 'trip-a', 31.1, 121.1, 1),
      _footprint('b', 'trip-a', 31.2, 121.2, 2),
      _footprint('c', 'trip-a', 31.3, 121.3, 3),
      _footprint('outside', 'trip-b', 32.1, 122.1, 4),
    ];

List<Trip> _trips() => [
      _trip('trip-a', ['a', 'b', 'c']),
      _trip('trip-b', ['outside']),
    ];

Footprint _footprint(
  String id,
  String tripId,
  double lat,
  double lng,
  int day,
) {
  return Footprint(
    id: id,
    name: id,
    lat: lat,
    lng: lng,
    tripId: tripId,
  ).withVisitTime(FlexibleTime.date(2025, 1, day));
}

Trip _trip(String id, List<String> footprintIds) {
  return Trip(
    id: id,
    title: id,
    startDate: DateTime(2025),
    endDate: DateTime(2025, 1, 31),
    footprintIds: footprintIds,
  );
}
