import 'package:flutter/scheduler.dart';

import '../../../../core/services/footprint_navigation_models.dart';
import '../../../../core/services/footprint_navigation_service.dart';
import '../../../../core/services/footprint_route_service.dart';
import '../../../../core/services/travel_playback_models.dart';
import '../../../../core/services/travel_playback_service.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/trip.dart';
import 'footprint_map_navigation_controller.dart';
import 'travel_playback_controller.dart';

typedef MapPlaybackMountedReader = bool Function();
typedef MapPlaybackReadyReader = bool Function();
typedef MapPlaybackPostFrameScheduler = void Function(
  FrameCallback callback,
);
typedef MapPlaybackUiEventListener = void Function(TravelPlaybackUiEvent event);

class MapPlaybackStartResult {
  const MapPlaybackStartResult({
    this.snapshotBuildResult,
    this.playbackStartResult,
  });

  final TravelPlaybackSnapshotBuildResult? snapshotBuildResult;
  final TravelPlaybackStartResult? playbackStartResult;

  bool get started =>
      snapshotBuildResult?.isSuccess == true &&
      playbackStartResult == TravelPlaybackStartResult.started;
}

/// A read-only selector row derived with the same Navigation and Playback
/// services used by the production start pipeline.
class MapPlaybackTripCandidate {
  const MapPlaybackTripCandidate({
    required this.tripId,
    required this.title,
    required this.snapshotBuildResult,
  });

  final String tripId;
  final String title;
  final TravelPlaybackSnapshotBuildResult snapshotBuildResult;

  int get playableCount => snapshotBuildResult.playableCount;
  int get excludedCount =>
      snapshotBuildResult.excludedPartialCount +
      snapshotBuildResult.excludedUnknownCount +
      snapshotBuildResult.excludedInvalidCoordinateCount +
      snapshotBuildResult.excludedRelationshipInvalidCount;
  bool get isPlayable => snapshotBuildResult.isSuccess && playableCount >= 2;
}

/// Page-level, one-way bridge between Playback and map Navigation.
///
/// This class deliberately owns no Playback state machine, camera animation,
/// or dwell timer. It only translates typed effects and page facts at the
/// boundary between the two independently-owned controllers.
class MapPlaybackCoordinator {
  MapPlaybackCoordinator({
    required this.navigationController,
    required this.playbackController,
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    required MapPlaybackReadyReader isMapReady,
    required MapPlaybackMountedReader isMounted,
    MapPlaybackPostFrameScheduler? schedulePostFrame,
    this.onPlaybackUiEvent,
    TravelPlaybackService playbackService = const TravelPlaybackService(),
    FootprintNavigationService navigationService =
        const FootprintNavigationService(),
  })  : _footprints = List<Footprint>.of(footprints),
        _trips = List<Trip>.of(trips),
        _isMapReady = isMapReady,
        _isMounted = isMounted,
        _schedulePostFrame =
            schedulePostFrame ?? SchedulerBinding.instance.addPostFrameCallback,
        _playbackService = playbackService,
        _navigationService = navigationService;

  final FootprintMapNavigationController navigationController;
  final TravelPlaybackController playbackController;
  final MapPlaybackUiEventListener? onPlaybackUiEvent;
  final MapPlaybackReadyReader _isMapReady;
  final MapPlaybackMountedReader _isMounted;
  final MapPlaybackPostFrameScheduler _schedulePostFrame;
  final TravelPlaybackService _playbackService;
  final FootprintNavigationService _navigationService;

  List<Footprint> _footprints;
  List<Trip> _trips;
  _MapPlaybackPipeline? _pipeline;
  int _previewCallbackGeneration = 0;
  int _selectionInvocationCount = 0;
  int _selectionAckCount = 0;
  bool _disposed = false;

  bool get isDisposed => _disposed;
  int get debugSelectionInvocationCount => _selectionInvocationCount;
  int get debugSelectionAckCount => _selectionAckCount;

