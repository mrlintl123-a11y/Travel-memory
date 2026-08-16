import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/core/services/travel_playback_service.dart';
import 'package:travel_mate/features/map/presentation/controllers/travel_playback_controller.dart';

void main() {
  group('basic playback flow', () {
    test('initial state is idle with normal speed and no timer', () {
      final harness = _Harness();
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
      expect(harness.controller.state.speed, TravelPlaybackSpeed.normal);
      expect(harness.controller.state.playableFootprintIds, isEmpty);
      expect(harness.controller.activeDwellTimerCount, 0);
    });

    test('valid start prepares current first item and waits for Ack', () {
      final harness = _Harness();
      expect(
        harness.controller.start(_snapshot(['a', 'b'])),
        TravelPlaybackStartResult.started,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.controller.state.pendingNextIndex, 0);
      expect(harness.latestIntent.footprintId, 'a');
      expect(harness.latestIntent.cause, TravelPlaybackSelectionCause.start);
      expect(harness.scheduler.activeCount, 0);
      expect(harness.controller.state.resolveCurrentPlaybackIndex('a'), 0);
      expect(
        () => harness.controller.state.playableFootprintIds.add('x'),
        throwsUnsupportedError,
      );
    });

    test('Ack alone does not play or create a timer', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.acceptLatest();
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);
    });

    test('matching stable starts one full dwell', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.presentLatest();
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.controller.state.pendingNextIndex, isNull);
      expect(harness.scheduler.activeCount, 1);
      expect(harness.scheduler.latest.duration, const Duration(seconds: 4));
    });

    test('start uses current middle item', () {
      final harness = _Harness(currentId: 'b');
      harness.start(['a', 'b', 'c']);
      expect(harness.latestIntent.footprintId, 'b');
      expect(harness.controller.state.pendingNextIndex, 1);
    });

    test('start uses current last item then completes after full dwell', () {
      final harness = _Harness(currentId: 'c');
      harness.start(['a', 'b', 'c']);
      harness.presentLatest();
      expect(harness.scheduler.activeCount, 1);
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
      expect(harness.controller.state.resumeIndex, 2);
      expect(harness.scheduler.activeCount, 0);
      expect(harness.selectionEffects.length, 1);
    });

    test('null or out-of-snapshot current starts at first item', () {
      final nullCurrent = _Harness()..start(['a', 'b']);
      final outside = _Harness(currentId: 'outside')..start(['a', 'b']);
      expect(nullCurrent.latestIntent.footprintId, 'a');
      expect(outside.latestIntent.footprintId, 'a');
    });

    test('pause cancels dwell, invalidates pipeline and is idempotent', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final generation = harness.controller.state.generation;
      harness.controller.pause(TravelPlaybackPauseReason.user);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.user,
      );
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.scheduler.activeCount, 0);
      final effects = harness.effects.length;
      harness.controller.pause(TravelPlaybackPauseReason.user);
      expect(harness.effects.length, effects);
      expect(harness.controller.state.generation, generation + 1);
    });

    test('resume uses current or resumeIndex and waits for presentation', () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      harness.controller.pause(TravelPlaybackPauseReason.user);
      harness.currentId = null;
      expect(harness.controller.resume(), isTrue);
      expect(harness.latestIntent.footprintId, 'a');
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);
      harness.presentLatest();
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.activeCount, 1);
    });

    test('stop clears session but preserves page-session speed', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.setSpeed(TravelPlaybackSpeed.half);
      harness.controller.stop();
      final state = harness.controller.state;
      expect(state.status, TravelPlaybackStatus.idle);
      expect(state.playbackTripId, isNull);
      expect(state.playableFootprintIds, isEmpty);
      expect(state.resumeIndex, isNull);
      expect(state.pendingNextIndex, isNull);
      expect(state.pauseReason, isNull);
      expect(state.speed, TravelPlaybackSpeed.half);
      expect(harness.scheduler.activeCount, 0);
    });

    test('final dwell completes and replay restarts from zero', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.latestIntent.footprintId, 'b');
      harness.presentLatest();
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
      expect(harness.controller.replay(), isTrue);
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.latestIntent.footprintId, 'a');
      expect(harness.latestIntent.cause, TravelPlaybackSelectionCause.replay);
      expect(harness.scheduler.activeCount, 0);
    });

    test('single-item degraded snapshot can resume then complete', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.pause(TravelPlaybackPauseReason.user);
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      expect(harness.controller.state.playableCount, 1);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      harness.controller.resume();
      harness.presentLatest();
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
    });
  });

  group('typed duplicate start rejection', () {
    test('preparing rejects start without changing pending pipeline', () {
      final harness = _Harness()..start(['a', 'b']);
      final generation = harness.controller.state.generation;
      final pendingIntent = harness.latestIntent;
      final effectCount = harness.effects.length;

      final result = harness.controller.start(
        _snapshot(['x', 'y'], tripId: 'other-trip'),
      );

      expect(result, TravelPlaybackStartResult.alreadyActive);
      expect(harness.controller.state.generation, generation);
      expect(harness.controller.state.playbackTripId, 'trip');
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
      expect(harness.latestIntent, same(pendingIntent));
      expect(harness.effects.length, effectCount);
      expect(harness.scheduler.activeCount, 0);
    });

    test('playing rejects start and preserves the only dwell Timer', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final generation = harness.controller.state.generation;
      final timer = harness.scheduler.latest;
      final effectCount = harness.effects.length;

      final result = harness.controller.start(
        _snapshot(['x', 'y'], tripId: 'other-trip'),
      );

      expect(result, TravelPlaybackStartResult.alreadyActive);
      expect(harness.controller.state.generation, generation);
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
      expect(harness.scheduler.latest, same(timer));
      expect(harness.scheduler.activeCount, 1);
      expect(harness.effects.length, effectCount);
    });

    test('paused rejects start and preserves pause reason', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.pause(TravelPlaybackPauseReason.user);
      final generation = harness.controller.state.generation;
      final effectCount = harness.effects.length;

      final result = harness.controller.start(
        _snapshot(['x', 'y'], tripId: 'other-trip'),
      );

      expect(result, TravelPlaybackStartResult.alreadyActive);
      expect(harness.controller.state.generation, generation);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.user,
      );
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
      expect(harness.effects.length, effectCount);
    });

    test('completed rejects start while replay remains the only restart', () {
      final harness = _Harness(currentId: 'b')..startAndPresent(['a', 'b']);
      harness.scheduler.latest.fire();
      final generation = harness.controller.state.generation;
      final resumeIndex = harness.controller.state.resumeIndex;
      final effectCount = harness.effects.length;

      final result = harness.controller.start(
        _snapshot(['x', 'y'], tripId: 'other-trip'),
      );

      expect(result, TravelPlaybackStartResult.alreadyActive);
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
      expect(harness.controller.state.generation, generation);
      expect(harness.controller.state.resumeIndex, resumeIndex);
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
      expect(harness.effects.length, effectCount);
      expect(harness.controller.replay(), isTrue);
      expect(harness.latestIntent.cause, TravelPlaybackSelectionCause.replay);
    });

    test('disposed returns disposed without any side effect', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.controller.dispose();
      final generation = harness.controller.state.generation;
      final effectCount = harness.effects.length;
      final eventCount = harness.events.length;

      final result = harness.controller.start(
        _snapshot(['x', 'y'], tripId: 'other-trip'),
      );

      expect(result, TravelPlaybackStartResult.disposed);
      expect(harness.controller.state.status, TravelPlaybackStatus.disposed);
      expect(harness.controller.state.generation, generation);
      expect(harness.effects.length, effectCount);
      expect(harness.events.length, eventCount);
    });
  });

  group('timer invariants and long snapshots', () {
    test('only playing owns a timer across every terminal state', () {
      final harness = _Harness()..start(['a', 'b']);
      expect(harness.controller.activeDwellTimerCount, 0);
      harness.acceptLatest();
      expect(harness.controller.activeDwellTimerCount, 0);
      harness.stabilizeLatest();
      expect(harness.controller.activeDwellTimerCount, 1);
      harness.controller.pause(TravelPlaybackPauseReason.user);
      expect(harness.controller.activeDwellTimerCount, 0);
      harness.controller.resume();
      harness.presentLatest();
      harness.scheduler.latest.fire();
      harness.presentLatest();
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
      expect(harness.controller.activeDwellTimerCount, 0);
      harness.controller.stop();
      expect(harness.controller.activeDwellTimerCount, 0);
      harness.controller.dispose();
      expect(harness.controller.state.status, TravelPlaybackStatus.disposed);
      expect(harness.controller.activeDwellTimerCount, 0);
    });

    test('stale timer generation is silently rejected', () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      final oldTimer = harness.scheduler.latest;
      harness.controller.setSpeed(TravelPlaybackSpeed.double);
      expect(harness.scheduler.activeCount, 1);
      oldTimer.fire(evenIfCancelled: true);
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.latestIntent.footprintId, 'a');
      expect(harness.selectionEffects.length, 1);
      expect(harness.scheduler.activeCount, 1);
    });

    test('changed current makes elapsed ticket a silent no-op', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.currentId = 'b';
      harness.scheduler.latest.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.selectionEffects.length, 1);
      expect(harness.scheduler.activeCount, 0);
    });

    test('reconcile updates expected index by current ID without new timer',
        () {
      const service = TravelPlaybackService();
      final harness = _Harness(currentId: 'b')
        ..startAndPresent(['a', 'b', 'c']);
      final timer = harness.scheduler.latest;
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['b', 'c']),
        navigationCurrentId: 'b',
        pendingNextIndex: null,
        resumeIndex: 1,
      );
      harness.controller.reconcile(result);
      expect(harness.scheduler.latest, same(timer));
      expect(harness.scheduler.activeCount, 1);
      timer.fire();
      expect(harness.latestIntent.footprintId, 'c');
      expect(harness.latestIntent.expectedSnapshotIndex, 1);
      expect(harness.scheduler.activeCount, 0);
    });

    test('one elapsed dwell creates only one intent and no future timer', () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      final timer = harness.scheduler.latest;
      timer.fire();
      timer.fire(evenIfCancelled: true);
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.selectionEffects.length, 2);
      expect(harness.latestIntent.footprintId, 'b');
      expect(harness.scheduler.activeCount, 0);
    });

    test('late callbacks never catch up or skip items', () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c', 'd']);
      final timerA = harness.scheduler.latest;
      timerA.fire();
      harness.presentLatest();
      final timerB = harness.scheduler.latest;
      timerA.fire(evenIfCancelled: true);
      expect(harness.currentId, 'b');
      expect(harness.selectionEffects.length, 2);
      timerB.fire();
      expect(harness.latestIntent.footprintId, 'c');
      expect(harness.selectionEffects.length, 3);
    });

    for (final size in [100, 500, 1000]) {
      test('$size-item snapshot still owns exactly one timer', () {
        final harness = _Harness()
          ..startAndPresent(
            List.generate(size, (index) => 'id-$index'),
          );
        expect(harness.controller.state.playableCount, size);
        expect(harness.scheduler.activeCount, 1);
        expect(harness.controller.activeDwellTimerCount, 1);
      });
    }
  });

  group('speed and reduce motion', () {
    for (final entry in const {
      TravelPlaybackSpeed.half: Duration(seconds: 8),
      TravelPlaybackSpeed.normal: Duration(seconds: 4),
      TravelPlaybackSpeed.oneAndHalf: Duration(milliseconds: 2700),
      TravelPlaybackSpeed.double: Duration(seconds: 2),
    }.entries) {
      test('${entry.key.name} uses ${entry.value.inMilliseconds}ms', () {
        final harness = _Harness();
        harness.controller.setSpeed(entry.key);
        harness.startAndPresent(['a', 'b']);
        expect(harness.scheduler.latest.duration, entry.value);
        expect(harness.controller.state.speed.multiplier, entry.key.multiplier);
      });
    }

    test('reduce motion clamps only 2x to 2.5s', () {
      expect(
        TravelPlaybackSpeed.double.effectiveDwellDuration(reduceMotion: true),
        const Duration(milliseconds: 2500),
      );
      expect(
        TravelPlaybackSpeed.oneAndHalf
            .effectiveDwellDuration(reduceMotion: true),
        const Duration(milliseconds: 2700),
      );
      expect(
        TravelPlaybackSpeed.normal.effectiveDwellDuration(reduceMotion: true),
        const Duration(seconds: 4),
      );
      expect(
        TravelPlaybackSpeed.half.effectiveDwellDuration(reduceMotion: true),
        const Duration(seconds: 8),
      );
    });

    test('playing speed change restarts one full dwell without selection', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = harness.scheduler.latest;
      final effectsBefore = harness.selectionEffects.length;
      final generation = harness.controller.state.generation;
      harness.controller.setSpeed(TravelPlaybackSpeed.double);
      expect(oldTimer.isActive, isFalse);
      expect(harness.scheduler.activeCount, 1);
      expect(harness.scheduler.latest.duration, const Duration(seconds: 2));
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.currentId, 'a');
      expect(harness.selectionEffects.length, effectsBefore);
      expect(
        harness.effects.whereType<TravelPlaybackCancelCameraEffect>(),
        isEmpty,
      );
    });

    test('preparing speed change preserves Ack/stable pipeline', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      final generation = harness.controller.state.generation;
      harness.controller.setSpeed(TravelPlaybackSpeed.half);
      expect(harness.controller.state.generation, generation);
      expect(harness.latestIntent, same(intent));
      harness.presentLatest();
      expect(harness.scheduler.latest.duration, const Duration(seconds: 8));
    });

    test('paused completed and idle speed changes never auto-play', () {
      final idle = _Harness();
      idle.controller.setSpeed(TravelPlaybackSpeed.double);
      expect(idle.controller.state.status, TravelPlaybackStatus.idle);
      final paused = _Harness()..startAndPresent(['a', 'b']);
      paused.controller.pause(TravelPlaybackPauseReason.user);
      paused.controller.setSpeed(TravelPlaybackSpeed.half);
      expect(paused.controller.state.status, TravelPlaybackStatus.paused);
      expect(paused.scheduler.activeCount, 0);
      final completed = _Harness(currentId: 'b')..startAndPresent(['a', 'b']);
      completed.scheduler.latest.fire();
      completed.controller.setSpeed(TravelPlaybackSpeed.double);
      expect(completed.controller.state.status, TravelPlaybackStatus.completed);
      expect(completed.scheduler.activeCount, 0);
    });
  });

  group('manual, marker and card interactions', () {
    test('manual next pauses, selects adjacent snapshot ID and stays paused',
        () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      harness.controller.manualStep(TravelPlaybackStepDirection.next);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.manualNavigation,
      );
      expect(harness.latestIntent.footprintId, 'b');
      expect(
        harness.latestIntent.cause,
        TravelPlaybackSelectionCause.manualNext,
      );
      harness.acceptLatest();
      expect(harness.controller.state.resumeIndex, 1);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('manual previous uses resume anchor and boundaries emit nothing', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final count = harness.selectionEffects.length;
      harness.controller.manualStep(TravelPlaybackStepDirection.previous);
      expect(harness.selectionEffects.length, count);
      harness.currentId = 'b';
      harness.controller.handleNavigationCurrentChanged('b');
      harness.controller.manualStep(TravelPlaybackStepDirection.previous);
      expect(harness.latestIntent.footprintId, 'a');
      expect(
        harness.latestIntent.cause,
        TravelPlaybackSelectionCause.manualPrevious,
      );
    });

    test('boundary step supersedes an earlier unacknowledged manual intent',
        () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.manualStep(TravelPlaybackStepDirection.next);
      final staleIntent = harness.latestIntent;
      harness.controller.manualStep(TravelPlaybackStepDirection.previous);
      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionAccepted(
          requestToken: staleIntent.requestToken,
          playbackGeneration: staleIntent.playbackGeneration,
          currentFootprintId: staleIntent.footprintId,
          navigationScopeTripId: staleIntent.expectedTripId,
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.controller.state.resumeIndex, 0);
      expect(harness.currentId, 'a');
      expect(harness.scheduler.activeCount, 0);
    });

    test('in-snapshot marker syncs resume; excluded marker preserves it', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.handleMarkerSelectionRequested(
        footprintId: 'b',
        classification: TravelPlaybackMarkerClassification.inSnapshot,
      );
      harness.acceptLatest();
      expect(harness.controller.state.resumeIndex, 1);
      harness.controller.handleMarkerSelectionRequested(
        footprintId: 'excluded',
        classification: TravelPlaybackMarkerClassification.sameTripExcluded,
      );
      expect(harness.latestIntent.expectedSnapshotIndex, isNull);
      harness.acceptLatest();
      expect(harness.controller.state.resumeIndex, 1);
    });

    test('outside marker produces typed rejection without selection loop', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final effects = harness.selectionEffects.length;
      harness.controller.handleMarkerSelectionRequested(
        footprintId: 'outside',
        classification: TravelPlaybackMarkerClassification.outsidePlaybackTrip,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.selectionEffects.length, effects);
      expect(
        harness.events.last.type,
        TravelPlaybackUiEventType.selectionRejected,
      );
      expect(
        harness.events.last.selectionRejectionReason,
        TravelPlaybackSelectionRejectionReason.outsideScope,
      );
    });

    test('invalid marker is a no-op', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final generation = harness.controller.state.generation;
      harness.controller.handleMarkerSelectionRequested(
        footprintId: 'invalid',
        classification: TravelPlaybackMarkerClassification.invalid,
      );
      expect(harness.controller.state.generation, generation);
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
    });

    test('card close pauses, clears Navigation and keeps resume anchor', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.handleCardCloseRequested();
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.cardClosed,
      );
      expect(harness.controller.state.resumeIndex, 0);
      expect(
        harness.effects
            .whereType<TravelPlaybackClearNavigationSelectionEffect>(),
        hasLength(1),
      );
      harness.currentId = null;
      harness.controller.handleNavigationCurrentChanged(null);
      expect(harness.controller.state.playbackTripId, 'trip');
      expect(harness.controller.resume(), isTrue);
      expect(harness.latestIntent.footprintId, 'a');
    });
  });

  group('data, mode and lifecycle', () {
    test('removed preparing current uses its old position, not old resume', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..start(['a', 'b', 'c']);
      final oldIntent = harness.latestIntent;
      harness.currentId = 'b';
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a', 'c']),
        navigationCurrentId: 'b',
        pendingNextIndex: 0,
        resumeIndex: 0,
      );

      harness.controller.reconcile(result);

      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.currentUnavailable,
      );
      expect(harness.controller.state.playableFootprintIds, ['a', 'c']);
      expect(harness.controller.state.resumeIndex, 1);
      expect(harness.controller.state.playableFootprintIds[1], 'c');
      harness.stabilize(oldIntent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('current removal pauses resumably and keeps retained snapshot', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['b', 'c']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.currentUnavailable,
      );
      expect(harness.controller.state.playableFootprintIds, ['b', 'c']);
      expect(harness.controller.state.resumeIndex, 0);
      expect(harness.scheduler.activeCount, 0);
    });

    test('non-current next removal keeps dwell and advances from latest IDs',
        () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      final timer = harness.scheduler.latest;
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a', 'c']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.latest, same(timer));
      timer.fire();
      expect(harness.latestIntent.footprintId, 'c');
      expect(harness.latestIntent.expectedSnapshotIndex, 1);
    });

    test('pending target removal retargets successor with new guards', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      harness.scheduler.latest.fire();
      final removedIntent = harness.latestIntent;
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b', 'c']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['a', 'c']),
        navigationCurrentId: 'a',
        pendingNextIndex: 1,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      final retargetedIntent = harness.latestIntent;
      expect(retargetedIntent.footprintId, 'c');
      expect(
        retargetedIntent.requestToken,
        isNot(removedIntent.requestToken),
      );
      expect(
        retargetedIntent.playbackGeneration,
        greaterThan(removedIntent.playbackGeneration),
      );

      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionAccepted(
          requestToken: removedIntent.requestToken,
          playbackGeneration: removedIntent.playbackGeneration,
          currentFootprintId: removedIntent.footprintId,
          navigationScopeTripId: removedIntent.expectedTripId,
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      );
      harness.stabilize(removedIntent);
      expect(harness.latestIntent, same(retargetedIntent));
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);

      harness.presentLatest();
      expect(harness.currentId, 'c');
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.activeCount, 1);
    });

    test('empty reconcile clears session to idle', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: const []),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
      expect(harness.controller.state.playableFootprintIds, isEmpty);
      expect(harness.scheduler.activeCount, 0);
    });

    test('coordinate change pauses dataChanged without dropping current', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.handleCurrentCoordinatesChanged();
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.dataChanged,
      );
      expect(harness.currentId, 'a');
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
    });

    test('current coordinate reconcile fact also pauses dataChanged', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b']);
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
      harness.controller.reconcile(result);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.dataChanged,
      );
    });

    test('matching Trip deletion clears and requests global exit', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      harness.controller.handleTripDeleted('other');
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      final oldTimer = harness.scheduler.latest;
      harness.controller.handleTripDeleted('trip');
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
      expect(harness.scheduler.activeCount, 0);
      expect(
        harness.effects.whereType<TravelPlaybackExitTripToGlobalEffect>(),
        hasLength(1),
      );
      oldTimer.fire(evenIfCancelled: true);
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
    });

    test('mode change pauses and old stable cannot restart playback', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.acceptLatest();
      final oldIntent = harness.latestIntent;
      harness.controller.handleMapModeChanged(TravelPlaybackMapMode.preview);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.modeChanged,
      );
      harness.stabilize(oldIntent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('reduce motion rebuilds active pipeline with exactly one timer', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = harness.scheduler.latest;
      harness.controller.setSpeed(TravelPlaybackSpeed.double);
      final speedTimer = harness.scheduler.latest;
      harness.controller.handleReduceMotionChanged(true);
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);
      expect(
        harness.latestIntent.cause,
        TravelPlaybackSelectionCause.reduceMotionRefresh,
      );
      oldTimer.fire(evenIfCancelled: true);
      speedTimer.fire(evenIfCancelled: true);
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      harness.presentLatest(
        kind: TravelPlaybackPresentationStableKind.cameraAnimated,
      );
      expect(harness.scheduler.activeCount, 1);
      expect(
        harness.scheduler.latest.duration,
        const Duration(milliseconds: 2500),
      );
    });

    test('inactive pauses; active does not auto-resume; disposed cancels', () {
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = harness.scheduler.latest;
      harness.controller
          .handleLifecycleChanged(TravelPlaybackLifecycle.inactive);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.lifecycle,
      );
      expect(harness.scheduler.activeCount, 0);
      oldTimer.fire(evenIfCancelled: true);
      harness.controller.handleLifecycleChanged(TravelPlaybackLifecycle.active);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      harness.controller
          .handleLifecycleChanged(TravelPlaybackLifecycle.disposed);
      expect(harness.controller.state.status, TravelPlaybackStatus.disposed);
      expect(
        harness.controller.state.lifecycle,
        TravelPlaybackLifecycle.disposed,
      );
      expect(harness.scheduler.activeCount, 0);
    });

    test('resume and replay cannot activate playback while inactive', () {
      final paused = _Harness()..startAndPresent(['a', 'b']);
      paused.controller
          .handleLifecycleChanged(TravelPlaybackLifecycle.inactive);
      expect(paused.controller.resume(), isFalse);
      expect(paused.controller.state.status, TravelPlaybackStatus.paused);

      final completed = _Harness(currentId: 'b')..startAndPresent(['a', 'b']);
      completed.scheduler.latest.fire();
      completed.controller
          .handleLifecycleChanged(TravelPlaybackLifecycle.inactive);
      expect(completed.controller.replay(), isFalse);
      expect(
        completed.controller.state.status,
        TravelPlaybackStatus.completed,
      );
    });
  });

  group('preparing Navigation-current divergence', () {
    test('different Snapshot current pauses and invalidates old callbacks', () {
      final harness = _Harness()..start(['a', 'b', 'c']);
      final oldIntent = harness.latestIntent;
      final generation = harness.controller.state.generation;
      final selectionCount = harness.selectionEffects.length;

      harness.currentId = 'b';
      harness.controller.handleNavigationCurrentChanged('b');

      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.manualNavigation,
      );
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.controller.state.pendingNextIndex, isNull);
      expect(harness.controller.state.resumeIndex, 1);
      expect(harness.controller.state.playableFootprintIds, ['a', 'b', 'c']);
      expect(harness.controller.state.playbackTripId, 'trip');
      expect(harness.scheduler.activeCount, 0);
      expect(harness.selectionEffects.length, selectionCount);
      expect(
        harness.effects
            .whereType<TravelPlaybackCancelCameraEffect>()
            .single
            .cause,
        TravelPlaybackEffectCause.manualNavigation,
      );

      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionAccepted(
          requestToken: oldIntent.requestToken,
          playbackGeneration: oldIntent.playbackGeneration,
          currentFootprintId: oldIntent.footprintId,
          navigationScopeTripId: oldIntent.expectedTripId,
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      );
      harness.stabilize(oldIntent);
      harness.controller.handleCameraFailure(
        TravelPlaybackCameraFailure(
          requestToken: oldIntent.requestToken,
          playbackGeneration: oldIntent.playbackGeneration,
          footprintId: oldIntent.footprintId,
          snapshotIndex: oldIntent.expectedSnapshotIndex!,
          reason: TravelPlaybackCameraFailureReason.moveRejected,
        ),
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.controller.state.resumeIndex, 1);
      expect(harness.scheduler.activeCount, 0);
    });

    test('excluded current pauses but preserves the valid resume anchor', () {
      final harness = _Harness()..start(['a', 'b']);
      final generation = harness.controller.state.generation;
      final selectionCount = harness.selectionEffects.length;

      harness.currentId = 'excluded';
      harness.controller.handleNavigationCurrentChanged('excluded');

      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.controller.state.resumeIndex, 0);
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.controller.state.pendingNextIndex, isNull);
      expect(harness.selectionEffects.length, selectionCount);
      expect(harness.scheduler.activeCount, 0);
    });

    test('cleared current pauses and cannot revive the preparing pipeline', () {
      final harness = _Harness()..start(['a', 'b']);
      final oldIntent = harness.latestIntent;
      final generation = harness.controller.state.generation;

      harness.currentId = null;
      harness.controller.handleNavigationCurrentChanged(null);

      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.manualNavigation,
      );
      expect(harness.controller.state.resumeIndex, 0);
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.controller.state.pendingNextIndex, isNull);
      harness.stabilize(oldIntent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('Controller state and index ignore source-list mutation', () {
      final source = ['a', 'b'];
      final snapshot = TravelPlaybackSnapshot(
        tripId: 'trip',
        orderedPlayableIds: source,
      );
      final harness = _Harness();
      expect(
        harness.controller.start(snapshot),
        TravelPlaybackStartResult.started,
      );
      source
        ..clear()
        ..add('mutated');

      expect(snapshot.orderedPlayableIds, ['a', 'b']);
      expect(harness.controller.state.playableFootprintIds, ['a', 'b']);
      harness.currentId = 'b';
      harness.controller.handleNavigationCurrentChanged('b');
      expect(harness.controller.state.resumeIndex, 1);
    });
  });

  group('selection rejection and presentation guards', () {
    test('valid temporary rejection pauses and invalidates its pipeline', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      final generation = harness.controller.state.generation;

      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionRejected(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          reason: TravelPlaybackSelectionRejectionReason.invalidCoordinate,
        ),
      );

      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.currentUnavailable,
      );
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.controller.state.pendingNextIndex, isNull);
      expect(harness.scheduler.activeCount, 0);
      expect(
        harness.effects.whereType<TravelPlaybackCancelCameraEffect>(),
        hasLength(1),
      );
      expect(
        harness.events.last.type,
        TravelPlaybackUiEventType.selectionRejected,
      );
      expect(
        harness.events.last.selectionRejectionReason,
        TravelPlaybackSelectionRejectionReason.invalidCoordinate,
      );
      harness.stabilize(intent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('permanent scope rejection clears the invalid session to idle', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      final generation = harness.controller.state.generation;

      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionRejected(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          reason: TravelPlaybackSelectionRejectionReason.outsideScope,
        ),
      );

      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
      expect(harness.controller.state.generation, generation + 1);
      expect(harness.controller.state.playbackTripId, isNull);
      expect(harness.controller.state.playableFootprintIds, isEmpty);
      expect(harness.controller.state.pendingNextIndex, isNull);
      expect(harness.scheduler.activeCount, 0);
      harness.stabilize(intent);
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
    });

    test('preview pipeline accepts only matching previewFrame stable', () {
      final harness = _Harness();
      harness.controller.handleMapModeChanged(TravelPlaybackMapMode.preview);
      harness.start(['a', 'b']);
      harness.acceptLatest(
        disposition: TravelPlaybackPresentationDisposition.previewFrameRequired,
      );

      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.cameraAnimated,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);

      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.previewFrame,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.activeCount, 1);
    });

    test('online camera pipeline rejects previewFrame stable', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.acceptLatest(
        disposition: TravelPlaybackPresentationDisposition.cameraPending,
      );

      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.previewFrame,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);

      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.immediateMove,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.activeCount, 1);
    });

    test('waitingForMap cannot complete before a refined presentation Ack', () {
      final harness = _Harness()..start(['a', 'b']);
      harness.acceptLatest(
        disposition: TravelPlaybackPresentationDisposition.waitingForMap,
      );
      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.cameraAnimated,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);

      harness.acceptLatest(
        disposition: TravelPlaybackPresentationDisposition.cameraPending,
      );
      harness.stabilizeLatest(
        kind: TravelPlaybackPresentationStableKind.alreadyInsideSafeViewport,
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.playing);
      expect(harness.scheduler.activeCount, 1);
    });
  });

  group('disposed and inactive-state guards', () {
    test('dispose rejects every old callback and later typed fact', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.acceptLatest();
      harness.controller.dispose();
      final generation = harness.controller.state.generation;
      final effectCount = harness.effects.length;
      final eventCount = harness.events.length;

      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionAccepted(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          currentFootprintId: intent.footprintId,
          navigationScopeTripId: intent.expectedTripId,
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      );
      harness.controller.handleSelectionAck(
        TravelPlaybackSelectionRejected(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          reason: TravelPlaybackSelectionRejectionReason.notFound,
        ),
      );
      harness.stabilize(intent);
      harness.controller.handleCameraFailure(
        TravelPlaybackCameraFailure(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          footprintId: intent.footprintId,
          snapshotIndex: intent.expectedSnapshotIndex!,
          reason: TravelPlaybackCameraFailureReason.mapUnavailable,
        ),
      );
      harness.currentId = 'b';
      harness.controller.handleNavigationCurrentChanged('b');
      harness.controller.handleLifecycleChanged(TravelPlaybackLifecycle.active);
      harness.controller.handleReduceMotionChanged(true);
      harness.controller.handleMapModeChanged(TravelPlaybackMapMode.preview);
      harness.controller.reconcile(
        service.reconcileSnapshot(
          snapshot: _snapshot(['a', 'b']),
          validity: TravelPlaybackValidityFacts(
            stillPlayableIds: ['a', 'b'],
          ),
          navigationCurrentId: 'a',
          pendingNextIndex: null,
          resumeIndex: 0,
        ),
      );

      expect(harness.controller.state.status, TravelPlaybackStatus.disposed);
      expect(harness.controller.state.generation, generation);
      expect(harness.scheduler.activeCount, 0);
      expect(harness.effects.length, effectCount);
      expect(harness.events.length, eventCount);

      final timerHarness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = timerHarness.scheduler.latest;
      timerHarness.controller.dispose();
      final timerGeneration = timerHarness.controller.state.generation;
      final timerEffectCount = timerHarness.effects.length;
      final timerEventCount = timerHarness.events.length;
      oldTimer.fire(evenIfCancelled: true);
      expect(
        timerHarness.controller.state.status,
        TravelPlaybackStatus.disposed,
      );
      expect(timerHarness.controller.state.generation, timerGeneration);
      expect(timerHarness.scheduler.activeCount, 0);
      expect(timerHarness.effects.length, timerEffectCount);
      expect(timerHarness.events.length, timerEventCount);
    });

    test('Reduce Motion is passive while paused, completed, or idle', () {
      final paused = _Harness()..startAndPresent(['a', 'b']);
      paused.controller.setSpeed(TravelPlaybackSpeed.double);
      paused.controller.pause(TravelPlaybackPauseReason.user);
      final pausedEffects = paused.effects.length;
      final pausedSelections = paused.selectionEffects.length;
      paused.controller.handleReduceMotionChanged(true);
      expect(paused.controller.state.status, TravelPlaybackStatus.paused);
      expect(paused.scheduler.activeCount, 0);
      expect(paused.effects.length, pausedEffects);
      expect(paused.selectionEffects.length, pausedSelections);
      expect(
        paused.controller.state.effectiveDwellDuration,
        const Duration(milliseconds: 2500),
      );

      final completed = _Harness(currentId: 'b')..startAndPresent(['a', 'b']);
      completed.scheduler.latest.fire();
      final completedEffects = completed.effects.length;
      final completedSelections = completed.selectionEffects.length;
      completed.controller.handleReduceMotionChanged(true);
      expect(
        completed.controller.state.status,
        TravelPlaybackStatus.completed,
      );
      expect(completed.scheduler.activeCount, 0);
      expect(completed.effects.length, completedEffects);
      expect(completed.selectionEffects.length, completedSelections);

      final idle = _Harness();
      idle.controller.handleReduceMotionChanged(true);
      expect(idle.controller.state.status, TravelPlaybackStatus.idle);
      expect(idle.controller.state.playbackTripId, isNull);
      expect(idle.scheduler.activeCount, 0);
      expect(idle.effects, isEmpty);
    });
  });

  group('async race guards', () {
    test('Play Ack then Pause rejects old stable', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.acceptLatest();
      harness.controller.pause(TravelPlaybackPauseReason.user);
      harness.stabilize(intent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.scheduler.activeCount, 0);
    });

    test('dwell near firing then manual next cannot double-advance', () {
      final harness = _Harness()..startAndPresent(['a', 'b', 'c']);
      final oldTimer = harness.scheduler.latest;
      harness.controller.manualStep(TravelPlaybackStepDirection.next);
      final manualIntent = harness.latestIntent;
      oldTimer.fire(evenIfCancelled: true);
      expect(harness.latestIntent, same(manualIntent));
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
    });

    test('Stop rejects old Ack, stable and Timer', () {
      final ackHarness = _Harness()..start(['a', 'b']);
      final oldIntent = ackHarness.latestIntent;
      ackHarness.controller.stop();
      ackHarness.accept(oldIntent);
      ackHarness.stabilize(oldIntent);
      expect(ackHarness.controller.state.status, TravelPlaybackStatus.idle);

      final timerHarness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = timerHarness.scheduler.latest;
      timerHarness.controller.stop();
      oldTimer.fire(evenIfCancelled: true);
      expect(timerHarness.controller.state.status, TravelPlaybackStatus.idle);
    });

    test('Replay rejects callback from completed session', () {
      final harness = _Harness(currentId: 'b')..startAndPresent(['a', 'b']);
      final completedTimer = harness.scheduler.latest;
      completedTimer.fire();
      expect(harness.controller.state.status, TravelPlaybackStatus.completed);
      harness.controller.replay();
      final replayIntent = harness.latestIntent;
      completedTimer.fire(evenIfCancelled: true);
      expect(harness.latestIntent, same(replayIntent));
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
    });

    test('reduce-motion rebuild rejects old stable', () {
      final harness = _Harness()..start(['a', 'b']);
      final oldIntent = harness.latestIntent;
      harness.acceptLatest();
      harness.controller.handleReduceMotionChanged(true);
      final refreshed = harness.latestIntent;
      harness.stabilize(oldIntent);
      expect(harness.latestIntent, same(refreshed));
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);
    });

    test('current deletion racing Timer always leaves paused', () {
      const service = TravelPlaybackService();
      final harness = _Harness()..startAndPresent(['a', 'b']);
      final oldTimer = harness.scheduler.latest;
      final result = service.reconcileSnapshot(
        snapshot: _snapshot(['a', 'b']),
        validity: TravelPlaybackValidityFacts(stillPlayableIds: ['b']),
        navigationCurrentId: 'a',
        pendingNextIndex: null,
        resumeIndex: 0,
      );
      harness.controller.reconcile(result);
      oldTimer.fire(evenIfCancelled: true);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(harness.selectionEffects.length, 1);
    });

    test('Trip deletion rejects old Ack and stable', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.controller.handleTripDeleted('trip');
      harness.accept(intent);
      harness.stabilize(intent);
      expect(harness.controller.state.status, TravelPlaybackStatus.idle);
      expect(harness.scheduler.activeCount, 0);
    });

    test('card close racing Ack preserves paused cleared-card state', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.controller.handleCardCloseRequested();
      harness.accept(intent);
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.cardClosed,
      );
      expect(harness.scheduler.activeCount, 0);
    });

    test('mismatched token generation ID Trip and index are rejected', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.currentId = 'a';
      for (final ack in [
        TravelPlaybackSelectionAccepted(
          requestToken: intent.requestToken + 1,
          playbackGeneration: intent.playbackGeneration,
          currentFootprintId: 'a',
          navigationScopeTripId: 'trip',
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
        TravelPlaybackSelectionAccepted(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration + 1,
          currentFootprintId: 'a',
          navigationScopeTripId: 'trip',
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
        TravelPlaybackSelectionAccepted(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          currentFootprintId: 'wrong',
          navigationScopeTripId: 'trip',
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
        TravelPlaybackSelectionAccepted(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          currentFootprintId: 'a',
          navigationScopeTripId: 'other',
          navigationGeneration: 1,
          presentationDisposition:
              TravelPlaybackPresentationDisposition.cameraPending,
        ),
      ]) {
        harness.controller.handleSelectionAck(ack);
      }
      harness.controller.handlePresentationStable(
        TravelPlaybackPresentationStable(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          footprintId: 'a',
          snapshotIndex: 1,
          kind: TravelPlaybackPresentationStableKind.cameraAnimated,
        ),
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      expect(harness.scheduler.activeCount, 0);
    });

    test('valid camera failure pauses; stale failure is silent', () {
      final harness = _Harness()..start(['a', 'b']);
      final intent = harness.latestIntent;
      harness.acceptLatest();
      harness.controller.handleCameraFailure(
        TravelPlaybackCameraFailure(
          requestToken: intent.requestToken + 1,
          playbackGeneration: intent.playbackGeneration,
          footprintId: 'a',
          snapshotIndex: 0,
          reason: TravelPlaybackCameraFailureReason.moveRejected,
        ),
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.preparing);
      harness.controller.handleCameraFailure(
        TravelPlaybackCameraFailure(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          footprintId: 'a',
          snapshotIndex: 0,
          reason: TravelPlaybackCameraFailureReason.moveRejected,
        ),
      );
      expect(harness.controller.state.status, TravelPlaybackStatus.paused);
      expect(
        harness.controller.state.pauseReason,
        TravelPlaybackPauseReason.cameraFailure,
      );
      expect(harness.events.last.type, TravelPlaybackUiEventType.cameraFailure);
    });

    test('Navigation current callback never emits a selection loop', () {
      final harness = _Harness()..start(['a', 'b']);
      final count = harness.selectionEffects.length;
      harness.currentId = 'a';
      harness.controller.handleNavigationCurrentChanged('a');
      expect(harness.selectionEffects.length, count);
      harness.acceptLatest();
      expect(harness.selectionEffects.length, count);
    });
  });
}

