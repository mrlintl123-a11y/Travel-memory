import 'dart:async';

import '../../../../core/services/travel_playback_models.dart';
import '../models/travel_playback_state.dart';

typedef TravelPlaybackCurrentReader = String? Function();
typedef TravelPlaybackStateListener = void Function(TravelPlaybackState state);
typedef TravelPlaybackEffectListener = void Function(
  TravelPlaybackEffect effect,
);
typedef TravelPlaybackUiEventListener = void Function(
  TravelPlaybackUiEvent event,
);

abstract interface class TravelPlaybackScheduledTask {
  bool get isActive;
  void cancel();
}

abstract interface class TravelPlaybackScheduler {
  TravelPlaybackScheduledTask schedule(
    Duration duration,
    void Function() callback,
  );
}

class TravelPlaybackTimerScheduler implements TravelPlaybackScheduler {
  const TravelPlaybackTimerScheduler();

  @override
  TravelPlaybackScheduledTask schedule(
    Duration duration,
    void Function() callback,
  ) {
    return _TimerScheduledTask(Timer(duration, callback));
  }
}

class _TimerScheduledTask implements TravelPlaybackScheduledTask {
  _TimerScheduledTask(this._timer);

  final Timer _timer;

  @override
  bool get isActive => _timer.isActive;

  @override
  void cancel() => _timer.cancel();
}

class TravelPlaybackController {
  TravelPlaybackController({
    required TravelPlaybackCurrentReader readNavigationCurrentId,
    TravelPlaybackScheduler? scheduler,
    this.onStateChanged,
    this.onEffect,
    this.onUiEvent,
  })  : _readNavigationCurrentId = readNavigationCurrentId,
        _scheduler = scheduler ?? const TravelPlaybackTimerScheduler();

  final TravelPlaybackCurrentReader _readNavigationCurrentId;
  final TravelPlaybackScheduler _scheduler;
  final TravelPlaybackStateListener? onStateChanged;
  final TravelPlaybackEffectListener? onEffect;
  final TravelPlaybackUiEventListener? onUiEvent;

  TravelPlaybackState _state = TravelPlaybackState();
  Map<String, int> _indexById = const {};
  _PendingSelection? _pendingSelection;
  _DwellTicket? _activeDwellTicket;
  int _nextRequestToken = 0;

  TravelPlaybackState get state => _state;
  bool get hasActiveDwellTimer => _activeDwellTicket != null;
  int get activeDwellTimerCount => hasActiveDwellTimer ? 1 : 0;

  TravelPlaybackStartResult start(TravelPlaybackSnapshot snapshot) {
    if (_state.isDisposed) return TravelPlaybackStartResult.disposed;
    if (_state.status != TravelPlaybackStatus.idle) {
      return TravelPlaybackStartResult.alreadyActive;
    }
    if (_state.lifecycle != TravelPlaybackLifecycle.active) {
      return TravelPlaybackStartResult.inactive;
    }
    if (snapshot.playableCount < 2) {
      _emitUiEvent(
        TravelPlaybackUiEvent(
          type: TravelPlaybackUiEventType.sessionUnavailable,
          playbackGeneration: _state.generation,
        ),
      );
      return TravelPlaybackStartResult.invalidSnapshot;
    }

    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    final ids = snapshot.orderedPlayableIds;
    _indexById = immutablePlaybackIndex(ids);
    final currentIndex = _indexById[_readNavigationCurrentId()];
    final startIndex = currentIndex ?? 0;
    _publish(
      TravelPlaybackState(
        status: TravelPlaybackStatus.preparing,
        playbackTripId: snapshot.tripId,
        playableFootprintIds: ids,
        resumeIndex: startIndex,
        pendingNextIndex: startIndex,
        speed: _state.speed,
        generation: generation,
        excludedPartialCount: snapshot.excludedPartialCount,
        excludedUnknownCount: snapshot.excludedUnknownCount,
        excludedInvalidCoordinateCount: snapshot.excludedInvalidCoordinateCount,
        excludedRelationshipInvalidCount:
            snapshot.excludedRelationshipInvalidCount,
        mapMode: _state.mapMode,
        lifecycle: _state.lifecycle,
        reduceMotion: _state.reduceMotion,
      ),
    );
    _requestSelection(startIndex, TravelPlaybackSelectionCause.start);
    return TravelPlaybackStartResult.started;
  }