  /// Builds selector rows in the repository-provided Trip display order.
  /// This is a pure preview: it never changes Navigation scope or Playback.
  List<MapPlaybackTripCandidate> buildTripCandidates() {
    if (_disposed) return const [];
    final relationships = FootprintTripRelationshipIndex.build(
      footprints: _footprints,
      trips: _trips,
    );
    return [
      for (final trip in _trips)
        MapPlaybackTripCandidate(
          tripId: trip.id,
          title: trip.title.trim().isEmpty ? '未命名行程' : trip.title.trim(),
          snapshotBuildResult: _previewSnapshot(
            trip,
            relationships,
          ),
        ),
    ];
  }

  /// Resolves only the product-approved direct-entry case: Navigation current
  /// has one valid Trip relationship and that Trip has a playable snapshot.
  String? resolveDirectEntryTripId() {
    if (_disposed) return null;
    final currentId = navigationController.currentFootprintId;
    if (currentId == null) return null;
    final relationships = FootprintTripRelationshipIndex.build(
      footprints: _footprints,
      trips: _trips,
    );
    final tripId = relationships.validTripIdByFootprintId[currentId];
    if (tripId == null) return null;
    for (final candidate in buildTripCandidates()) {
      if (candidate.tripId == tripId && candidate.isPlayable) return tripId;
    }
    return null;
  }

  void pausePlayback() {
    if (_disposed) return;
    playbackController.pause(TravelPlaybackPauseReason.user);
  }

  bool resumePlayback() => !_disposed && playbackController.resume();

  bool replayPlayback() => !_disposed && playbackController.replay();

  void stopPlayback() {
    if (_disposed) return;
    playbackController.stop();
  }

  void setPlaybackSpeed(TravelPlaybackSpeed speed) {
    if (_disposed) return;
    playbackController.setSpeed(speed);
  }

  /// Reopens the card at the saved snapshot anchor without resuming dwell.
  bool restorePlaybackCard() {
    if (_disposed || !_hasPlaybackSession) return false;
    if (navigationController.currentFootprintId != null) return true;
    final state = playbackController.state;
    if (state.playableFootprintIds.isEmpty) return false;
    final index = (state.resumeIndex ?? 0)
        .clamp(0, state.playableFootprintIds.length - 1);
    if (state.status == TravelPlaybackStatus.completed) {
      return navigationController.selectMarker(
        state.playableFootprintIds[index],
      );
    }
    playbackController.handleMarkerSelectionRequested(
      footprintId: state.playableFootprintIds[index],
      classification: TravelPlaybackMarkerClassification.inSnapshot,
    );
    return navigationController.currentFootprintId != null;
  }

  /// Establishes the requested explicit Trip scope, builds the immutable
  /// snapshot from that exact Navigation result, then starts Playback.
  /// Nothing falls back to Global or an inferred scope on failure.
  MapPlaybackStartResult startPlayback(String requestedTripId) {
    if (_disposed || playbackController.state.isDisposed) {
      return const MapPlaybackStartResult(
        playbackStartResult: TravelPlaybackStartResult.disposed,
      );
    }
    if (playbackController.state.status != TravelPlaybackStatus.idle) {
      return const MapPlaybackStartResult(
        playbackStartResult: TravelPlaybackStartResult.alreadyActive,
      );
    }
    final preparation = navigationController
        .prepareExplicitTripScopeForPlayback(requestedTripId);
    if (preparation is FootprintMapPlaybackScopePreparationRejected) {
      return MapPlaybackStartResult(
        snapshotBuildResult: TravelPlaybackSnapshotBuildResult.failure(
          failure: _snapshotFailureForUnpreparedTrip(requestedTripId),
        ),
      );
    }
    final scope = navigationController.state.navigationResult.scope;
    if (scope.kind != FootprintNavigationScopeKind.trip ||
        scope.origin != FootprintNavigationScopeOrigin.explicitTrip ||
        scope.tripId != requestedTripId) {
      return MapPlaybackStartResult(
        snapshotBuildResult: TravelPlaybackSnapshotBuildResult.failure(
          failure: TravelPlaybackSnapshotFailure.invalidRequestedScope,
        ),
      );
    }
    final snapshotBuildResult = _playbackService.buildSnapshot(
      requestedTripId: requestedTripId,
      navigationResult: navigationController.state.navigationResult,
      footprints: _footprints,
      trips: _trips,
      relationshipIndex: FootprintTripRelationshipIndex.build(
        footprints: _footprints,
        trips: _trips,
      ),
    );
    final snapshot = snapshotBuildResult.snapshot;
    if (snapshot == null) {
      return MapPlaybackStartResult(
        snapshotBuildResult: snapshotBuildResult,
      );
    }
    return MapPlaybackStartResult(
      snapshotBuildResult: snapshotBuildResult,
      playbackStartResult: playbackController.start(snapshot),
    );
  }