TravelPlaybackSnapshot _snapshot(
  List<String> ids, {
  String tripId = 'trip',
}) {
  return TravelPlaybackSnapshot(
    tripId: tripId,
    orderedPlayableIds: ids,
    excludedPartialCount: 1,
    excludedUnknownCount: 2,
    excludedInvalidCoordinateCount: 3,
    excludedRelationshipInvalidCount: 4,
  );
}

class _Harness {
  _Harness({this.currentId}) {
    controller = TravelPlaybackController(
      readNavigationCurrentId: () => currentId,
      scheduler: scheduler,
      onEffect: effects.add,
      onUiEvent: events.add,
    );
  }

  String? currentId;
  final _FakeScheduler scheduler = _FakeScheduler();
  final List<TravelPlaybackEffect> effects = [];
  final List<TravelPlaybackUiEvent> events = [];
  late final TravelPlaybackController controller;

  Iterable<TravelPlaybackRequestSelectionEffect> get selectionEffects =>
      effects.whereType<TravelPlaybackRequestSelectionEffect>();

  TravelPlaybackSelectionIntent get latestIntent =>
      selectionEffects.last.intent;

  void start(List<String> ids) {
    expect(
      controller.start(_snapshot(ids)),
      TravelPlaybackStartResult.started,
    );
  }

