import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/data/models/admin_settings.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/admin_settings_repository.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';
import 'package:travel_mate/features/map/presentation/controllers/footprint_map_navigation_controller.dart';
import 'package:travel_mate/features/map/presentation/controllers/map_playback_coordinator.dart';
import 'package:travel_mate/features/map/presentation/controllers/travel_playback_controller.dart';
import 'package:travel_mate/features/map/presentation/pages/map_page.dart';
import 'package:travel_mate/features/map/presentation/providers/map_providers.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_map_marker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('real FlutterMap Playback coordinator pipeline', () {
    testWidgets('1 Start selects, presents, then starts exactly one dwell',
        (tester) async {
      final state = await _pumpHarness(tester);

      state.start();
      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      expect(state.scheduler.activeCount, 0);
      await state.present(tester);

      _expectPlayingCurrent(state, 'a', 0);
      expect(
        state.events
            .where(
              (event) =>
                  event.type ==
                  TravelPlaybackUiEventType.automaticCurrentPresented,
            )
            .length,
        1,
      );
      expect(
        state.stableFacts.single.kind,
        FootprintMapCameraStableKind.alreadyInsideSafeViewport,
      );
    });

    testWidgets('2 A dwell selects B and B stable creates one new dwell',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start();
      await state.present(tester);
      final aTask = state.scheduler.latest;

      aTask.fire();
      expect(aTask.isActive, isFalse);
      expect(state.scheduler.activeCount, 0);
      expect(state.navigation.currentFootprintId, 'b');
      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      await state.present(tester);

      _expectPlayingCurrent(state, 'b', 1);
      expect(state.scheduler.latest, isNot(same(aTask)));
    });

    testWidgets('3 pause during real Camera cancels animation and timer',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 30));
      final oldTarget = state.startedTargets.last;
      expect(state.mapState.debugCameraAnimating, isTrue);

      state.playback.pause(TravelPlaybackPauseReason.user);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.scheduler.activeCount, 0);
      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(state.navigation.currentFootprintId, 'b');
      expect(
        state.navigation.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );
    });

    testWidgets('4 stable from a paused old pipeline is rejected',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 20));
      final old = state.startedTargets.last;
      state.playback.pause(TravelPlaybackPauseReason.user);
      state.coordinator.handleCameraStable(
        FootprintMapCameraStableFact(
          requestToken: old.requestToken,
          footprintId: old.footprintId,
          navigationGeneration: old.navigationGeneration,
          cameraGeneration: old.generation,
          cause: FootprintMapSelectionCause.playback,
          kind: FootprintMapCameraStableKind.cameraAnimated,
        ),
      );

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('5 a real drag auto-pauses Playback', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      await tester.timedDrag(
        find.byType(FlutterMap),
        const Offset(100, 0),
        const Duration(milliseconds: 180),
      );
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.navigation.currentFootprintId, 'a');
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('6 a real scroll wheel auto-pauses Playback', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final center = tester.getCenter(find.byType(FlutterMap));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('7 map tool pauses before its user Camera move',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 25));
      expect(state.mapState.debugCameraAnimating, isTrue);

      await tester.tap(find.byTooltip('放大地图'));
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(state.navigation.currentFootprintId, 'b');
    });

    testWidgets('8 marker in Snapshot pauses and syncs resume anchor',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleMarkerSelectionRequested('b');
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.markerSelection,
      );
      expect(state.playback.state.resumeIndex, 1);
      _expectCurrentFacts(state, 'b');
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('9 excluded marker is viewable without changing resume anchor',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleMarkerSelectionRequested('x');
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.markerSelection,
      );
      expect(state.playback.state.resumeIndex, 0);
      _expectCurrentFacts(state, 'x');
    });

    testWidgets('10 marker outside explicit Trip is rejected', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleMarkerSelectionRequested('z');
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.markerSelection,
      );
      _expectCurrentFacts(state, 'a');
      expect(
        state.events.last.selectionRejectionReason,
        TravelPlaybackSelectionRejectionReason.outsideScope,
      );
    });

    testWidgets('11 Playback Previous uses Snapshot target', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await state.present(tester);

      state.coordinator.handleManualStep(TravelPlaybackStepDirection.previous);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.playback.state.resumeIndex, 0);
      _expectCurrentFacts(state, 'a');
      expect(
        state.navigation.state.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.previous,
      );
    });

    testWidgets('12 Playback Next uses Snapshot target', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleManualStep(TravelPlaybackStepDirection.next);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.playback.state.resumeIndex, 1);
      _expectCurrentFacts(state, 'b');
      expect(
        state.navigation.state.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.next,
      );
    });

    testWidgets('13 map not ready remains preparing with zero timer',
        (tester) async {
      final state = await _pumpHarness(tester, showMap: false);
      state.start();
      await tester.pump(const Duration(milliseconds: 150));

      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      expect(state.navigation.state.readyCameraTarget, isNotNull);
      expect(state.scheduler.activeCount, 0);

      state.setShowMap(true);
      await tester.pump();
      await state.present(tester);
      _expectPlayingCurrent(state, 'a', 0);
    });

    testWidgets('14 cancel before map ready never revives old target',
        (tester) async {
      final state = await _pumpHarness(tester, showMap: false);
      state.start();
      final oldGeneration = state.navigation.state.cameraGeneration;
      state.playback.pause(TravelPlaybackPauseReason.user);
      await tester.pump(const Duration(milliseconds: 150));
      state.setShowMap(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(
        state.navigation.state.cameraGeneration,
        greaterThan(oldGeneration),
      );
      expect(state.startedTargets, isEmpty);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('15 typed Camera failure pauses once and never retries',
        (tester) async {
      final state = await _pumpHarness(tester, showMap: false);
      state.start();
      await tester.pump(const Duration(milliseconds: 101));
      final target = state.navigation.state.readyCameraTarget!;
      expect(state.navigation.beginCameraExecution(target), isTrue);
      final fact = state.navigation.failCameraExecutionWithFact(
        generation: target.generation,
        footprintId: target.footprintId,
        reason: FootprintMapCameraFailureReason.mapUnavailable,
      );
      state.coordinator.handleCameraFailure(fact);

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.cameraFailure,
      );
      expect(
        state.events.where(
          (event) => event.type == TravelPlaybackUiEventType.cameraFailure,
        ),
        hasLength(1),
      );
      expect(state.scheduler.activeCount, 0);
      expect(state.navigation.currentFootprintId, 'a');
    });

    testWidgets('16 already-safe camera stable starts one dwell',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start();
      await state.present(tester);

      expect(
        state.stableFacts.last.kind,
        FootprintMapCameraStableKind.alreadyInsideSafeViewport,
      );
      expect(state.scheduler.activeCount, 1);
    });

    testWidgets('17 far target uses immediate stable then one dwell',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start(ids: const ['far', 'b']);
      await state.present(tester);

      expect(state.navigation.currentFootprintId, 'far');
      expect(
        state.stableFacts.last.kind,
        FootprintMapCameraStableKind.immediateMove,
      );
      expect(state.scheduler.activeCount, 1);
    });

    testWidgets('18 speed change replaces dwell without Camera replay',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final targetCount = state.startedTargets.length;
      final oldTask = state.scheduler.latest;

      state.playback.setSpeed(TravelPlaybackSpeed.double);
      await tester.pump();

      expect(oldTask.isActive, isFalse);
      expect(state.scheduler.activeCount, 1);
      expect(state.scheduler.latest.duration, const Duration(seconds: 2));
      expect(state.startedTargets, hasLength(targetCount));
      _expectCurrentFacts(state, 'a');
    });

    testWidgets('19 Reduce Motion on rebuilds active Camera as immediate',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 25));
      expect(state.mapState.debugCameraAnimating, isTrue);

      state.coordinator.handleReduceMotionChanged(true);
      await tester.pump();
      await tester.pump();

      expect(state.navigation.state.reduceMotion, isTrue);
      _expectPlayingCurrent(state, 'b', 1);
      expect(
        state.stableFacts.last.kind,
        FootprintMapCameraStableKind.immediateMove,
      );
    });

    testWidgets('20 Reduce Motion off rebuilds only latest presentation',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.coordinator.handleReduceMotionChanged(true);
      state.start(ids: const ['b', 'c']);
      await tester.pump(const Duration(milliseconds: 30));

      state.coordinator.handleReduceMotionChanged(false);
      await state.present(tester);

      expect(state.navigation.state.reduceMotion, isFalse);
      expect(state.playback.state.status, TravelPlaybackStatus.playing);
      expect(state.scheduler.activeCount, 1);
      expect(state.startedTargets.last.footprintId, 'b');
    });

    testWidgets('21 Online to Preview pauses and cancels old camera',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.setMode(FootprintMapMode.preview);
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.modeChanged,
      );
      expect(state.scheduler.activeCount, 0);
      expect(
        state.navigation.state.cameraPhase,
        FootprintMapCameraPhase.notApplicable,
      );
      _expectCurrentFacts(state, 'a');
    });

    testWidgets('22 Preview post-frame stable starts Playback without Camera',
        (tester) async {
      final state = await _pumpHarness(
        tester,
        mapMode: FootprintMapMode.preview,
      );
      state.start();
      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      await tester.pump();

      _expectPlayingCurrent(state, 'a', 0);
      expect(state.startedTargets, isEmpty);
      expect(state.navigation.state.readyCameraTarget, isNull);
    });

    testWidgets('23 Preview to Online waits for real Camera on resume',
        (tester) async {
      final state = await _pumpHarness(
        tester,
        mapMode: FootprintMapMode.preview,
      );
      state.start();
      await tester.pump();
      state.setMode(FootprintMapMode.online);
      await tester.pump();
      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.navigation.state.pendingLatestTarget, isNull);

      expect(state.playback.resume(), isTrue);
      expect(state.scheduler.activeCount, 0);
      await state.present(tester);
      _expectPlayingCurrent(state, 'a', 0);
      expect(state.startedTargets, isNotEmpty);
    });

    testWidgets('24 lifecycle inactive pauses and cancels progression',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleLifecycleChanged(FootprintMapLifecycle.inactive);
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.lifecycle,
      );
      expect(state.navigation.state.lifecycle, FootprintMapLifecycle.inactive);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('25 lifecycle active does not restore paused Camera',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.coordinator.handleLifecycleChanged(FootprintMapLifecycle.inactive);
      final generation = state.navigation.state.cameraGeneration;

      state.coordinator.handleLifecycleChanged(FootprintMapLifecycle.active);
      await tester.pump(const Duration(milliseconds: 150));

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.navigation.state.cameraGeneration, generation);
      expect(state.navigation.state.pendingLatestTarget, isNull);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('26 pending current coordinate refresh uses latest on resume',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start(ids: const ['b', 'c']);
      final old = state.navigation.state.pendingLatestTarget!;

      state.refreshCoordinate('b', 31.2404, 121.5437);
      await tester.pump(const Duration(milliseconds: 150));

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.dataChanged,
      );
      expect(state.navigation.state.pendingLatestTarget, isNull);
      expect(state.startedTargets, isEmpty);
      expect(state.playback.resume(), isTrue);
      expect(state.navigation.state.pendingLatestTarget!.lat, 31.2404);
      expect(state.navigation.state.pendingLatestTarget!.lng, 121.5437);
      expect(
        state.navigation.state.cameraGeneration,
        greaterThan(old.generation),
      );
    });

    testWidgets('27 active coordinate refresh stops old animation',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start(ids: const ['b', 'c']);
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 25));
      final old = state.startedTargets.last;
      expect(state.mapState.debugCameraAnimating, isTrue);

      state.refreshCoordinate('b', 31.2404, 121.5437);
      await tester.pump();

      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.dataChanged,
      );
      expect(
        state.navigation.completeCamera(
          generation: old.generation,
          footprintId: old.footprintId,
        ),
        isFalse,
      );
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('28 metadata refresh does not pause, replay, or restart dwell',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final task = state.scheduler.latest;
      final generation = state.playback.state.generation;
      final targetCount = state.startedTargets.length;

      state.refreshMetadata('a', 'Updated A');
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.playing);
      expect(state.playback.state.generation, generation);
      expect(state.scheduler.latest, same(task));
      expect(state.startedTargets, hasLength(targetCount));
      expect(find.text('Updated A'), findsOneWidget);
    });

    testWidgets('29 deleting current pauses and never auto-selects successor',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.removeFootprint('a');
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.currentUnavailable,
      );
      expect(state.navigation.currentFootprintId, isNull);
      expect(state.selectedFact, isNull);
      expect(state.scheduler.activeCount, 0);
      expect(state.playback.state.playableFootprintIds, ['b', 'c']);
      expect(state.playback.resume(), isTrue);
      expect(state.navigation.currentFootprintId, 'b');
    });

    testWidgets('30 deleting next during dwell keeps current timer',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final task = state.scheduler.latest;

      state.removeFootprint('b');
      await tester.pump();

      expect(state.scheduler.latest, same(task));
      expect(state.scheduler.activeCount, 1);
      expect(state.playback.state.playableFootprintIds, ['a', 'c']);
      task.fire();
      expect(state.navigation.currentFootprintId, 'c');
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('31 deleting pending next retargets its live successor',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      expect(state.navigation.currentFootprintId, 'b');

      state.removeFootprint('b');
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      expect(state.navigation.currentFootprintId, 'c');
      expect(state.playback.state.pendingNextIndex, 1);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('32 Trip deletion exits to Global and retains valid current',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.deletePlaybackTrip(removeCurrent: false);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.idle);
      expect(
        state.navigation.state.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );
      expect(state.navigation.currentFootprintId, 'a');
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('33 Trip deletion also safely clears a deleted current',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.deletePlaybackTrip(removeCurrent: true);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.idle);
      expect(
        state.navigation.state.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );
      expect(state.navigation.currentFootprintId, isNull);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('34 Card Close clears current but preserves resumable snapshot',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      state.coordinator.handleCardCloseRequested();
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.cardClosed,
      );
      expect(state.navigation.currentFootprintId, isNull);
      expect(state.playback.state.playableFootprintIds, ['a', 'b', 'c']);
      expect(state.playback.resume(), isTrue);
      await state.present(tester);
      _expectPlayingCurrent(state, 'a', 0);
    });

    testWidgets('35 dispose during Camera leaves no late callback',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.scheduler.latest.fire();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 25));
      expect(state.mapState.debugCameraAnimating, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull);
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('36 dispose during dwell cancels its scheduled task',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final task = state.scheduler.latest;

      await tester.pumpWidget(const SizedBox.shrink());
      task.fire(evenIfCancelled: true);
      await tester.pump();

      expect(task.isActive, isFalse);
      expect(tester.takeException(), isNull);
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('37 stale Ack after a new pipeline cannot advance state',
        (tester) async {
      final state = await _pumpHarness(tester, showMap: false);
      state.start();
      final oldIntent = state.selectionEffects.last.intent;
      state.playback.pause(TravelPlaybackPauseReason.user);
      expect(state.playback.resume(), isTrue);
      final generation = state.playback.state.generation;

      state.playback.handleSelectionAck(
        TravelPlaybackSelectionAccepted(
          requestToken: oldIntent.requestToken,
          playbackGeneration: oldIntent.playbackGeneration,
          currentFootprintId: oldIntent.footprintId,
          navigationScopeTripId: oldIntent.expectedTripId,
          navigationGeneration: 999,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      );

      expect(state.playback.state.generation, generation);
      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('38 stale stable after a new pipeline cannot start dwell',
        (tester) async {
      final state = await _pumpHarness(tester, showMap: false);
      state.start();
      final old = state.navigation.state.pendingLatestTarget!;
      state.playback.pause(TravelPlaybackPauseReason.user);
      state.playback.resume();

      state.coordinator.handleCameraStable(
        FootprintMapCameraStableFact(
          requestToken: old.requestToken,
          footprintId: old.footprintId,
          navigationGeneration: old.navigationGeneration,
          cameraGeneration: old.generation,
          cause: FootprintMapSelectionCause.playback,
          kind: FootprintMapCameraStableKind.immediateMove,
        ),
      );

      expect(state.playback.state.status, TravelPlaybackStatus.preparing);
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('39 every Camera and Timer transition keeps timer count <= 1',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start();
      expect(state.playback.activeDwellTimerCount, lessThanOrEqualTo(1));
      await state.present(tester);
      expect(state.playback.activeDwellTimerCount, 1);
      state.playback.setSpeed(TravelPlaybackSpeed.double);
      expect(state.playback.activeDwellTimerCount, 1);
      state.scheduler.latest.fire();
      expect(state.playback.activeDwellTimerCount, 0);
      await state.present(tester);
      expect(state.playback.activeDwellTimerCount, 1);
      state.coordinator.handleUserMapInteraction();
      expect(state.playback.activeDwellTimerCount, 0);
    });

    testWidgets('40 provider-style rebuild does not duplicate selection Ack',
        (tester) async {
      final state = await _pumpHarness(tester);
      state.start();
      final selectionCount = state.selectionEffects.length;
      final cameraGeneration = state.navigation.state.cameraGeneration;

      state.coordinator.handleMapModeChanged(FootprintMapMode.online);
      state.coordinator.updateData(
        footprints: state.footprints,
        trips: state.trips,
      );
      await tester.pump();
      await state.present(tester);

      expect(state.selectionEffects, hasLength(selectionCount));
      expect(state.navigation.state.cameraGeneration, cameraGeneration);
      final selectedMarkers = tester
          .widgetList<FootprintMapMarker>(find.byType(FootprintMapMarker))
          .where((marker) => marker.selected);
      expect(selectedMarkers, hasLength(1));
      expect(selectedMarkers.single.footprint.id, 'a');
      expect(find.byType(FootprintInfoCard), findsOneWidget);
      _expectPlayingCurrent(state, 'a', 0);
    });

    testWidgets('41 stale Preview frame cannot start an Online dwell',
        (tester) async {
      final state = await _pumpHarness(
        tester,
        mapMode: FootprintMapMode.preview,
      );
      state.start();
      state.setMode(FootprintMapMode.online);
      await tester.pump();

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.modeChanged,
      );
      expect(state.scheduler.activeCount, 0);
      expect(state.startedTargets, isEmpty);
    });

    testWidgets('42 Reduce Motion while paused creates no Camera or dwell',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      state.playback.pause(TravelPlaybackPauseReason.user);
      final cameraGeneration = state.navigation.state.cameraGeneration;

      state.coordinator.handleReduceMotionChanged(true);
      await tester.pump(const Duration(milliseconds: 150));

      expect(state.playback.state.status, TravelPlaybackStatus.paused);
      expect(state.navigation.state.reduceMotion, isTrue);
      expect(state.navigation.state.cameraGeneration, cameraGeneration);
      expect(state.startedTargets, hasLength(1));
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('43 a real pinch auto-pauses Playback', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final center = tester.getCenter(find.byType(FlutterMap));
      final first = await tester.startGesture(center - const Offset(30, 0));
      final second = await tester.startGesture(center + const Offset(30, 0));

      await first.moveTo(center - const Offset(100, 0));
      await second.moveTo(center + const Offset(100, 0));
      await tester.pump();
      await first.up();
      await second.up();
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('44 a real double tap auto-pauses Playback', (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);
      final mapRect = tester.getRect(find.byType(FlutterMap));
      final point = mapRect.topLeft + const Offset(120, 120);

      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(point);
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.scheduler.activeCount, 0);
    });

    testWidgets('45 a real keyboard map move auto-pauses Playback',
        (tester) async {
      final state = await _pumpHarness(tester);
      await state.startAndPresent(tester);

      await tester.tap(find.byType(FlutterMap));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      expect(
        state.playback.state.pauseReason,
        TravelPlaybackPauseReason.gesture,
      );
      expect(state.scheduler.activeCount, 0);
    });
  });

  group('production MapPage and Provider Playback wiring', () {
    testWidgets(
        '46 Global starts explicit Trip closed loop with one provider Ack',
        (tester) async {
      final page = await _pumpProductionMapPage(tester);
      expect(
        page.controller.navigationState.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );

      final result = page.controller.startPlayback('trip-a');
      expect(result.started, isTrue);
      expect(
        page.controller.navigationState.navigationResult.scope,
        FootprintNavigationScope.trip(
          tripId: 'trip-a',
          label: 'Trip A',
          origin: FootprintNavigationScopeOrigin.explicitTrip,
        ),
      );
      expect(
        page.controller.playbackState.playableFootprintIds,
        ['a1', 'a2'],
      );
      expect(
        page.controller.playbackState.status,
        TravelPlaybackStatus.preparing,
      );
      await _presentProductionPage(tester);

      expect(
        page.controller.playbackState.status,
        TravelPlaybackStatus.playing,
      );
      expect(page.scheduler.activeCount, 1);
      expect(page.container.read(selectedFootprintIdProvider), 'a1');
      expect(page.controller.navigationState.currentFootprintId, 'a1');
      final selectedMarkers = tester
          .widgetList<FootprintMapMarker>(find.byType(FootprintMapMarker))
          .where((marker) => marker.selected);
      expect(selectedMarkers, hasLength(1));
      expect(selectedMarkers.single.footprint.id, 'a1');
      expect(
        tester
            .widget<FootprintInfoCard>(find.byType(FootprintInfoCard))
            .footprint
            ?.id,
        'a1',
      );
      expect(page.controller.selectionInvocationCount, 1);
      expect(page.controller.selectionAckCount, 1);

      await tester.pump();
      expect(page.controller.selectionInvocationCount, 1);
      expect(page.controller.selectionAckCount, 1);
      page.scheduler.latest.fire();
      expect(page.controller.navigationState.currentFootprintId, 'a2');
      expect(page.container.read(selectedFootprintIdProvider), 'a2');
      expect(
        page.controller.playbackState.playableFootprintIds,
        ['a1', 'a2'],
      );
      await _presentProductionPage(tester);
      expect(
        page.controller.playbackState.status,
        TravelPlaybackStatus.playing,
      );
      expect(page.scheduler.activeCount, 1);
      expect(
        page.controller.navigationState.navigationResult.scope.tripId,
        'trip-a',
      );
    });

    testWidgets('47 inferred Trip becomes explicit before Playback',
        (tester) async {
      final page = await _pumpProductionMapPage(
        tester,
        initialSelectedId: 'a2',
      );
      expect(
        page.controller.navigationState.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );

      final result = page.controller.startPlayback('trip-a');

      expect(result.started, isTrue);
      expect(
        page.controller.navigationState.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(page.controller.navigationState.currentFootprintId, 'a2');
      expect(page.controller.playbackState.pendingNextIndex, 1);
      await _presentProductionPage(tester);
      expect(
        page.controller.playbackState.status,
        TravelPlaybackStatus.playing,
      );
    });

    testWidgets('48 other Trip current switches to requested explicit Trip',
        (tester) async {
      final page = await _pumpProductionMapPage(
        tester,
        initialSelectedId: 'b1',
      );
      expect(
        page.controller.navigationState.navigationResult.scope.tripId,
        'trip-b',
      );

      final result = page.controller.startPlayback('trip-a');

      expect(result.started, isTrue);
      expect(
        page.controller.navigationState.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(
        page.controller.navigationState.navigationResult.scope.tripId,
        'trip-a',
      );
      expect(page.controller.playbackState.playableFootprintIds, ['a1', 'a2']);
      expect(page.controller.navigationState.currentFootprintId, 'a1');
      expect(page.container.read(selectedFootprintIdProvider), 'a1');
    });

    testWidgets('49 invalid requested Trip never plays or falls back Global',
        (tester) async {
      final page = await _pumpProductionMapPage(
        tester,
        initialSelectedId: 'b1',
      );
      final originalScope =
          page.controller.navigationState.navigationResult.scope;

      final result = page.controller.startPlayback('missing-trip');

      expect(result.started, isFalse);
      expect(
        result.snapshotBuildResult?.failure,
        TravelPlaybackSnapshotFailure.tripNotFound,
      );
      expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
      expect(page.scheduler.activeCount, 0);
      expect(
        page.controller.navigationState.navigationResult.scope,
        originalScope,
      );
      expect(
        page.controller.navigationState.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
      expect(page.controller.selectionInvocationCount, 0);
      expect(page.controller.selectionAckCount, 0);
    });

    testWidgets('49a invalid Trip relationship cannot establish scope',
        (tester) async {
      final shared = _productionFootprint(
        'shared',
        '',
        1,
        31,
        121,
      );
      final page = await _pumpProductionMapPage(
        tester,
        footprints: [shared],
        trips: [
          Trip(
            id: '',
            title: 'Invalid A',
            startDate: DateTime(2025),
            endDate: DateTime(2025, 1, 2),
            footprintIds: const ['shared'],
          ),
        ],
      );

      final result = page.controller.startPlayback('');

      expect(result.started, isFalse);
      expect(
        result.snapshotBuildResult?.failure,
        TravelPlaybackSnapshotFailure.invalidTripRelationship,
      );
      expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
      expect(page.scheduler.activeCount, 0);
      expect(
        page.controller.navigationState.navigationResult.scope.kind,
        FootprintNavigationScopeKind.global,
      );
    });

    testWidgets(
        '49b insufficient playable items establish scope but do not play',
        (tester) async {
      final exact = _productionFootprint(
        'single-exact',
        'single-trip',
        1,
        31,
        121,
      );
      final partial = Footprint(
        id: 'single-partial',
        name: 'Single Partial',
        lat: 31.1,
        lng: 121.1,
        tripId: 'single-trip',
      ).withVisitTime(FlexibleTime.year(2025));
      final page = await _pumpProductionMapPage(
        tester,
        footprints: [exact, partial],
        trips: [
          Trip(
            id: 'single-trip',
            title: 'Single Trip',
            startDate: DateTime(2025),
            endDate: DateTime(2025, 1, 2),
            footprintIds: const ['single-exact', 'single-partial'],
          ),
        ],
      );

      final result = page.controller.startPlayback('single-trip');

      expect(result.started, isFalse);
      expect(
        result.snapshotBuildResult?.failure,
        TravelPlaybackSnapshotFailure.insufficientPlayableFootprints,
      );
      expect(
        page.controller.navigationState.navigationResult.scope.origin,
        FootprintNavigationScopeOrigin.explicitTrip,
      );
      expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
      expect(page.scheduler.activeCount, 0);
      expect(page.controller.selectionInvocationCount, 0);
    });

    testWidgets('50 real Return To Current pauses playing and cancels dwell',
        (tester) async {
      final page = await _pumpProductionMapPage(tester);
      expect(page.controller.startPlayback('trip-a').started, isTrue);
      await _presentProductionPage(tester);
      final oldDwell = page.scheduler.latest;
      final playbackGeneration = page.controller.playbackState.generation;
      page.controller.setCurrentOutsideSafeViewport(true);
      await tester.pump();

      await tester.tap(find.text('返回当前足迹'));
      await tester.pump();

      expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
      expect(
        page.controller.playbackState.pauseReason,
        TravelPlaybackPauseReason.manualNavigation,
      );
      expect(
        page.controller.playbackState.generation,
        greaterThan(playbackGeneration),
      );
      expect(page.scheduler.activeCount, 0);
      expect(oldDwell.isActive, isFalse);
      expect(page.controller.navigationState.currentFootprintId, 'a1');
      expect(page.controller.playbackState.playableFootprintIds, ['a1', 'a2']);
      expect(
        page.controller.navigationState.pendingLatestTarget?.cause,
        FootprintMapSelectionCause.returnToCurrent,
      );

      oldDwell.fire(evenIfCancelled: true);
      await tester.pump(const Duration(seconds: 5));
      expect(page.controller.navigationState.currentFootprintId, 'a1');
      expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
      expect(page.scheduler.activeCount, 0);
    });

    testWidgets(
        '51 Return To Current cancels active Playback Camera before manual Camera',
        (tester) async {
      final page = await _pumpProductionMapPage(tester);
      expect(page.controller.startPlayback('trip-a').started, isTrue);
      await tester.pump(
        FootprintMapNavigationController.cameraCoalescingDuration +
            const Duration(milliseconds: 1),
      );
      await tester.pump(const Duration(milliseconds: 25));
      final oldTarget = page.controller.navigationState.executingCameraTarget!;
      expect(page.controller.cameraAnimating, isTrue);
      page.controller.setCurrentOutsideSafeViewport(true);
      await tester.pump();

      await tester.tap(find.text('返回当前足迹'));
      await tester.pump();

      expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
      expect(page.controller.cameraAnimating, isFalse);
      expect(page.scheduler.activeCount, 0);
      final manualTarget = page.controller.navigationState.pendingLatestTarget!;
      expect(manualTarget.cause, FootprintMapSelectionCause.returnToCurrent);
      expect(manualTarget.requestToken, isNull);
      expect(manualTarget.generation, greaterThan(oldTarget.generation));

      page.controller.deliverCameraStable(
        FootprintMapCameraStableFact(
          requestToken: oldTarget.requestToken,
          footprintId: oldTarget.footprintId,
          navigationGeneration: oldTarget.navigationGeneration,
          cameraGeneration: oldTarget.generation,
          cause: FootprintMapSelectionCause.playback,
          kind: FootprintMapCameraStableKind.cameraAnimated,
        ),
      );
      expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
      expect(page.scheduler.activeCount, 0);
      expect(
        page.controller.navigationState.pendingLatestTarget?.generation,
        manualTarget.generation,
      );

      await tester.pump(
        FootprintMapNavigationController.cameraCoalescingDuration +
            const Duration(milliseconds: 1),
      );
      await tester.pump();
      expect(
        page.controller.navigationState.cameraGeneration,
        manualTarget.generation,
      );
      expect(page.controller.navigationState.currentFootprintId, 'a1');
      expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
      expect(page.scheduler.activeCount, 0);
    });
  });
}

class _ProductionMapPage {
  const _ProductionMapPage({
    required this.controller,
    required this.scheduler,
    required this.container,
  });

  final MapPagePlaybackTestController controller;
  final _FakeScheduler scheduler;
  final ProviderContainer container;
}

Future<_ProductionMapPage> _pumpProductionMapPage(
  WidgetTester tester, {
  String? initialSelectedId,
  List<Footprint>? footprints,
  List<Trip>? trips,
}) async {
  await tester.binding.setSurfaceSize(const Size(1100, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = MapPagePlaybackTestController();
  final scheduler = _FakeScheduler();
  final pageFootprints = footprints ?? _productionFootprints();
  final pageTrips = trips ?? _productionTrips();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        footprintRepositoryProvider.overrideWithValue(
          _SyntheticFootprintRepository(pageFootprints),
        ),
        tripRepositoryProvider.overrideWithValue(
          _SyntheticTripRepository(pageTrips),
        ),
        photoRepositoryProvider.overrideWithValue(
          _SyntheticPhotoRepository(const []),
        ),
        adminSettingsRepositoryProvider.overrideWithValue(
          _SyntheticAdminSettingsRepository(const AdminSettings()),
        ),
        selectedFootprintIdProvider.overrideWith((ref) => initialSelectedId),
      ],
      child: MaterialApp(
        home: MapPage(
          playbackTestController: controller,
          playbackScheduler: scheduler,
          includeOnlineTileLayer: false,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  expect(controller.isAttached, isTrue);
  expect(controller.mapReady, isTrue);
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MapPage)),
  );
  return _ProductionMapPage(
    controller: controller,
    scheduler: scheduler,
    container: container,
  );
}

Future<void> _presentProductionPage(WidgetTester tester) async {
  await tester.pump(
    FootprintMapNavigationController.cameraCoalescingDuration +
        const Duration(milliseconds: 1),
  );
  await tester.pump();
  await tester.pump(
    FootprintMapNavigationController.cameraAnimationDuration +
        const Duration(milliseconds: 50),
  );
  await tester.pump();
}

Future<_PlaybackHarnessState> _pumpHarness(
  WidgetTester tester, {
  bool showMap = true,
  FootprintMapMode mapMode = FootprintMapMode.online,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final key = GlobalKey<_PlaybackHarnessState>();
  await tester.pumpWidget(
    _PlaybackHarness(
      key: key,
      showMap: showMap,
      mapMode: mapMode,
    ),
  );
  await tester.pump();
  expect(key.currentState, isNotNull);
  return key.currentState!;
}

void _expectPlayingCurrent(
  _PlaybackHarnessState state,
  String id,
  int index,
) {
  expect(state.playback.state.status, TravelPlaybackStatus.playing);
  expect(state.playback.state.resumeIndex, index);
  expect(state.scheduler.activeCount, 1);
  _expectCurrentFacts(state, id);
}

void _expectCurrentFacts(_PlaybackHarnessState state, String id) {
  expect(state.navigation.currentFootprintId, id);
  expect(state.selectedFact, id);
  expect(state.currentCardId, id);
  expect(
    state.playback.state.resolveCurrentPlaybackIndex(id),
    !state.playback.state.playableFootprintIds.contains(id)
        ? isNull
        : state.playback.state.playableFootprintIds.indexOf(id),
  );
}

class _PlaybackHarness extends StatefulWidget {
  const _PlaybackHarness({
    super.key,
    required this.showMap,
    required this.mapMode,
  });

  final bool showMap;
  final FootprintMapMode mapMode;

  @override
  State<_PlaybackHarness> createState() => _PlaybackHarnessState();
}

class _PlaybackHarnessState extends State<_PlaybackHarness> {
  final mapKey = GlobalKey<FootprintOnlineMapState>();
  final scheduler = _FakeScheduler();
  final events = <TravelPlaybackUiEvent>[];
  final effects = <TravelPlaybackEffect>[];
  final startedTargets = <FootprintMapCameraTarget>[];
  final stableFacts = <FootprintMapCameraStableFact>[];
  late final FootprintMapNavigationController navigation;
  late final TravelPlaybackController playback;
  late final MapPlaybackCoordinator coordinator;
  late List<Footprint> footprints;
  late List<Trip> trips;
  late bool showMap;
  String? selectedFact = 'a';
  FootprintMapMode mapMode = FootprintMapMode.online;
  bool disposing = false;

  FootprintOnlineMapState get mapState => mapKey.currentState!;
  String? get currentCardId => navigation.currentFootprintId;
  Iterable<TravelPlaybackRequestSelectionEffect> get selectionEffects =>
      effects.whereType<TravelPlaybackRequestSelectionEffect>();

  @override
  void initState() {
    super.initState();
    footprints = _footprints();
    trips = _trips();
    showMap = widget.showMap;
    mapMode = widget.mapMode;
    navigation = FootprintMapNavigationController(
      footprints: footprints,
      trips: trips,
      selectedFootprintId: 'a',
      explicitTripId: 'trip',
      mapMode: mapMode,
      onStateChanged: () {
        if (mounted) setState(() {});
      },
      onCurrentFootprintChanged: (id) {
        selectedFact = id;
        coordinator.handleNavigationCurrentChanged(id);
      },
    );
    playback = TravelPlaybackController(
      readNavigationCurrentId: () => navigation.currentFootprintId,
      scheduler: scheduler,
      onStateChanged: (_) {
        if (mounted && !disposing) setState(() {});
      },
      onEffect: (effect) {
        effects.add(effect);
        coordinator.handlePlaybackEffect(effect);
      },
      onUiEvent: (event) {
        events.add(event);
        coordinator.handlePlaybackUiEvent(event);
      },
    );
    coordinator = MapPlaybackCoordinator(
      navigationController: navigation,
      playbackController: playback,
      footprints: footprints,
      trips: trips,
      isMapReady: () => mapKey.currentState?.debugMapReady == true,
      isMounted: () => mounted,
    );
    coordinator.handleMapModeChanged(mapMode);
  }

  @override
  void dispose() {
    disposing = true;
    coordinator.dispose();
    playback.dispose();
    navigation.dispose();
    super.dispose();
  }

  void start({List<String> ids = const ['a', 'b', 'c']}) {
    expect(
      playback.start(
        TravelPlaybackSnapshot(
          tripId: 'trip',
          orderedPlayableIds: ids,
        ),
      ),
      TravelPlaybackStartResult.started,
    );
  }

  Future<void> startAndPresent(WidgetTester tester) async {
    start();
    await present(tester);
  }

  Future<void> present(WidgetTester tester) async {
    await tester.pump(
      FootprintMapNavigationController.cameraCoalescingDuration +
          const Duration(milliseconds: 1),
    );
    await tester.pump();
    await tester.pump(
      FootprintMapNavigationController.cameraAnimationDuration +
          const Duration(milliseconds: 50),
    );
    await tester.pump();
  }

  void setShowMap(bool value) {
    setState(() => showMap = value);
  }

  void setMode(FootprintMapMode value) {
    coordinator.handleMapModeChanged(value);
    setState(() => mapMode = value);
  }

  void refreshCoordinate(String id, double lat, double lng) {
    footprints = [
      for (final footprint in footprints)
        footprint.id == id ? footprint.copyWith(lat: lat, lng: lng) : footprint,
    ];
    coordinator.updateData(footprints: footprints, trips: trips);
    if (mounted) setState(() {});
  }

  void refreshMetadata(String id, String name) {
    footprints = [
      for (final footprint in footprints)
        footprint.id == id ? footprint.copyWith(name: name) : footprint,
    ];
    coordinator.updateData(footprints: footprints, trips: trips);
    if (mounted) setState(() {});
  }

  void removeFootprint(String id) {
    footprints = [
      for (final footprint in footprints)
        if (footprint.id != id) footprint,
    ];
    trips = [
      for (final trip in trips)
        trip.copyWith(
          footprintIds: [
            for (final footprintId in trip.footprintIds)
              if (footprintId != id) footprintId,
          ],
        ),
    ];
    coordinator.updateData(footprints: footprints, trips: trips);
    if (mounted) setState(() {});
  }

  void deletePlaybackTrip({required bool removeCurrent}) {
    trips = [
      for (final trip in trips)
        if (trip.id != 'trip') trip,
    ];
    if (removeCurrent) {
      footprints = [
        for (final footprint in footprints)
          if (footprint.id != navigation.currentFootprintId) footprint,
      ];
    }
    coordinator.updateData(footprints: footprints, trips: trips);
    if (mounted) setState(() {});
  }

  Footprint? _currentFootprint() {
    for (final footprint in footprints) {
      if (footprint.id == navigation.currentFootprintId) return footprint;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentFootprint();
    final map = mapMode == FootprintMapMode.preview
        ? FootprintPreviewMap(
            footprints: footprints,
            trips: trips,
            navigationResult: navigation.state.navigationResult,
            reduceMotion: navigation.state.reduceMotion,
            onSelectMarker: coordinator.handleMarkerSelectionRequested,
            onClearSelection: coordinator.handleCardCloseRequested,
            notice: 'Playback preview test',
          )
        : showMap
            ? FootprintOnlineMap(
                key: mapKey,
                footprints: footprints,
                trips: trips,
                navigationState: navigation.state,
                onSelectMarker: coordinator.handleMarkerSelectionRequested,
                onClearSelection: coordinator.handleCardCloseRequested,
                onUserGesture: coordinator.handleUserMapInteraction,
                onSafeViewportChanged: navigation.setCurrentOutsideSafeViewport,
                onCameraExecutionStarted: (target) {
                  final accepted = navigation.beginCameraExecution(target);
                  if (accepted) startedTargets.add(target);
                  return accepted;
                },
                onCameraExecutionFailed: ({
                  required generation,
                  required footprintId,
                  required reason,
                }) {
                  final fact = navigation.failCameraExecutionWithFact(
                    generation: generation,
                    footprintId: footprintId,
                    reason: reason,
                  );
                  coordinator.handleCameraFailure(fact);
                  return fact;
                },
                onCameraComplete: ({
                  required generation,
                  required footprintId,
                  required kind,
                }) {
                  final fact = navigation.completeCameraWithFact(
                    generation: generation,
                    footprintId: footprintId,
                    kind: kind,
                  );
                  if (fact != null) stableFacts.add(fact);
                  coordinator.handleCameraStable(fact);
                  return fact;
                },
                safePadding: EdgeInsets.fromLTRB(
                  84,
                  84,
                  90,
                  current == null ? 40 : 202,
                ),
                notice: 'Playback integration test',
                includeTileLayer: false,
                onMapReadyObserved: coordinator.handleMapReady,
              )
            : const ColoredBox(color: Colors.white);

    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(child: map),
            if (current != null)
              Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  height: 190,
                  child: FootprintInfoCard(
                    footprint: current,
                    navigationResult: navigation.state.navigationResult,
                    linkedPhotos: const [],
                    previousTitle:
                        navigation.state.navigationResult.previousFootprintId,
                    nextTitle:
                        navigation.state.navigationResult.nextFootprintId,
                    onPrevious: () => coordinator.handleManualStep(
                      TravelPlaybackStepDirection.previous,
                    ),
                    onNext: () => coordinator.handleManualStep(
                      TravelPlaybackStepDirection.next,
                    ),
                    onClose: coordinator.handleCardCloseRequested,
                    onRetry: () => coordinator.updateData(
                      footprints: footprints,
                      trips: trips,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FakeScheduler implements TravelPlaybackScheduler {
  final List<_FakeTask> tasks = [];

  int get activeCount => tasks.where((task) => task.isActive).length;
  _FakeTask get latest => tasks.last;

  @override
  TravelPlaybackScheduledTask schedule(
    Duration duration,
    void Function() callback,
  ) {
    final task = _FakeTask(duration, callback);
    tasks.add(task);
    return task;
  }
}

class _FakeTask implements TravelPlaybackScheduledTask {
  _FakeTask(this.duration, this._callback);

  final Duration duration;
  final void Function() _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  void cancel() => _active = false;

  void fire({bool evenIfCancelled = false}) {
    if (!_active && !evenIfCancelled) return;
    _active = false;
    _callback();
  }
}

List<Footprint> _footprints() => [
      _footprint('a', 1, 31.2304, 121.4737),
      _footprint('b', 2, 31.2304, 121.5237),
      _footprint('c', 3, 31.2304, 121.4237),
      _footprint('far', 4, 31.2304, 100),
      Footprint(
        id: 'x',
        name: 'Excluded X',
        lat: 31.2,
        lng: 121.5,
        tripId: 'trip',
      ).withVisitTime(FlexibleTime.year(2025)),
      Footprint(
        id: 'z',
        name: 'Outside Z',
        lat: 30,
        lng: 120,
        tripId: 'other',
      ).withVisitTime(FlexibleTime.date(2025, 2, 1)),
    ];

Footprint _footprint(String id, int day, double lat, double lng) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: lat,
    lng: lng,
    tripId: 'trip',
  ).withVisitTime(FlexibleTime.date(2025, 1, day));
}

List<Trip> _trips() => [
      Trip(
        id: 'trip',
        title: 'Playback Trip',
        startDate: DateTime(2025),
        endDate: DateTime(2025, 1, 31),
        footprintIds: const ['a', 'b', 'c', 'far', 'x'],
      ),
      Trip(
        id: 'other',
        title: 'Other Trip',
        startDate: DateTime(2025, 2),
        endDate: DateTime(2025, 2, 2),
        footprintIds: const ['z'],
      ),
    ];

class _SyntheticFootprintRepository extends FootprintRepository {
  _SyntheticFootprintRepository(this.values) : super(DatabaseService.instance);

  final List<Footprint> values;

  @override
  List<Footprint> getAll() => List<Footprint>.of(values);
}

class _SyntheticTripRepository extends TripRepository {
  _SyntheticTripRepository(this.values) : super(DatabaseService.instance);

  final List<Trip> values;

  @override
  List<Trip> getAll() => List<Trip>.of(values);
}

class _SyntheticPhotoRepository extends PhotoRepository {
  _SyntheticPhotoRepository(this.values) : super(DatabaseService.instance);

  final List<Photo> values;

  @override
  List<Photo> getAll() => List<Photo>.of(values);
}

class _SyntheticAdminSettingsRepository extends AdminSettingsRepository {
  _SyntheticAdminSettingsRepository(this.value)
      : super(DatabaseService.instance);

  final AdminSettings value;

  @override
  AdminSettings get() => value;
}

List<Footprint> _productionFootprints() => [
      _productionFootprint('a1', 'trip-a', 1, 31.2304, 121.4737),
      _productionFootprint('a2', 'trip-a', 2, 31.2304, 121.5237),
      Footprint(
        id: 'a-partial',
        name: 'A Partial',
        lat: 31.24,
        lng: 121.49,
        tripId: 'trip-a',
      ).withVisitTime(FlexibleTime.year(2025)),
      _productionFootprint('b1', 'trip-b', 3, 30.2741, 120.1551),
      _productionFootprint('b2', 'trip-b', 4, 30.2941, 120.1751),
    ];

Footprint _productionFootprint(
  String id,
  String tripId,
  int day,
  double lat,
  double lng,
) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: lat,
    lng: lng,
    tripId: tripId,
  ).withVisitTime(FlexibleTime.date(2025, 3, day));
}

List<Trip> _productionTrips() => [
      Trip(
        id: 'trip-a',
        title: 'Trip A',
        startDate: DateTime(2025, 3),
        endDate: DateTime(2025, 3, 10),
        footprintIds: const ['a1', 'a2', 'a-partial'],
      ),
      Trip(
        id: 'trip-b',
        title: 'Trip B',
        startDate: DateTime(2025, 3),
        endDate: DateTime(2025, 3, 10),
        footprintIds: const ['b1', 'b2'],
      ),
    ];