  TravelPlaybackSnapshotBuildResult _previewSnapshot(
    Trip trip,
    FootprintTripRelationshipIndex relationships,
  ) {
    final navigationResult = _navigationService.startSession(
      footprints: _footprints,
      trips: _trips,
      explicitTripId: trip.id,
    );
    return _playbackService.buildSnapshot(
      requestedTripId: trip.id,
      navigationResult: navigationResult,
      footprints: _footprints,
      trips: _trips,
      relationshipIndex: relationships,
    );
  }

  /// The only entry point for effects emitted by [TravelPlaybackController].
  void handlePlaybackEffect(TravelPlaybackEffect effect) {
    if (_disposed) return;
    switch (effect) {
      case TravelPlaybackRequestSelectionEffect():
        _requestSelection(effect.intent);
      case TravelPlaybackCancelCameraEffect():
        _cancelPlaybackCamera();
      case TravelPlaybackClearNavigationSelectionEffect():
        _invalidatePipeline();
        navigationController.closeSelection();
      case TravelPlaybackExitTripToGlobalEffect():
        _invalidatePipeline();
        navigationController.exitExplicitTripScopeToGlobal(
          expectedTripId: effect.expectedTripId,
          focusCurrentCamera: false,
        );
    }
  }

  void handlePlaybackUiEvent(TravelPlaybackUiEvent event) {
    if (!_disposed) onPlaybackUiEvent?.call(event);
  }

  /// Navigation current changes are facts only. Selection Ack and stable facts
  /// remain the gates that can start presentation and dwell respectively.
  void handleNavigationCurrentChanged(String? footprintId) {
    if (_disposed) return;
    playbackController.handleNavigationCurrentChanged(footprintId);
  }

  void handleMapReady() {
    if (_disposed || !_isMounted() || !_isMapReady()) return;
    final pipeline = _pipeline;
    if (pipeline == null || !pipeline.intent.isAutomatic) return;
    if (!_pipelineStillCurrent(pipeline) ||
        pipeline.disposition !=
            FootprintMapPlaybackCameraDisposition.waitingForMap) {
      return;
    }
    _selectAndAcknowledge(pipeline.intent, existingPipeline: pipeline);
  }

  void handleCameraStable(FootprintMapCameraStableFact? fact) {
    if (_disposed || fact == null) return;
    final pipeline = _pipeline;
    if (pipeline == null ||
        !pipeline.intent.isAutomatic ||
        !_pipelineStillCurrent(pipeline) ||
        fact.cause != FootprintMapSelectionCause.playback ||
        fact.requestToken != pipeline.navigationToken ||
        fact.footprintId != pipeline.intent.footprintId ||
        fact.navigationGeneration != pipeline.navigationGeneration) {
      return;
    }
    final snapshotIndex = pipeline.intent.expectedSnapshotIndex;
    if (snapshotIndex == null) return;
    playbackController.handlePresentationStable(
      TravelPlaybackPresentationStable(
        requestToken: pipeline.intent.requestToken,
        playbackGeneration: pipeline.intent.playbackGeneration,
        footprintId: fact.footprintId,
        snapshotIndex: snapshotIndex,
        navigationGeneration: fact.navigationGeneration,
        kind: _playbackStableKind(fact.kind),
      ),
    );
    if (playbackController.state.status != TravelPlaybackStatus.preparing) {
      _invalidatePipeline();
    }
  }