  void startAndPresent(List<String> ids) {
    start(ids);
    presentLatest();
  }

  void acceptLatest({
    TravelPlaybackPresentationDisposition disposition =
        TravelPlaybackPresentationDisposition.cameraPending,
  }) {
    accept(latestIntent, disposition: disposition);
  }

  void accept(
    TravelPlaybackSelectionIntent intent, {
    TravelPlaybackPresentationDisposition disposition =
        TravelPlaybackPresentationDisposition.cameraPending,
  }) {
    currentId = intent.footprintId;
    controller.handleNavigationCurrentChanged(currentId);
    controller.handleSelectionAck(
      TravelPlaybackSelectionAccepted(
        requestToken: intent.requestToken,
        playbackGeneration: intent.playbackGeneration,
        currentFootprintId: intent.footprintId,
        navigationScopeTripId: intent.expectedTripId,
        navigationGeneration: intent.requestToken * 10,
        presentationDisposition: disposition,
      ),
    );
  }

  void stabilizeLatest({
    TravelPlaybackPresentationStableKind kind =
        TravelPlaybackPresentationStableKind.cameraAnimated,
  }) {
    stabilize(latestIntent, kind: kind);
  }

  void stabilize(
    TravelPlaybackSelectionIntent intent, {
    TravelPlaybackPresentationStableKind kind =
        TravelPlaybackPresentationStableKind.cameraAnimated,
  }) {
    controller.handlePresentationStable(
      TravelPlaybackPresentationStable(
        requestToken: intent.requestToken,
        playbackGeneration: intent.playbackGeneration,
        footprintId: intent.footprintId,
        snapshotIndex: intent.expectedSnapshotIndex ?? -1,
        kind: kind,
        navigationGeneration: intent.requestToken * 10,
      ),
    );
  }

  void presentLatest({
    TravelPlaybackPresentationDisposition disposition =
        TravelPlaybackPresentationDisposition.cameraPending,
    TravelPlaybackPresentationStableKind kind =
        TravelPlaybackPresentationStableKind.cameraAnimated,
  }) {
    final intent = latestIntent;
    accept(intent, disposition: disposition);
    stabilize(intent, kind: kind);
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