  void pause(TravelPlaybackPauseReason reason) {
    if (_state.isDisposed ||
        _state.status == TravelPlaybackStatus.idle ||
        _state.playableFootprintIds.isEmpty) {
      return;
    }
    if (_state.status == TravelPlaybackStatus.paused &&
        _state.pauseReason == reason) {
      return;
    }

    final currentIndex = _indexById[_readNavigationCurrentId()];
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.paused,
        generation: generation,
        resumeIndex: currentIndex ?? _state.resumeIndex,
        clearPendingNextIndex: true,
        pauseReason: reason,
      ),
    );
    _emitCancelCamera(_effectCauseForPause(reason));
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.playbackPaused,
        playbackGeneration: generation,
        pauseReason: reason,
      ),
    );
  }

  bool resume() {
    if (_state.isDisposed || _state.status != TravelPlaybackStatus.paused) {
      return false;
    }
    if (_state.playableFootprintIds.isEmpty) {
      _clearSession(status: TravelPlaybackStatus.idle);
      return false;
    }
    if (_state.lifecycle != TravelPlaybackLifecycle.active) return false;
    final targetIndex = _resolveAnchorIndex();
    if (targetIndex == null) {
      _clearSession(status: TravelPlaybackStatus.idle);
      return false;
    }

    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.preparing,
        generation: generation,
        resumeIndex: targetIndex,
        pendingNextIndex: targetIndex,
        clearPauseReason: true,
      ),
    );
    _requestSelection(targetIndex, TravelPlaybackSelectionCause.resume);
    return true;
  }

  void stop() {
    if (_state.isDisposed) return;
    final tripId = _state.playbackTripId;
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _clearSession(
      status: TravelPlaybackStatus.idle,
      generation: generation,
    );
    if (tripId != null) {
      _emitCancelCamera(
        TravelPlaybackEffectCause.stop,
        generation: generation,
        tripId: tripId,
      );
    }
  }

  bool replay() {
    if (_state.isDisposed ||
        _state.status != TravelPlaybackStatus.completed ||
        _state.playableFootprintIds.isEmpty ||
        _state.lifecycle != TravelPlaybackLifecycle.active) {
      return false;
    }
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.preparing,
        generation: generation,
        resumeIndex: 0,
        pendingNextIndex: 0,
        clearPauseReason: true,
      ),
    );
    _requestSelection(0, TravelPlaybackSelectionCause.replay);
    return true;
  }

  void setSpeed(TravelPlaybackSpeed speed) {
    if (_state.isDisposed || _state.speed == speed) return;
    if (_state.status == TravelPlaybackStatus.playing) {
      final currentId = _readNavigationCurrentId();
      final currentIndex = _indexById[currentId];
      if (currentId == null || currentIndex == null) {
        _publish(_state.copyWith(speed: speed));
        pause(TravelPlaybackPauseReason.currentUnavailable);
        return;
      }
      _cancelDwellTimer();
      final generation = _state.generation + 1;
      _publish(
        _state.copyWith(
          speed: speed,
          generation: generation,
          resumeIndex: currentIndex,
        ),
      );
      _startDwellTimer(currentId, currentIndex);
    } else {
      _publish(_state.copyWith(speed: speed));
    }
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.speedChanged,
        playbackGeneration: _state.generation,
        speed: speed,
      ),
    );
  }

  void manualStep(TravelPlaybackStepDirection direction) {
    if (_state.isDisposed || _state.playableFootprintIds.isEmpty) return;
    pause(TravelPlaybackPauseReason.manualNavigation);
    _supersedePausedPendingSelection();
    final anchorIndex = _resolveAnchorIndex();
    if (anchorIndex == null) return;
    final targetIndex = direction == TravelPlaybackStepDirection.previous
        ? anchorIndex - 1
        : anchorIndex + 1;
    if (targetIndex < 0 || targetIndex >= _state.playableFootprintIds.length) {
      return;
    }
    _publish(_state.copyWith(pendingNextIndex: targetIndex));
    _requestSelection(
      targetIndex,
      direction == TravelPlaybackStepDirection.previous
          ? TravelPlaybackSelectionCause.manualPrevious
          : TravelPlaybackSelectionCause.manualNext,
    );
  }

  void handleMarkerSelectionRequested({
    required String footprintId,
    required TravelPlaybackMarkerClassification classification,
  }) {
    if (_state.isDisposed) return;
    if (classification == TravelPlaybackMarkerClassification.invalid) return;
    pause(TravelPlaybackPauseReason.markerSelection);
    _supersedePausedPendingSelection();
    switch (classification) {
      case TravelPlaybackMarkerClassification.inSnapshot:
        final index = _indexById[footprintId];
        if (index == null) return;
        _publish(_state.copyWith(pendingNextIndex: index));
        _requestSelection(
          index,
          TravelPlaybackSelectionCause.markerSelection,
        );
      case TravelPlaybackMarkerClassification.sameTripExcluded:
        _requestSelectionById(
          footprintId: footprintId,
          expectedSnapshotIndex: null,
          cause: TravelPlaybackSelectionCause.markerSelection,
        );
      case TravelPlaybackMarkerClassification.outsidePlaybackTrip:
        _emitUiEvent(
          TravelPlaybackUiEvent(
            type: TravelPlaybackUiEventType.selectionRejected,
            playbackGeneration: _state.generation,
            footprintId: footprintId,
            selectionRejectionReason:
                TravelPlaybackSelectionRejectionReason.outsideScope,
          ),
        );
      case TravelPlaybackMarkerClassification.invalid:
        break;
    }
  }

  void handleCardCloseRequested() {
    if (_state.isDisposed || _state.playbackTripId == null) return;
    pause(TravelPlaybackPauseReason.cardClosed);
    onEffect?.call(
      TravelPlaybackClearNavigationSelectionEffect(
        playbackGeneration: _state.generation,
        requestToken: _allocateRequestToken(),
        expectedTripId: _state.playbackTripId!,
      ),
    );
  }

  void handleSelectionAck(TravelPlaybackSelectionAck ack) {
    if (_state.isDisposed) return;
    final pending = _pendingSelection;
    if (pending == null ||
        ack.requestToken != pending.intent.requestToken ||
        ack.playbackGeneration != pending.intent.playbackGeneration ||
        ack.playbackGeneration != _state.generation) {
      return;
    }

    if (ack is TravelPlaybackSelectionRejected) {
      if (pending.accepted != null) return;
      if (pending.intent.isAutomatic &&
          _isPermanentSelectionRejection(ack.reason)) {
        final tripId = _state.playbackTripId!;
        _cancelDwellTimer();
        _pendingSelection = null;
        final generation = _state.generation + 1;
        _clearSession(
          status: TravelPlaybackStatus.idle,
          generation: generation,
        );
        _emitCancelCamera(
          TravelPlaybackEffectCause.dataReconcile,
          generation: generation,
          tripId: tripId,
        );
      } else if (pending.intent.isAutomatic) {
        pause(TravelPlaybackPauseReason.currentUnavailable);
      } else {
        _supersedePausedPendingSelection();
      }
      _emitUiEvent(
        TravelPlaybackUiEvent(
          type: TravelPlaybackUiEventType.selectionRejected,
          playbackGeneration: _state.generation,
          footprintId: pending.intent.footprintId,
          selectionRejectionReason: ack.reason,
        ),
      );
      return;
    }

    final accepted = ack as TravelPlaybackSelectionAccepted;
    final intent = pending.intent;
    final currentId = _readNavigationCurrentId();
    final resolvedIndex = _indexById[intent.footprintId];
    if (accepted.currentFootprintId != intent.footprintId ||
        accepted.navigationScopeTripId != intent.expectedTripId ||
        currentId != intent.footprintId ||
        (intent.expectedSnapshotIndex != null &&
            resolvedIndex != intent.expectedSnapshotIndex) ||
        _state.playbackTripId != intent.expectedTripId) {
      return;
    }

    if (!intent.isAutomatic) {
      _pendingSelection = null;
      _publish(
        _state.copyWith(
          resumeIndex: resolvedIndex ?? _state.resumeIndex,
          clearPendingNextIndex: true,
        ),
      );
      _emitUiEvent(
        TravelPlaybackUiEvent(
          type: TravelPlaybackUiEventType.manualSelectionPresented,
          playbackGeneration: _state.generation,
          footprintId: intent.footprintId,
        ),
      );
      return;
    }

    if (_state.status != TravelPlaybackStatus.preparing) return;
    final previousAccepted = pending.accepted;
    if (previousAccepted == null ||
        (previousAccepted.presentationDisposition ==
                TravelPlaybackPresentationDisposition.waitingForMap &&
            accepted.presentationDisposition !=
                TravelPlaybackPresentationDisposition.waitingForMap)) {
      pending.accepted = accepted;
    }
  }

  void handleNavigationCurrentChanged(String? currentFootprintId) {
    if (_state.isDisposed || currentFootprintId != _readNavigationCurrentId()) {
      return;
    }
    final pendingId = _pendingSelection?.intent.footprintId;
    if (pendingId == currentFootprintId) return;
    if (_state.status == TravelPlaybackStatus.preparing &&
        _pendingSelection != null) {
      pause(TravelPlaybackPauseReason.manualNavigation);
      return;
    }
    final currentIndex = _indexById[currentFootprintId];
    if (_state.status == TravelPlaybackStatus.playing) {
      if (_activeDwellTicket?.expectedId != currentFootprintId) {
        pause(TravelPlaybackPauseReason.manualNavigation);
      }
      return;
    }
    if ((_state.status == TravelPlaybackStatus.paused ||
            _state.status == TravelPlaybackStatus.completed) &&
        currentIndex != null &&
        _pendingSelection == null) {
      _publish(_state.copyWith(resumeIndex: currentIndex));
    }
  }

  void handlePresentationStable(TravelPlaybackPresentationStable stable) {
    if (_state.isDisposed || _state.status != TravelPlaybackStatus.preparing) {
      return;
    }
    final pending = _pendingSelection;
    final accepted = pending?.accepted;
    if (pending == null ||
        accepted == null ||
        stable.requestToken != pending.intent.requestToken ||
        stable.playbackGeneration != pending.intent.playbackGeneration ||
        stable.playbackGeneration != _state.generation ||
        stable.footprintId != pending.intent.footprintId ||
        stable.snapshotIndex != pending.intent.expectedSnapshotIndex ||
        _indexById[stable.footprintId] != stable.snapshotIndex ||
        _readNavigationCurrentId() != stable.footprintId ||
        (stable.navigationGeneration != null &&
            stable.navigationGeneration != accepted.navigationGeneration) ||
        !_stableKindMatches(
          accepted.presentationDisposition,
          stable.kind,
        )) {
      return;
    }

    _pendingSelection = null;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.playing,
        resumeIndex: stable.snapshotIndex,
        clearPendingNextIndex: true,
      ),
    );
    _startDwellTimer(stable.footprintId, stable.snapshotIndex);
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.automaticCurrentPresented,
        playbackGeneration: _state.generation,
        footprintId: stable.footprintId,
      ),
    );
  }

  void handleCameraFailure(TravelPlaybackCameraFailure failure) {
    if (_state.isDisposed || _state.status != TravelPlaybackStatus.preparing) {
      return;
    }
    final pending = _pendingSelection;
    if (pending == null ||
        pending.accepted == null ||
        failure.requestToken != pending.intent.requestToken ||
        failure.playbackGeneration != pending.intent.playbackGeneration ||
        failure.playbackGeneration != _state.generation ||
        failure.footprintId != pending.intent.footprintId ||
        failure.snapshotIndex != pending.intent.expectedSnapshotIndex ||
        _indexById[failure.footprintId] != failure.snapshotIndex ||
        _readNavigationCurrentId() != failure.footprintId) {
      return;
    }

    pause(TravelPlaybackPauseReason.cameraFailure);
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.cameraFailure,
        playbackGeneration: _state.generation,
        footprintId: failure.footprintId,
        cameraFailureReason: failure.reason,
      ),
    );
  }

  void handleUserMapInteraction() {
    pause(TravelPlaybackPauseReason.gesture);
  }

  void handleMapModeChanged(TravelPlaybackMapMode mode) {
    if (_state.isDisposed || _state.mapMode == mode) return;
    _publish(_state.copyWith(mapMode: mode));
    if (_state.status == TravelPlaybackStatus.playing ||
        _state.status == TravelPlaybackStatus.preparing) {
      pause(TravelPlaybackPauseReason.modeChanged);
    }
  }

  void handleReduceMotionChanged(bool reduceMotion) {
    if (_state.isDisposed || _state.reduceMotion == reduceMotion) return;
    if (_state.status != TravelPlaybackStatus.playing &&
        _state.status != TravelPlaybackStatus.preparing) {
      _publish(_state.copyWith(reduceMotion: reduceMotion));
      return;
    }

    final targetIndex = _resolveAnchorIndex();
    final tripId = _state.playbackTripId;
    if (targetIndex == null || tripId == null) {
      _publish(_state.copyWith(reduceMotion: reduceMotion));
      stop();
      return;
    }
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.preparing,
        generation: generation,
        reduceMotion: reduceMotion,
        resumeIndex: targetIndex,
        pendingNextIndex: targetIndex,
        clearPauseReason: true,
      ),
    );
    _emitCancelCamera(TravelPlaybackEffectCause.reduceMotion);
    _requestSelection(
      targetIndex,
      TravelPlaybackSelectionCause.reduceMotionRefresh,
    );
  }

  void handleLifecycleChanged(TravelPlaybackLifecycle lifecycle) {
    if (_state.isDisposed) return;
    if (lifecycle == TravelPlaybackLifecycle.disposed) {
      dispose();
      return;
    }
    if (_state.lifecycle == lifecycle) return;
    _publish(_state.copyWith(lifecycle: lifecycle));
    if (lifecycle == TravelPlaybackLifecycle.inactive &&
        (_state.status == TravelPlaybackStatus.playing ||
            _state.status == TravelPlaybackStatus.preparing)) {
      pause(TravelPlaybackPauseReason.lifecycle);
    }
  }

  void reconcile(TravelPlaybackReconcileResult result) {
    if (_state.isDisposed || _state.playbackTripId == null) return;
    if (result.disposition ==
            TravelPlaybackReconcileDisposition.tripInvalidated ||
        result.retainedIds.isEmpty) {
      final tripId = _state.playbackTripId!;
      _cancelDwellTimer();
      _pendingSelection = null;
      final generation = _state.generation + 1;
      _clearSession(
        status: TravelPlaybackStatus.idle,
        generation: generation,
      );
      _emitCancelCamera(
        TravelPlaybackEffectCause.dataReconcile,
        generation: generation,
        tripId: tripId,
      );
      _emitUiEvent(
        TravelPlaybackUiEvent(
          type: TravelPlaybackUiEventType.sessionUnavailable,
          playbackGeneration: generation,
        ),
      );
      return;
    }

    final pendingIntent = _pendingSelection?.intent;
    _indexById = immutablePlaybackIndex(result.retainedIds);
    _publish(
      _state.copyWith(
        playableFootprintIds: result.retainedIds,
        resumeIndex: result.normalizedResumeIndex,
      ),
    );

    if (result.currentWasRemoved) {
      pause(TravelPlaybackPauseReason.currentUnavailable);
      return;
    }
    if (result.currentCoordinatesChanged) {
      pause(TravelPlaybackPauseReason.dataChanged);
      return;
    }

    if (pendingIntent != null) {
      final newPendingIndex = _indexById[pendingIntent.footprintId];
      if (result.pendingTargetWasRemoved ||
          (pendingIntent.expectedSnapshotIndex != null &&
              newPendingIndex != pendingIntent.expectedSnapshotIndex)) {
        _cancelDwellTimer();
        _pendingSelection = null;
        final generation = _state.generation + 1;
        final retargetIndex = result.pendingTargetWasRemoved
            ? result.retargetedPendingIndex
            : newPendingIndex;
        _publish(
          _state.copyWith(
            generation: generation,
            clearPendingNextIndex: true,
          ),
        );
        _emitCancelCamera(TravelPlaybackEffectCause.dataReconcile);
        if (retargetIndex == null) {
          if (pendingIntent.isAutomatic) {
            _completeAtCurrentGeneration();
          } else {
            _emitUiEvent(
              TravelPlaybackUiEvent(
                type: TravelPlaybackUiEventType.selectionRejected,
                playbackGeneration: _state.generation,
                footprintId: pendingIntent.footprintId,
                selectionRejectionReason:
                    TravelPlaybackSelectionRejectionReason.notFound,
              ),
            );
          }
          return;
        }
        _publish(
          _state.copyWith(
            status: pendingIntent.isAutomatic
                ? TravelPlaybackStatus.preparing
                : TravelPlaybackStatus.paused,
            pendingNextIndex: retargetIndex,
          ),
        );
        _requestSelection(
          retargetIndex,
          pendingIntent.cause,
        );
        return;
      }
    }

    final ticket = _activeDwellTicket;
    if (ticket != null) {
      final newIndex = _indexById[ticket.expectedId];
      if (newIndex == null) {
        pause(TravelPlaybackPauseReason.currentUnavailable);
      } else {
        ticket.expectedIndex = newIndex;
        _publish(_state.copyWith(resumeIndex: newIndex));
      }
    }
  }

  void handleCurrentCoordinatesChanged() {
    if (_state.isDisposed || _state.playbackTripId == null) return;
    pause(TravelPlaybackPauseReason.dataChanged);
  }

  void handleTripDeleted(String tripId) {
    if (_state.isDisposed || tripId != _state.playbackTripId) return;
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _clearSession(
      status: TravelPlaybackStatus.idle,
      generation: generation,
    );
    _emitCancelCamera(
      TravelPlaybackEffectCause.tripDeleted,
      generation: generation,
      tripId: tripId,
    );
    onEffect?.call(
      TravelPlaybackExitTripToGlobalEffect(
        playbackGeneration: generation,
        requestToken: _allocateRequestToken(),
        expectedTripId: tripId,
      ),
    );
  }

  void dispose() {
    if (_state.isDisposed) return;
    final tripId = _state.playbackTripId;
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _clearSession(
      status: TravelPlaybackStatus.disposed,
      generation: generation,
      lifecycle: TravelPlaybackLifecycle.disposed,
    );
    if (tripId != null) {
      _emitCancelCamera(
        TravelPlaybackEffectCause.lifecycle,
        generation: generation,
        tripId: tripId,
      );
    }
  }

  void _requestSelection(
    int index,
    TravelPlaybackSelectionCause cause,
  ) {
    _requestSelectionById(
      footprintId: _state.playableFootprintIds[index],
      expectedSnapshotIndex: index,
      cause: cause,
    );
  }

  void _requestSelectionById({
    required String footprintId,
    required int? expectedSnapshotIndex,
    required TravelPlaybackSelectionCause cause,
  }) {
    final tripId = _state.playbackTripId;
    if (tripId == null) return;
    final intent = TravelPlaybackSelectionIntent(
      requestToken: _allocateRequestToken(),
      playbackGeneration: _state.generation,
      footprintId: footprintId,
      expectedTripId: tripId,
      expectedSnapshotIndex: expectedSnapshotIndex,
      cause: cause,
    );
    _pendingSelection = _PendingSelection(intent);
    onEffect?.call(TravelPlaybackRequestSelectionEffect(intent: intent));
  }

  void _startDwellTimer(String expectedId, int expectedIndex) {
    _cancelDwellTimer();
    final ticket = _DwellTicket(
      generation: _state.generation,
      expectedId: expectedId,
      expectedIndex: expectedIndex,
    );
    _activeDwellTicket = ticket;
    ticket.task = _scheduler.schedule(
      _state.effectiveDwellDuration,
      () => _handleDwellElapsed(ticket),
    );
  }

  void _handleDwellElapsed(_DwellTicket ticket) {
    if (!identical(_activeDwellTicket, ticket)) return;
    _activeDwellTicket = null;
    if (_state.isDisposed ||
        _state.status != TravelPlaybackStatus.playing ||
        _state.generation != ticket.generation ||
        _state.pendingNextIndex != null ||
        _readNavigationCurrentId() != ticket.expectedId ||
        _indexById[ticket.expectedId] != ticket.expectedIndex) {
      return;
    }
    final currentIndex = _indexById[ticket.expectedId]!;
    if (currentIndex >= _state.playableFootprintIds.length - 1) {
      _complete(currentIndex);
      return;
    }

    final nextIndex = currentIndex + 1;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.preparing,
        generation: generation,
        resumeIndex: currentIndex,
        pendingNextIndex: nextIndex,
      ),
    );
    _requestSelection(nextIndex, TravelPlaybackSelectionCause.advance);
  }

  void _complete(int currentIndex) {
    _cancelDwellTimer();
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.completed,
        generation: generation,
        resumeIndex: currentIndex,
        clearPendingNextIndex: true,
        clearPauseReason: true,
      ),
    );
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.playbackCompleted,
        playbackGeneration: generation,
        footprintId: _readNavigationCurrentId(),
      ),
    );
  }

  void _completeAtCurrentGeneration() {
    _cancelDwellTimer();
    _pendingSelection = null;
    final currentIndex = _indexById[_readNavigationCurrentId()] ??
        _state.resumeIndex?.clamp(0, _state.playableFootprintIds.length - 1) ??
        _state.playableFootprintIds.length - 1;
    _publish(
      _state.copyWith(
        status: TravelPlaybackStatus.completed,
        resumeIndex: currentIndex,
        clearPendingNextIndex: true,
        clearPauseReason: true,
      ),
    );
    _emitUiEvent(
      TravelPlaybackUiEvent(
        type: TravelPlaybackUiEventType.playbackCompleted,
        playbackGeneration: _state.generation,
        footprintId: _readNavigationCurrentId(),
      ),
    );
  }

  int? _resolveAnchorIndex() {
    if (_state.playableFootprintIds.isEmpty) return null;
    final currentIndex = _indexById[_readNavigationCurrentId()];
    if (currentIndex != null) return currentIndex;
    return (_state.resumeIndex ?? 0)
        .clamp(0, _state.playableFootprintIds.length - 1);
  }

  void _cancelDwellTimer() {
    _activeDwellTicket?.task?.cancel();
    _activeDwellTicket = null;
  }

  void _supersedePausedPendingSelection() {
    if (_state.status != TravelPlaybackStatus.paused ||
        _pendingSelection == null) {
      return;
    }
    _pendingSelection = null;
    final generation = _state.generation + 1;
    _publish(
      _state.copyWith(
        generation: generation,
        clearPendingNextIndex: true,
      ),
    );
    _emitCancelCamera(TravelPlaybackEffectCause.pause);
  }

  void _emitCancelCamera(
    TravelPlaybackEffectCause cause, {
    int? generation,
    String? tripId,
  }) {
    final expectedTripId = tripId ?? _state.playbackTripId;
    if (expectedTripId == null) return;
    onEffect?.call(
      TravelPlaybackCancelCameraEffect(
        playbackGeneration: generation ?? _state.generation,
        requestToken: _allocateRequestToken(),
        expectedTripId: expectedTripId,
        cause: cause,
      ),
    );
  }

  TravelPlaybackEffectCause _effectCauseForPause(
    TravelPlaybackPauseReason reason,
  ) {
    return switch (reason) {
      TravelPlaybackPauseReason.cameraFailure =>
        TravelPlaybackEffectCause.cameraFailure,
      TravelPlaybackPauseReason.cardClosed =>
        TravelPlaybackEffectCause.cardClosed,
      TravelPlaybackPauseReason.dataChanged ||
      TravelPlaybackPauseReason.currentUnavailable =>
        TravelPlaybackEffectCause.dataReconcile,
      TravelPlaybackPauseReason.modeChanged =>
        TravelPlaybackEffectCause.modeChanged,
      TravelPlaybackPauseReason.lifecycle =>
        TravelPlaybackEffectCause.lifecycle,
      TravelPlaybackPauseReason.manualNavigation =>
        TravelPlaybackEffectCause.manualNavigation,
      _ => TravelPlaybackEffectCause.pause,
    };
  }

  bool _stableKindMatches(
    TravelPlaybackPresentationDisposition disposition,
    TravelPlaybackPresentationStableKind kind,
  ) {
    return switch (disposition) {
      TravelPlaybackPresentationDisposition.previewFrameRequired =>
        kind == TravelPlaybackPresentationStableKind.previewFrame,
      TravelPlaybackPresentationDisposition.cameraPending =>
        kind != TravelPlaybackPresentationStableKind.previewFrame,
      TravelPlaybackPresentationDisposition.waitingForMap => false,
    };
  }

  bool _isPermanentSelectionRejection(
    TravelPlaybackSelectionRejectionReason reason,
  ) {
    return reason == TravelPlaybackSelectionRejectionReason.outsideScope ||
        reason == TravelPlaybackSelectionRejectionReason.invalidRelationship;
  }

  void _clearSession({
    required TravelPlaybackStatus status,
    int? generation,
    TravelPlaybackLifecycle? lifecycle,
  }) {
    _indexById = const {};
    _publish(
      TravelPlaybackState(
        status: status,
        speed: _state.speed,
        generation: generation ?? _state.generation,
        mapMode: _state.mapMode,
        lifecycle: lifecycle ?? _state.lifecycle,
        reduceMotion: _state.reduceMotion,
      ),
    );
  }

  int _allocateRequestToken() => ++_nextRequestToken;

  void _publish(TravelPlaybackState next) {
    _state = next;
    onStateChanged?.call(next);
  }

  void _emitUiEvent(TravelPlaybackUiEvent event) {
    onUiEvent?.call(event);
  }
}

class _PendingSelection {
  _PendingSelection(this.intent);

  final TravelPlaybackSelectionIntent intent;
  TravelPlaybackSelectionAccepted? accepted;
}

class _DwellTicket {
  _DwellTicket({
    required this.generation,
    required this.expectedId,
    required this.expectedIndex,
  });

  final int generation;
  final String expectedId;
  int expectedIndex;
  TravelPlaybackScheduledTask? task;
}