  void handleCameraFailure(FootprintMapCameraFailureFact? fact) {
    if (_disposed || fact == null) return;
    final pipeline = _pipeline;
    if (pipeline == null ||
        !pipeline.intent.isAutomatic ||
        !_pipelineStillCurrent(pipeline) ||
        fact.cause != FootprintMapSelectionCause.playback ||
        fact.requestToken != pipeline.navigationToken ||
        fact.footprintId != pipeline.intent.footprintId ||
        fact.navigationGeneration != pipeline.navigationGeneration) {
      return;
    }
    final snapshotIndex = pipeline.intent.expectedSnapshotIndex;
    if (snapshotIndex == null) return;
    playbackController.handleCameraFailure(
      TravelPlaybackCameraFailure(
        requestToken: pipeline.intent.requestToken,
        playbackGeneration: pipeline.intent.playbackGeneration,
        footprintId: fact.footprintId,
        snapshotIndex: snapshotIndex,
        reason: _playbackFailureReason(fact.reason),
      ),
    );
    if (playbackController.state.status != TravelPlaybackStatus.preparing) {
      _invalidatePipeline();
    }
  }

  /// Pauses Playback synchronously before Navigation invalidates old camera
  /// work. Map tools may safely perform their user camera move after return.
  void handleUserMapInteraction() {
    if (_disposed) return;
    playbackController.handleUserMapInteraction();
    navigationController.userGestureStarted();
  }

  void handleMarkerSelectionRequested(String footprintId) {
    if (_disposed) return;
    if (!_hasPlaybackSession) {
      navigationController.selectMarker(footprintId);
      return;
    }
    playbackController.handleMarkerSelectionRequested(
      footprintId: footprintId,
      classification: _classifyMarker(footprintId),
    );
  }

  void handleManualStep(TravelPlaybackStepDirection direction) {
    if (_disposed) return;
    if (_hasPlaybackSession) {
      playbackController.manualStep(direction);
      return;
    }
    if (direction == TravelPlaybackStepDirection.previous) {
      navigationController.selectPrevious();
    } else {
      navigationController.selectNext();
    }
  }

  void handleCardCloseRequested() {
    if (_disposed) return;
    if (_hasPlaybackSession) {
      if (playbackController.state.status == TravelPlaybackStatus.completed) {
        _cancelPlaybackCamera();
        navigationController.closeSelection();
        return;
      }
      playbackController.handleCardCloseRequested();
    } else {
      navigationController.closeSelection();
    }
  }

  /// A user Return To Current request must supersede Playback before the
  /// manual Navigation camera is created. Playback's synchronous cancel effect
  /// therefore cannot cancel the new return-to-current target.
  bool handleReturnToCurrentRequested() {
    if (_disposed) return false;
    if (_isPlaybackActive) {
      playbackController.pause(TravelPlaybackPauseReason.manualNavigation);
    }
    return navigationController.returnToCurrentFootprint();
  }

  void handleExternalSelection(String? footprintId) {
    if (_disposed || footprintId == navigationController.currentFootprintId) {
      return;
    }
    if (_isPlaybackActive) {
      playbackController.pause(TravelPlaybackPauseReason.manualNavigation);
    }
    navigationController.selectExternal(footprintId);
  }

  void handleMapModeChanged(FootprintMapMode mode) {
    if (_disposed) return;
    final playbackMode = mode == FootprintMapMode.online
        ? TravelPlaybackMapMode.online
        : TravelPlaybackMapMode.preview;
    final playbackChanged = playbackController.state.mapMode != playbackMode;
    final navigationChanged = navigationController.state.mapMode != mode;
    if (!playbackChanged && !navigationChanged) return;
    if (playbackChanged) {
      playbackController.handleMapModeChanged(playbackMode);
    }
    if (navigationChanged) {
      navigationController.setMapMode(mode, restoreCurrentCamera: false);
    }
    _invalidatePipeline();
  }

  void handleReduceMotionChanged(bool reduceMotion) {
    if (_disposed) return;
    playbackController.handleReduceMotionChanged(reduceMotion);
    navigationController.setReduceMotion(reduceMotion);
  }

  void handleLifecycleChanged(FootprintMapLifecycle lifecycle) {
    if (_disposed) return;
    final playbackLifecycle = switch (lifecycle) {
      FootprintMapLifecycle.active => TravelPlaybackLifecycle.active,
      FootprintMapLifecycle.inactive => TravelPlaybackLifecycle.inactive,
      FootprintMapLifecycle.disposed => TravelPlaybackLifecycle.disposed,
    };
    if (lifecycle == FootprintMapLifecycle.active) {
      navigationController.setLifecycle(
        lifecycle,
        restoreCurrentCamera: false,
      );
      playbackController.handleLifecycleChanged(playbackLifecycle);
      return;
    }
    playbackController.handleLifecycleChanged(playbackLifecycle);
    navigationController.setLifecycle(
      lifecycle,
      restoreCurrentCamera: false,
    );
    _invalidatePipeline();
  }

  /// Reconciles the immutable Playback snapshot before Navigation consumes a
  /// repository refresh. This ordering prevents an old camera target from
  /// being recreated with stale coordinates.
  void updateData({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
  }) {
    if (_disposed) return;
    final nextFootprints = List<Footprint>.of(footprints);
    final nextTrips = List<Trip>.of(trips);
    final playbackTripId = playbackController.state.playbackTripId;
    var suppressCurrentCameraRefresh = false;

    if (playbackTripId != null) {
      final tripDeleted = !nextTrips.any((trip) => trip.id == playbackTripId);
      if (tripDeleted) {
        playbackController.handleTripDeleted(playbackTripId);
        suppressCurrentCameraRefresh = true;
      } else {
        final currentCoordinatesChanged = _currentCoordinatesChanged(
          nextFootprints,
        );
        final relationshipIndex = FootprintTripRelationshipIndex.build(
          footprints: nextFootprints,
          trips: nextTrips,
        );
        final matchingTrips = [
          for (final trip in nextTrips)
            if (trip.id == playbackTripId) trip,
        ];
        final tripIsValid = matchingTrips.length == 1 &&
            relationshipIndex.validTripsById.containsKey(playbackTripId);
        final stillPlayableIds = <String>{
          for (final id in playbackController.state.playableFootprintIds)
            if (_isStillPlayable(
              id,
              playbackTripId,
              relationshipIndex,
            ))
              id,
        };
        final snapshot = TravelPlaybackSnapshot(
          tripId: playbackTripId,
          orderedPlayableIds: playbackController.state.playableFootprintIds,
        );
        final reconcileCurrentId = _reconcileCurrentId();
        final result = _playbackService.reconcileSnapshot(
          snapshot: snapshot,
          validity: TravelPlaybackValidityFacts(
            stillPlayableIds: stillPlayableIds,
            tripIsValid: tripIsValid,
            currentCoordinatesChanged: currentCoordinatesChanged,
          ),
          navigationCurrentId: reconcileCurrentId,
          pendingNextIndex: playbackController.state.pendingNextIndex,
          resumeIndex: playbackController.state.resumeIndex,
        );
        playbackController.reconcile(result);
        suppressCurrentCameraRefresh = currentCoordinatesChanged ||
            result.currentWasRemoved ||
            result.pendingTargetWasRemoved ||
            !tripIsValid;
      }
    }

    _footprints = nextFootprints;
    _trips = nextTrips;
    navigationController.updateData(
      footprints: nextFootprints,
      trips: nextTrips,
      refreshCurrentCamera: !suppressCurrentCameraRefresh,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _invalidatePipeline();
  }

  void _requestSelection(TravelPlaybackSelectionIntent intent) {
    _invalidatePipeline();
    final pipeline = _MapPlaybackPipeline(intent);
    _pipeline = pipeline;
    _selectAndAcknowledge(intent, existingPipeline: pipeline);
  }

  void _selectAndAcknowledge(
    TravelPlaybackSelectionIntent intent, {
    required _MapPlaybackPipeline existingPipeline,
  }) {
    if (_disposed || !identical(_pipeline, existingPipeline)) return;
    final token = FootprintMapRequestToken(intent.requestToken);
    _selectionInvocationCount++;
    final ack = navigationController.selectForPlayback(
      footprintId: intent.footprintId,
      expectedTripId: intent.expectedTripId,
      requestToken: token,
      isMapReady: _isMapReady(),
      cameraCause: _navigationSelectionCause(intent.cause),
    );
    if (_disposed || !identical(_pipeline, existingPipeline)) return;
    _selectionAckCount++;
    if (ack is FootprintMapPlaybackSelectionRejected) {
      playbackController.handleSelectionAck(
        TravelPlaybackSelectionRejected(
          requestToken: intent.requestToken,
          playbackGeneration: intent.playbackGeneration,
          reason: _playbackRejectionReason(ack.reason),
        ),
      );
      _invalidatePipeline();
      return;
    }

    final accepted = ack as FootprintMapPlaybackSelectionAccepted;
    existingPipeline
      ..navigationToken = accepted.requestToken
      ..navigationGeneration = accepted.navigationGeneration
      ..disposition = accepted.cameraDisposition;
    playbackController.handleSelectionAck(
      TravelPlaybackSelectionAccepted(
        requestToken: intent.requestToken,
        playbackGeneration: intent.playbackGeneration,
        currentFootprintId: accepted.currentFootprintId,
        navigationScopeTripId: accepted.navigationScopeTripId,
        navigationGeneration: accepted.navigationGeneration,
        presentationDisposition:
            _playbackPresentationDisposition(accepted.cameraDisposition),
      ),
    );

    if (!intent.isAutomatic) {
      _pipeline = null;
    } else if (accepted.cameraDisposition ==
        FootprintMapPlaybackCameraDisposition.previewFrameRequired) {
      _schedulePreviewStable(existingPipeline);
    }
  }

  void _schedulePreviewStable(_MapPlaybackPipeline pipeline) {
    final callbackGeneration = ++_previewCallbackGeneration;
    _schedulePostFrame((_) {
      if (_disposed ||
          !_isMounted() ||
          callbackGeneration != _previewCallbackGeneration ||
          !identical(_pipeline, pipeline) ||
          !_pipelineStillCurrent(pipeline) ||
          navigationController.state.mapMode != FootprintMapMode.preview ||
          navigationController.currentFootprintId !=
              pipeline.intent.footprintId) {
        return;
      }
      final snapshotIndex = pipeline.intent.expectedSnapshotIndex;
      if (snapshotIndex == null) return;
      playbackController.handlePresentationStable(
        TravelPlaybackPresentationStable(
          requestToken: pipeline.intent.requestToken,
          playbackGeneration: pipeline.intent.playbackGeneration,
          footprintId: pipeline.intent.footprintId,
          snapshotIndex: snapshotIndex,
          navigationGeneration: pipeline.navigationGeneration,
          kind: TravelPlaybackPresentationStableKind.previewFrame,
        ),
      );
      if (playbackController.state.status != TravelPlaybackStatus.preparing) {
        _invalidatePipeline();
      }
    });
  }

  void _cancelPlaybackCamera() {
    final token = _pipeline?.navigationToken;
    if (token != null) {
      navigationController.cancelAutomaticCamera(requestToken: token);
    }
    _invalidatePipeline();
  }

  void _invalidatePipeline() {
    _pipeline = null;
    _previewCallbackGeneration++;
  }

  bool _pipelineStillCurrent(_MapPlaybackPipeline pipeline) {
    final state = playbackController.state;
    return state.status == TravelPlaybackStatus.preparing &&
        state.generation == pipeline.intent.playbackGeneration &&
        state.playbackTripId == pipeline.intent.expectedTripId &&
        state.pendingNextIndex == pipeline.intent.expectedSnapshotIndex;
  }

  bool get _hasPlaybackSession {
    final state = playbackController.state;
    return !state.isDisposed && state.playbackTripId != null;
  }

  bool get _isPlaybackActive {
    final status = playbackController.state.status;
    return status == TravelPlaybackStatus.preparing ||
        status == TravelPlaybackStatus.playing;
  }

  TravelPlaybackMarkerClassification _classifyMarker(String footprintId) {
    final state = playbackController.state;
    if (state.playableFootprintIds.contains(footprintId)) {
      return TravelPlaybackMarkerClassification.inSnapshot;
    }
    final tripId = state.playbackTripId;
    final relationships = FootprintTripRelationshipIndex.build(
      footprints: _footprints,
      trips: _trips,
    );
    if (tripId != null &&
        relationships.validTripIdByFootprintId[footprintId] == tripId) {
      return TravelPlaybackMarkerClassification.sameTripExcluded;
    }
    if (relationships.uniqueFootprintsById.containsKey(footprintId)) {
      return TravelPlaybackMarkerClassification.outsidePlaybackTrip;
    }
    return TravelPlaybackMarkerClassification.invalid;
  }

  bool _currentCoordinatesChanged(List<Footprint> nextFootprints) {
    final currentId = navigationController.currentFootprintId;
    if (currentId == null) return false;
    final previous = _footprintById(_footprints, currentId);
    final next = _footprintById(nextFootprints, currentId);
    return previous != null &&
        next != null &&
        (previous.lat != next.lat || previous.lng != next.lng);
  }

  String? _reconcileCurrentId() {
    final state = playbackController.state;
    if (state.status == TravelPlaybackStatus.preparing &&
        state.pendingNextIndex != null &&
        state.resumeIndex != null &&
        state.resumeIndex! >= 0 &&
        state.resumeIndex! < state.playableFootprintIds.length) {
      // Navigation accepts a pending target before it is presented. During
      // reconcile the last stable resume anchor remains the Playback current;
      // this distinction lets deletion of the pending target retarget instead
      // of being misclassified as deletion of the presented current.
      return state.playableFootprintIds[state.resumeIndex!];
    }
    return navigationController.currentFootprintId;
  }

  bool _isStillPlayable(
    String footprintId,
    String tripId,
    FootprintTripRelationshipIndex relationships,
  ) {
    final footprint = relationships.uniqueFootprintsById[footprintId];
    if (footprint == null ||
        relationships.validTripIdByFootprintId[footprintId] != tripId ||
        !hasValidFootprintLocation(footprint)) {
      return false;
    }
    return footprint.visitTime.precision != TimePrecision.year &&
        footprint.visitTime.precision != TimePrecision.yearMonth &&
        footprint.visitTime.precision != TimePrecision.unknown;
  }

  TravelPlaybackSnapshotFailure _snapshotFailureForUnpreparedTrip(
    String requestedTripId,
  ) {
    final matches = [
      for (final trip in _trips)
        if (trip.id == requestedTripId) trip,
    ];
    if (matches.isEmpty) return TravelPlaybackSnapshotFailure.tripNotFound;
    if (matches.length > 1) return TravelPlaybackSnapshotFailure.ambiguousTrip;
    final relationships = FootprintTripRelationshipIndex.build(
      footprints: _footprints,
      trips: _trips,
    );
    if (!relationships.validTripsById.containsKey(requestedTripId)) {
      return TravelPlaybackSnapshotFailure.invalidTripRelationship;
    }
    return TravelPlaybackSnapshotFailure.invalidRequestedScope;
  }

  Footprint? _footprintById(List<Footprint> values, String id) {
    for (final footprint in values) {
      if (footprint.id == id) return footprint;
    }
    return null;
  }

  TravelPlaybackPresentationDisposition _playbackPresentationDisposition(
    FootprintMapPlaybackCameraDisposition disposition,
  ) {
    return switch (disposition) {
      FootprintMapPlaybackCameraDisposition.waitingForMap =>
        TravelPlaybackPresentationDisposition.waitingForMap,
      FootprintMapPlaybackCameraDisposition.cameraPending =>
        TravelPlaybackPresentationDisposition.cameraPending,
      FootprintMapPlaybackCameraDisposition.previewFrameRequired =>
        TravelPlaybackPresentationDisposition.previewFrameRequired,
    };
  }

  FootprintMapSelectionCause _navigationSelectionCause(
    TravelPlaybackSelectionCause cause,
  ) {
    return switch (cause) {
      TravelPlaybackSelectionCause.manualPrevious =>
        FootprintMapSelectionCause.previous,
      TravelPlaybackSelectionCause.manualNext =>
        FootprintMapSelectionCause.next,
      TravelPlaybackSelectionCause.markerSelection =>
        FootprintMapSelectionCause.marker,
      _ => FootprintMapSelectionCause.playback,
    };
  }

  TravelPlaybackSelectionRejectionReason _playbackRejectionReason(
    FootprintMapPlaybackSelectionRejectionReason reason,
  ) {
    return switch (reason) {
      FootprintMapPlaybackSelectionRejectionReason.invalidTripScope ||
      FootprintMapPlaybackSelectionRejectionReason.outsideScope =>
        TravelPlaybackSelectionRejectionReason.outsideScope,
      FootprintMapPlaybackSelectionRejectionReason.footprintUnavailable =>
        TravelPlaybackSelectionRejectionReason.notFound,
      FootprintMapPlaybackSelectionRejectionReason.invalidCoordinate =>
        TravelPlaybackSelectionRejectionReason.invalidCoordinate,
      FootprintMapPlaybackSelectionRejectionReason.relationshipInvalid =>
        TravelPlaybackSelectionRejectionReason.invalidRelationship,
      FootprintMapPlaybackSelectionRejectionReason.disposed =>
        TravelPlaybackSelectionRejectionReason.navigationUnavailable,
      FootprintMapPlaybackSelectionRejectionReason.requestSuperseded =>
        TravelPlaybackSelectionRejectionReason.stale,
    };
  }

  TravelPlaybackPresentationStableKind _playbackStableKind(
    FootprintMapCameraStableKind kind,
  ) {
    return switch (kind) {
      FootprintMapCameraStableKind.cameraAnimated =>
        TravelPlaybackPresentationStableKind.cameraAnimated,
      FootprintMapCameraStableKind.alreadyInsideSafeViewport =>
        TravelPlaybackPresentationStableKind.alreadyInsideSafeViewport,
      FootprintMapCameraStableKind.immediateMove =>
        TravelPlaybackPresentationStableKind.immediateMove,
    };
  }

  TravelPlaybackCameraFailureReason _playbackFailureReason(
    FootprintMapCameraFailureReason reason,
  ) {
    return switch (reason) {
      FootprintMapCameraFailureReason.moveRejected =>
        TravelPlaybackCameraFailureReason.moveRejected,
      FootprintMapCameraFailureReason.animationProducedNoAcceptedMove =>
        TravelPlaybackCameraFailureReason.animationProducedNoAcceptedMove,
      FootprintMapCameraFailureReason.targetUnavailable =>
        TravelPlaybackCameraFailureReason.targetUnavailable,
      FootprintMapCameraFailureReason.mapUnavailable =>
        TravelPlaybackCameraFailureReason.mapUnavailable,
      FootprintMapCameraFailureReason.unknown =>
        TravelPlaybackCameraFailureReason.unknown,
    };
  }
}

class _MapPlaybackPipeline {
  _MapPlaybackPipeline(this.intent);

  final TravelPlaybackSelectionIntent intent;
  FootprintMapRequestToken? navigationToken;
  int? navigationGeneration;
  FootprintMapPlaybackCameraDisposition? disposition;
}
