import 'dart:async';

import '../../../../core/services/footprint_navigation_models.dart';
import '../../../../core/services/footprint_navigation_service.dart';
import '../../../../core/services/footprint_route_service.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/trip.dart';
import '../models/map_playback_protocol.dart';

export '../models/map_playback_protocol.dart';

enum FootprintMapCameraPhase {
  idle,
  coalescing,
  animating,
  gestureOverride,
  suspended,
  notApplicable,
}

enum FootprintMapMode { online, preview }

enum FootprintMapLifecycle { active, inactive, disposed }

class FootprintMapCameraTarget {
  const FootprintMapCameraTarget({
    required this.footprintId,
    required this.lat,
    required this.lng,
    required this.generation,
    required this.targetZoom,
    required this.cause,
    required this.navigationGeneration,
    this.requestToken,
  });

  final String footprintId;
  final double lat;
  final double lng;
  final int generation;
  final double targetZoom;
  final FootprintMapSelectionCause cause;
  final int navigationGeneration;
  final FootprintMapRequestToken? requestToken;
}

class FootprintMapNavigationState {
  const FootprintMapNavigationState({
    required this.navigationResult,
    required this.navigationGeneration,
    required this.cameraPhase,
    required this.cameraGeneration,
    required this.pendingLatestTarget,
    required this.readyCameraTarget,
    required this.executingCameraTarget,
    required this.userGestureOverride,
    required this.reduceMotion,
    required this.mapMode,
    required this.lifecycle,
    required this.isCurrentFootprintOutsideSafeViewport,
  });

  final FootprintNavigationResult navigationResult;
  final int navigationGeneration;
  final FootprintMapCameraPhase cameraPhase;
  final int cameraGeneration;
  final FootprintMapCameraTarget? pendingLatestTarget;
  final FootprintMapCameraTarget? readyCameraTarget;
  final FootprintMapCameraTarget? executingCameraTarget;
  final bool userGestureOverride;
  final bool reduceMotion;
  final FootprintMapMode mapMode;
  final FootprintMapLifecycle lifecycle;
  final bool isCurrentFootprintOutsideSafeViewport;

  String? get currentFootprintId => navigationResult.currentFootprintId;

  FootprintMapNavigationState copyWith({
    FootprintNavigationResult? navigationResult,
    int? navigationGeneration,
    FootprintMapCameraPhase? cameraPhase,
    int? cameraGeneration,
    Object? pendingLatestTarget = _unchanged,
    Object? readyCameraTarget = _unchanged,
    Object? executingCameraTarget = _unchanged,
    bool? userGestureOverride,
    bool? reduceMotion,
    FootprintMapMode? mapMode,
    FootprintMapLifecycle? lifecycle,
    bool? isCurrentFootprintOutsideSafeViewport,
  }) {
    return FootprintMapNavigationState(
      navigationResult: navigationResult ?? this.navigationResult,
      navigationGeneration: navigationGeneration ?? this.navigationGeneration,
      cameraPhase: cameraPhase ?? this.cameraPhase,
      cameraGeneration: cameraGeneration ?? this.cameraGeneration,
      pendingLatestTarget: identical(pendingLatestTarget, _unchanged)
          ? this.pendingLatestTarget
          : pendingLatestTarget as FootprintMapCameraTarget?,
      readyCameraTarget: identical(readyCameraTarget, _unchanged)
          ? this.readyCameraTarget
          : readyCameraTarget as FootprintMapCameraTarget?,
      executingCameraTarget: identical(executingCameraTarget, _unchanged)
          ? this.executingCameraTarget
          : executingCameraTarget as FootprintMapCameraTarget?,
      userGestureOverride: userGestureOverride ?? this.userGestureOverride,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      mapMode: mapMode ?? this.mapMode,
      lifecycle: lifecycle ?? this.lifecycle,
      isCurrentFootprintOutsideSafeViewport:
          isCurrentFootprintOutsideSafeViewport ??
              this.isCurrentFootprintOutsideSafeViewport,
    );
  }

  static const _unchanged = Object();
}

/// Coordinates one in-memory map navigation session.
///
/// Footprint identity is never stored separately: [currentFootprintId] is
/// always derived from the approved Data Logic result.
class FootprintMapNavigationController {
  FootprintMapNavigationController({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    String? selectedFootprintId,
    String? explicitTripId,
    FootprintMapMode mapMode = FootprintMapMode.online,
    bool reduceMotion = false,
    FootprintNavigationService navigationService =
        const FootprintNavigationService(),
    this.onStateChanged,
    this.onCurrentFootprintChanged,
  })  : _navigationService = navigationService,
        _footprints = List<Footprint>.of(footprints),
        _trips = List<Trip>.of(trips),
        _explicitTripId = explicitTripId {
    final result = _navigationService.startSession(
      footprints: _footprints,
      trips: _trips,
      selectedFootprintId: selectedFootprintId,
      explicitTripId: explicitTripId,
    );
    state = FootprintMapNavigationState(
      navigationResult: result,
      navigationGeneration: 0,
      cameraPhase: mapMode == FootprintMapMode.preview
          ? FootprintMapCameraPhase.notApplicable
          : FootprintMapCameraPhase.idle,
      cameraGeneration: 0,
      pendingLatestTarget: null,
      readyCameraTarget: null,
      executingCameraTarget: null,
      userGestureOverride: false,
      reduceMotion: reduceMotion,
      mapMode: mapMode,
      lifecycle: FootprintMapLifecycle.active,
      isCurrentFootprintOutsideSafeViewport: false,
    );
  }

  static const cameraCoalescingDuration = Duration(milliseconds: 100);
  static const cameraAnimationDuration = Duration(milliseconds: 300);
  static const cameraFocusZoom = 14.0;
  static const markerSelectionDuration = Duration(milliseconds: 160);
  static const semanticsDebounceDuration = Duration(milliseconds: 180);

  final FootprintNavigationService _navigationService;
  final VoidCallback? onStateChanged;
  final void Function(String? footprintId)? onCurrentFootprintChanged;

  late FootprintMapNavigationState state;
  List<Footprint> _footprints;
  List<Trip> _trips;
  String? _explicitTripId;
  Timer? _cameraCoalescingTimer;
  FootprintMapRequestToken? _latestPlaybackRequestToken;
  final Set<FootprintMapRequestToken> _supersededPlaybackRequestTokens = {};
  bool _disposed = false;

  String? get currentFootprintId => state.navigationResult.currentFootprintId;

  /// Establishes the exact explicit Trip scope required by Playback before a
  /// snapshot is built. An invalid request leaves the existing scope intact;
  /// it never falls back to Global or an inferred Trip.
  FootprintMapPlaybackScopePreparationResult
      prepareExplicitTripScopeForPlayback(String requestedTripId) {
    if (_disposed) {
      return const FootprintMapPlaybackScopePreparationRejected(
        reason: FootprintMapPlaybackScopePreparationRejectionReason.disposed,
      );
    }
    final result = _navigationService.startSession(
      footprints: _footprints,
      trips: _trips,
      selectedFootprintId: currentFootprintId,
      explicitTripId: requestedTripId,
    );
    final scope = result.scope;
    if (scope.kind != FootprintNavigationScopeKind.trip ||
        scope.origin != FootprintNavigationScopeOrigin.explicitTrip ||
        scope.tripId != requestedTripId) {
      return const FootprintMapPlaybackScopePreparationRejected(
        reason: FootprintMapPlaybackScopePreparationRejectionReason
            .invalidRequestedTrip,
      );
    }

    _explicitTripId = requestedTripId;
    _replaceNavigationResult(result);
    _cancelCamera(phase: _restingCameraPhase());
    return FootprintMapPlaybackScopePreparationAccepted(
      navigationScope: state.navigationResult.scope,
      currentFootprintId: currentFootprintId,
      navigationGeneration: state.navigationGeneration,
      cameraGeneration: state.cameraGeneration,
    );
  }

  bool selectMarker(String footprintId) {
    if (_disposed || footprintId == currentFootprintId) return false;
    final result = _navigationService.resolveScopeForDirectSelection(
      currentScope: state.navigationResult.scope,
      footprints: _footprints,
      trips: _trips,
      selectedFootprintId: footprintId,
      currentFootprintId: currentFootprintId,
      explicitTripId: _explicitTripId,
    );
    if (result.directSelectionRejectionReason != null ||
        result.currentFootprintId != footprintId) {
      _replaceNavigationResult(result);
      return false;
    }
    _replaceNavigationResult(result);
    _scheduleCurrentCamera(FootprintMapSelectionCause.marker);
    return true;
  }

  /// Selects one Footprint inside the already-established explicit Trip scope.
  ///
  /// [isMapReady] is an observation supplied by the page; it is intentionally
  /// not stored as a second map-ready state inside Navigation.
  FootprintMapPlaybackSelectionAck selectForPlayback({
    required String footprintId,
    required String expectedTripId,
    required FootprintMapRequestToken requestToken,
    required bool isMapReady,
    FootprintMapSelectionCause cameraCause =
        FootprintMapSelectionCause.playback,
  }) {
    assert(
      cameraCause == FootprintMapSelectionCause.playback ||
          cameraCause == FootprintMapSelectionCause.marker ||
          cameraCause == FootprintMapSelectionCause.previous ||
          cameraCause == FootprintMapSelectionCause.next,
    );
    if (_disposed) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.disposed,
      );
    }
    if (_supersededPlaybackRequestTokens.contains(requestToken)) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.requestSuperseded,
      );
    }
    if (!_claimPlaybackRequest(requestToken)) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.requestSuperseded,
      );
    }

    final scope = state.navigationResult.scope;
    final relationshipIndex = FootprintTripRelationshipIndex.build(
      footprints: _footprints,
      trips: _trips,
    );
    if (scope.origin != FootprintNavigationScopeOrigin.explicitTrip ||
        scope.kind != FootprintNavigationScopeKind.trip ||
        scope.tripId != expectedTripId ||
        _explicitTripId != expectedTripId ||
        !relationshipIndex.validTripsById.containsKey(expectedTripId)) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.invalidTripScope,
      );
    }
    if (relationshipIndex.invalidFootprintIds.contains(footprintId)) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason:
            FootprintMapPlaybackSelectionRejectionReason.relationshipInvalid,
      );
    }
    final footprint = relationshipIndex.uniqueFootprintsById[footprintId];
    if (footprint == null) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason:
            FootprintMapPlaybackSelectionRejectionReason.footprintUnavailable,
      );
    }
    final relationshipTripId =
        relationshipIndex.validTripIdByFootprintId[footprintId];
    if (relationshipTripId == null) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason:
            FootprintMapPlaybackSelectionRejectionReason.relationshipInvalid,
      );
    }
    if (relationshipTripId != expectedTripId) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.outsideScope,
      );
    }
    if (!hasValidFootprintLocation(footprint)) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: FootprintMapPlaybackSelectionRejectionReason.invalidCoordinate,
      );
    }

    final result = _navigationService.rebuildInScope(
      scope: scope,
      footprints: _footprints,
      trips: _trips,
      currentFootprintId: footprintId,
    );
    if (result.currentFootprintId != footprintId) {
      return FootprintMapPlaybackSelectionRejected(
        requestToken: requestToken,
        reason: _playbackRejectionFor(result),
      );
    }
    _replaceNavigationResult(result);
    _scheduleCurrentCamera(
      cameraCause,
      requestToken: requestToken,
    );

    final preview = state.mapMode == FootprintMapMode.preview;
    return FootprintMapPlaybackSelectionAccepted(
      requestToken: requestToken,
      currentFootprintId: footprintId,
      navigationScope: state.navigationResult.scope,
      navigationGeneration: state.navigationGeneration,
      cameraDisposition: preview
          ? FootprintMapPlaybackCameraDisposition.previewFrameRequired
          : isMapReady && state.lifecycle == FootprintMapLifecycle.active
              ? FootprintMapPlaybackCameraDisposition.cameraPending
              : FootprintMapPlaybackCameraDisposition.waitingForMap,
      cameraGeneration: preview ? null : state.cameraGeneration,
    );
  }

  bool selectPrevious() {
    final targetId = state.navigationResult.previousFootprintId;
    return _selectAdjacent(
      targetId,
      FootprintMapSelectionCause.previous,
    );
  }

  bool selectNext() {
    final targetId = state.navigationResult.nextFootprintId;
    return _selectAdjacent(targetId, FootprintMapSelectionCause.next);
  }

  bool _selectAdjacent(
    String? targetId,
    FootprintMapSelectionCause cause,
  ) {
    if (_disposed || targetId == null) return false;
    final result = _navigationService.rebuildInScope(
      scope: state.navigationResult.scope,
      footprints: _footprints,
      trips: _trips,
      currentFootprintId: targetId,
    );
    if (result.currentFootprintId != targetId) return false;
    _replaceNavigationResult(result);
    _scheduleCurrentCamera(cause);
    return true;
  }

  void selectExternal(String? footprintId) {
    if (_disposed || footprintId == currentFootprintId) return;
    final previousId = currentFootprintId;
    final result = _navigationService.startSession(
      footprints: _footprints,
      trips: _trips,
      selectedFootprintId: footprintId,
      explicitTripId: _explicitTripId,
    );
    _replaceNavigationResult(result);
    if (footprintId != null &&
        previousId == null &&
        result.currentFootprintId == null) {
      onCurrentFootprintChanged?.call(null);
    }
    if (result.currentFootprintId != null) {
      _scheduleCurrentCamera(FootprintMapSelectionCause.external);
    } else {
      _cancelCamera(
        phase: state.mapMode == FootprintMapMode.preview
            ? FootprintMapCameraPhase.notApplicable
            : FootprintMapCameraPhase.idle,
      );
    }
  }

  void updateData({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    bool refreshCurrentCamera = true,
  }) {
    if (_disposed) return;
    final previousId = currentFootprintId;
    final previousFootprint = _footprintById(previousId);
    _footprints = List<Footprint>.of(footprints);
    _trips = List<Trip>.of(trips);
    final result = _navigationService.reconcileAfterRefresh(
      existingScope: state.navigationResult.scope,
      footprints: _footprints,
      trips: _trips,
      currentFootprintId: currentFootprintId,
      explicitTripId: _explicitTripId,
    );
    _replaceNavigationResult(result);
    if (previousId != null && result.currentFootprintId == null) {
      _cancelCamera(
        phase: state.mapMode == FootprintMapMode.preview
            ? FootprintMapCameraPhase.notApplicable
            : FootprintMapCameraPhase.idle,
      );
      return;
    }
    final currentFootprint = _footprintById(result.currentFootprintId);
    if (previousId == result.currentFootprintId &&
        previousFootprint != null &&
        currentFootprint != null &&
        (previousFootprint.lat != currentFootprint.lat ||
            previousFootprint.lng != currentFootprint.lng)) {
      if (refreshCurrentCamera) {
        _refreshCurrentCameraTarget();
      } else {
        _cancelCamera(phase: _restingCameraPhase());
      }
    }
  }

  void closeSelection() {
    if (_disposed || currentFootprintId == null) return;
    final scope = state.navigationResult.scope;
    final result = scope.origin == FootprintNavigationScopeOrigin.explicitTrip
        ? _navigationService.rebuildInScope(
            scope: scope,
            footprints: _footprints,
            trips: _trips,
          )
        : _navigationService.startSession(
            footprints: _footprints,
            trips: _trips,
            explicitTripId: _explicitTripId,
          );
    _replaceNavigationResult(result);
    _cancelCamera(
      phase: state.mapMode == FootprintMapMode.preview
          ? FootprintMapCameraPhase.notApplicable
          : FootprintMapCameraPhase.idle,
    );
  }

  bool returnToCurrentFootprint() {
    if (_disposed || currentFootprintId == null) return false;
    _scheduleCurrentCamera(FootprintMapSelectionCause.returnToCurrent);
    return true;
  }

  FootprintMapAutomaticCameraCancelResult cancelAutomaticCamera({
    required FootprintMapRequestToken requestToken,
  }) {
    if (_disposed) return FootprintMapAutomaticCameraCancelResult.disposed;
    final target = _activeCameraTarget;
    if (target == null ||
        target.cause != FootprintMapSelectionCause.playback ||
        target.requestToken != requestToken) {
      return FootprintMapAutomaticCameraCancelResult.noMatchingTarget;
    }
    _supersededPlaybackRequestTokens.add(requestToken);
    if (_latestPlaybackRequestToken == requestToken) {
      _latestPlaybackRequestToken = null;
    }
    _cancelCamera(phase: _restingCameraPhase());
    return FootprintMapAutomaticCameraCancelResult.cancelled;
  }

  FootprintMapExitExplicitTripScopeResult exitExplicitTripScopeToGlobal({
    required String expectedTripId,
    bool focusCurrentCamera = false,
  }) {
    if (_disposed) {
      return const FootprintMapExitExplicitTripScopeRejected(
        reason: FootprintMapExitExplicitTripScopeRejectionReason.disposed,
      );
    }
    final scope = state.navigationResult.scope;
    if (scope.origin != FootprintNavigationScopeOrigin.explicitTrip ||
        scope.kind != FootprintNavigationScopeKind.trip) {
      return const FootprintMapExitExplicitTripScopeRejected(
        reason: FootprintMapExitExplicitTripScopeRejectionReason
            .notInExplicitTripScope,
      );
    }
    if (scope.tripId != expectedTripId) {
      return const FootprintMapExitExplicitTripScopeRejected(
        reason: FootprintMapExitExplicitTripScopeRejectionReason
            .unexpectedTripScope,
      );
    }

    _explicitTripId = null;
    final result = _navigationService.rebuildInScope(
      scope: FootprintNavigationScope.global(),
      footprints: _footprints,
      trips: _trips,
      currentFootprintId: currentFootprintId,
    );
    _replaceNavigationResult(result);
    if (focusCurrentCamera && result.currentFootprintId != null) {
      _scheduleCurrentCamera(FootprintMapSelectionCause.returnToCurrent);
    } else {
      _cancelCamera(phase: _restingCameraPhase());
    }
    return FootprintMapExitExplicitTripScopeAccepted(
      navigationScope: state.navigationResult.scope,
      currentFootprintId: state.navigationResult.currentFootprintId,
      navigationGeneration: state.navigationGeneration,
      cameraGeneration: state.cameraGeneration,
    );
  }

  void userGestureStarted() {
    if (_disposed ||
        state.mapMode == FootprintMapMode.preview ||
        state.lifecycle != FootprintMapLifecycle.active) {
      return;
    }
    _cancelCamera(
      phase: FootprintMapCameraPhase.gestureOverride,
      userGestureOverride: true,
    );
  }

  void setCurrentOutsideSafeViewport(bool outside) {
    if (_disposed || state.isCurrentFootprintOutsideSafeViewport == outside) {
      return;
    }
    state = state.copyWith(
      isCurrentFootprintOutsideSafeViewport: outside,
    );
    _notify();
  }

  void setReduceMotion(bool reduceMotion) {
    if (_disposed || state.reduceMotion == reduceMotion) return;
    final activeTarget = _activeCameraTarget;
    final hadCameraWork = state.pendingLatestTarget != null ||
        state.readyCameraTarget != null ||
        state.executingCameraTarget != null;
    state = state.copyWith(reduceMotion: reduceMotion);
    if (reduceMotion &&
        hadCameraWork &&
        currentFootprintId != null &&
        state.mapMode == FootprintMapMode.online &&
        state.lifecycle == FootprintMapLifecycle.active) {
      _cameraCoalescingTimer?.cancel();
      final target = _targetForCurrent(
        state.cameraGeneration + 1,
        activeTarget?.cause ?? FootprintMapSelectionCause.returnToCurrent,
        requestToken: activeTarget?.requestToken,
        navigationGeneration: activeTarget?.navigationGeneration,
      );
      state = state.copyWith(
        cameraGeneration: state.cameraGeneration + 1,
        cameraPhase: target == null
            ? FootprintMapCameraPhase.idle
            : FootprintMapCameraPhase.animating,
        pendingLatestTarget: null,
        readyCameraTarget: target,
        executingCameraTarget: null,
        userGestureOverride: false,
      );
    }
    _notify();
  }

  void setMapMode(
    FootprintMapMode mode, {
    bool restoreCurrentCamera = true,
  }) {
    if (_disposed || state.mapMode == mode) return;
    _supersedeLatestPlaybackRequest();
    _cameraCoalescingTimer?.cancel();
    state = state.copyWith(
      mapMode: mode,
      cameraGeneration: state.cameraGeneration + 1,
      cameraPhase: mode == FootprintMapMode.preview
          ? FootprintMapCameraPhase.notApplicable
          : FootprintMapCameraPhase.idle,
      pendingLatestTarget: null,
      readyCameraTarget: null,
      executingCameraTarget: null,
      userGestureOverride: false,
    );
    _notify();
    if (mode == FootprintMapMode.online &&
        restoreCurrentCamera &&
        state.lifecycle == FootprintMapLifecycle.active &&
        currentFootprintId != null) {
      _scheduleCurrentCamera(FootprintMapSelectionCause.returnToCurrent);
    }
  }

  void setLifecycle(
    FootprintMapLifecycle lifecycle, {
    bool restoreCurrentCamera = true,
  }) {
    if (_disposed || state.lifecycle == lifecycle) return;
    if (lifecycle == FootprintMapLifecycle.inactive) {
      _supersedeLatestPlaybackRequest();
      _cameraCoalescingTimer?.cancel();
      state = state.copyWith(
        lifecycle: lifecycle,
        cameraGeneration: state.cameraGeneration + 1,
        cameraPhase: FootprintMapCameraPhase.suspended,
        pendingLatestTarget: null,
        readyCameraTarget: null,
        executingCameraTarget: null,
      );
    } else if (lifecycle == FootprintMapLifecycle.active) {
      final shouldResumeLatest = state.mapMode == FootprintMapMode.online &&
          currentFootprintId != null;
      state = state.copyWith(
        lifecycle: lifecycle,
        cameraPhase: state.mapMode == FootprintMapMode.preview
            ? FootprintMapCameraPhase.notApplicable
            : FootprintMapCameraPhase.idle,
        pendingLatestTarget: null,
        readyCameraTarget: null,
        executingCameraTarget: null,
      );
      _notify();
      if (shouldResumeLatest && restoreCurrentCamera) {
        _scheduleCurrentCamera(FootprintMapSelectionCause.returnToCurrent);
      }
      return;
    }
    _notify();
  }

  bool beginCameraExecution(FootprintMapCameraTarget target) {
    final ready = state.readyCameraTarget;
    if (_disposed ||
        state.lifecycle != FootprintMapLifecycle.active ||
        state.mapMode != FootprintMapMode.online ||
        state.executingCameraTarget != null ||
        ready == null ||
        !_sameTarget(ready, target) ||
        target.generation != state.cameraGeneration ||
        currentFootprintId != target.footprintId ||
        !_targetMatchesLatestCoordinates(target)) {
      return false;
    }
    state = state.copyWith(
      cameraPhase: FootprintMapCameraPhase.animating,
      readyCameraTarget: null,
      executingCameraTarget: target,
    );
    _notify();
    return true;
  }

  bool completeCamera({
    required int generation,
    required String footprintId,
    FootprintMapCameraStableKind kind =
        FootprintMapCameraStableKind.cameraAnimated,
  }) {
    return completeCameraWithFact(
          generation: generation,
          footprintId: footprintId,
          kind: kind,
        ) !=
        null;
  }

  FootprintMapCameraStableFact? completeCameraWithFact({
    required int generation,
    required String footprintId,
    required FootprintMapCameraStableKind kind,
  }) {
    final executing = state.executingCameraTarget;
    if (_disposed ||
        state.lifecycle != FootprintMapLifecycle.active ||
        state.mapMode != FootprintMapMode.online ||
        executing == null ||
        executing.generation != generation ||
        executing.footprintId != footprintId ||
        generation != state.cameraGeneration ||
        currentFootprintId != footprintId ||
        !_targetMatchesLatestCoordinates(executing)) {
      return null;
    }
    final fact = FootprintMapCameraStableFact(
      requestToken: executing.requestToken,
      footprintId: executing.footprintId,
      navigationGeneration: executing.navigationGeneration,
      cameraGeneration: executing.generation,
      cause: executing.cause,
      kind: kind,
    );
    state = state.copyWith(
      cameraPhase: FootprintMapCameraPhase.idle,
      readyCameraTarget: null,
      pendingLatestTarget: null,
      executingCameraTarget: null,
      isCurrentFootprintOutsideSafeViewport: false,
    );
    _notify();
    return fact;
  }

  bool failCameraExecution({
    required int generation,
    required String footprintId,
    FootprintMapCameraFailureReason reason =
        FootprintMapCameraFailureReason.unknown,
  }) {
    return failCameraExecutionWithFact(
          generation: generation,
          footprintId: footprintId,
          reason: reason,
        ) !=
        null;
  }

  FootprintMapCameraFailureFact? failCameraExecutionWithFact({
    required int generation,
    required String footprintId,
    required FootprintMapCameraFailureReason reason,
  }) {
    final target = _cameraTargetFor(generation, footprintId);
    if (_disposed ||
        state.mapMode != FootprintMapMode.online ||
        target == null ||
        generation != state.cameraGeneration) {
      return null;
    }
    _cameraCoalescingTimer?.cancel();
    final fact = FootprintMapCameraFailureFact(
      requestToken: target.requestToken,
      footprintId: target.footprintId,
      navigationGeneration: target.navigationGeneration,
      cameraGeneration: target.generation,
      cause: target.cause,
      reason: reason,
    );
    state = state.copyWith(
      cameraPhase: state.lifecycle == FootprintMapLifecycle.active
          ? FootprintMapCameraPhase.idle
          : FootprintMapCameraPhase.suspended,
      pendingLatestTarget: null,
      readyCameraTarget: null,
      executingCameraTarget: null,
    );
    _notify();
    return fact;
  }

  void _replaceNavigationResult(FootprintNavigationResult result) {
    final previousId = currentFootprintId;
    state = state.copyWith(
      navigationResult: result,
      navigationGeneration: state.navigationGeneration + 1,
    );
    if (result.currentFootprintId != previousId) {
      onCurrentFootprintChanged?.call(result.currentFootprintId);
    }
    _notify();
  }

  void _scheduleCurrentCamera(
    FootprintMapSelectionCause cause, {
    FootprintMapRequestToken? requestToken,
    int? navigationGeneration,
  }) {
    if (cause != FootprintMapSelectionCause.playback) {
      _supersedeLatestPlaybackRequest();
    }
    _cameraCoalescingTimer?.cancel();
    final generation = state.cameraGeneration + 1;
    if (state.mapMode == FootprintMapMode.preview) {
      state = state.copyWith(
        cameraGeneration: generation,
        cameraPhase: FootprintMapCameraPhase.notApplicable,
        pendingLatestTarget: null,
        readyCameraTarget: null,
        executingCameraTarget: null,
        userGestureOverride: false,
      );
      _notify();
      return;
    }
    final target = _targetForCurrent(
      generation,
      cause,
      requestToken: requestToken,
      navigationGeneration: navigationGeneration,
    );
    if (target == null) {
      _cancelCamera(phase: FootprintMapCameraPhase.idle);
      return;
    }
    if (state.lifecycle != FootprintMapLifecycle.active) {
      state = state.copyWith(
        cameraGeneration: generation,
        cameraPhase: FootprintMapCameraPhase.suspended,
        pendingLatestTarget: target,
        readyCameraTarget: null,
        executingCameraTarget: null,
        userGestureOverride: false,
      );
      _notify();
      return;
    }
    state = state.copyWith(
      cameraGeneration: generation,
      cameraPhase: FootprintMapCameraPhase.coalescing,
      pendingLatestTarget: target,
      readyCameraTarget: null,
      executingCameraTarget: null,
      userGestureOverride: false,
    );
    _notify();
    _startCameraCoalescing(target);
  }

  void _startCameraCoalescing(FootprintMapCameraTarget target) {
    final generation = target.generation;
    _cameraCoalescingTimer = Timer(cameraCoalescingDuration, () {
      if (_disposed ||
          state.mapMode != FootprintMapMode.online ||
          state.lifecycle != FootprintMapLifecycle.active ||
          state.pendingLatestTarget?.generation != generation ||
          currentFootprintId != target.footprintId ||
          !_targetMatchesLatestCoordinates(target)) {
        return;
      }
      state = state.copyWith(
        cameraPhase: FootprintMapCameraPhase.animating,
        pendingLatestTarget: null,
        readyCameraTarget: target,
        executingCameraTarget: null,
      );
      _notify();
    });
  }

  FootprintMapCameraTarget? _targetForCurrent(
    int generation,
    FootprintMapSelectionCause cause, {
    FootprintMapRequestToken? requestToken,
    int? navigationGeneration,
  }) {
    final id = currentFootprintId;
    if (id == null) return null;
    for (final footprint in _footprints) {
      if (footprint.id == id && hasValidFootprintLocation(footprint)) {
        return FootprintMapCameraTarget(
          footprintId: id,
          lat: footprint.lat,
          lng: footprint.lng,
          generation: generation,
          targetZoom: cameraFocusZoom,
          cause: cause,
          navigationGeneration:
              navigationGeneration ?? state.navigationGeneration,
          requestToken: requestToken,
        );
      }
    }
    return null;
  }

  Footprint? _footprintById(String? id) {
    if (id == null) return null;
    for (final footprint in _footprints) {
      if (footprint.id == id) return footprint;
    }
    return null;
  }

  bool _targetMatchesLatestCoordinates(FootprintMapCameraTarget target) {
    final footprint = _footprintById(target.footprintId);
    return footprint != null &&
        hasValidFootprintLocation(footprint) &&
        footprint.lat == target.lat &&
        footprint.lng == target.lng;
  }

  bool _sameTarget(
    FootprintMapCameraTarget first,
    FootprintMapCameraTarget second,
  ) {
    return first.footprintId == second.footprintId &&
        first.lat == second.lat &&
        first.lng == second.lng &&
        first.generation == second.generation &&
        first.targetZoom == second.targetZoom &&
        first.cause == second.cause &&
        first.navigationGeneration == second.navigationGeneration &&
        first.requestToken == second.requestToken;
  }

  void _refreshCurrentCameraTarget() {
    _cameraCoalescingTimer?.cancel();
    final activeTarget = _activeCameraTarget;
    final generation = state.cameraGeneration + 1;
    final target = _targetForCurrent(
      generation,
      activeTarget?.cause ?? FootprintMapSelectionCause.returnToCurrent,
      requestToken: activeTarget?.requestToken,
      navigationGeneration: activeTarget?.navigationGeneration,
    );
    if (state.mapMode == FootprintMapMode.preview || target == null) {
      state = state.copyWith(
        cameraGeneration: generation,
        cameraPhase: state.mapMode == FootprintMapMode.preview
            ? FootprintMapCameraPhase.notApplicable
            : FootprintMapCameraPhase.idle,
        pendingLatestTarget: null,
        readyCameraTarget: null,
        executingCameraTarget: null,
      );
      _notify();
      return;
    }
    if (state.userGestureOverride) {
      state = state.copyWith(
        cameraGeneration: generation,
        cameraPhase: FootprintMapCameraPhase.gestureOverride,
        pendingLatestTarget: null,
        readyCameraTarget: null,
        executingCameraTarget: null,
      );
      _notify();
      return;
    }
    if (state.lifecycle != FootprintMapLifecycle.active) {
      state = state.copyWith(
        cameraGeneration: generation,
        cameraPhase: FootprintMapCameraPhase.suspended,
        pendingLatestTarget: target,
        readyCameraTarget: null,
        executingCameraTarget: null,
      );
      _notify();
      return;
    }
    state = state.copyWith(
      cameraGeneration: generation,
      cameraPhase: FootprintMapCameraPhase.coalescing,
      pendingLatestTarget: target,
      readyCameraTarget: null,
      executingCameraTarget: null,
    );
    _notify();
    _startCameraCoalescing(target);
  }

  FootprintMapCameraTarget? get _activeCameraTarget {
    return state.executingCameraTarget ??
        state.readyCameraTarget ??
        state.pendingLatestTarget;
  }

  FootprintMapCameraTarget? _cameraTargetFor(
    int generation,
    String footprintId,
  ) {
    for (final target in [
      state.executingCameraTarget,
      state.readyCameraTarget,
      state.pendingLatestTarget,
    ]) {
      if (target?.generation == generation &&
          target?.footprintId == footprintId) {
        return target;
      }
    }
    return null;
  }

  FootprintMapCameraPhase _restingCameraPhase() {
    if (state.mapMode == FootprintMapMode.preview) {
      return FootprintMapCameraPhase.notApplicable;
    }
    if (state.lifecycle != FootprintMapLifecycle.active) {
      return FootprintMapCameraPhase.suspended;
    }
    if (state.userGestureOverride) {
      return FootprintMapCameraPhase.gestureOverride;
    }
    return FootprintMapCameraPhase.idle;
  }

  bool _claimPlaybackRequest(FootprintMapRequestToken requestToken) {
    final latest = _latestPlaybackRequestToken;
    if (latest == requestToken) return true;
    if (_supersededPlaybackRequestTokens.contains(requestToken)) return false;
    if (latest != null) {
      _supersededPlaybackRequestTokens.add(latest);
      final target = _activeCameraTarget;
      if (target?.cause == FootprintMapSelectionCause.playback &&
          target?.requestToken == latest) {
        _cancelCamera(phase: _restingCameraPhase());
      }
    }
    _latestPlaybackRequestToken = requestToken;
    return true;
  }

  void _supersedeLatestPlaybackRequest() {
    final latest = _latestPlaybackRequestToken;
    if (latest == null) return;
    _supersededPlaybackRequestTokens.add(latest);
    _latestPlaybackRequestToken = null;
  }

  FootprintMapPlaybackSelectionRejectionReason _playbackRejectionFor(
    FootprintNavigationResult result,
  ) {
    return switch (result.currentSelectionClearReason) {
      FootprintNavigationSelectionClearReason.notFound =>
        FootprintMapPlaybackSelectionRejectionReason.footprintUnavailable,
      FootprintNavigationSelectionClearReason.invalidCoordinate =>
        FootprintMapPlaybackSelectionRejectionReason.invalidCoordinate,
      FootprintNavigationSelectionClearReason.outsideScope =>
        FootprintMapPlaybackSelectionRejectionReason.outsideScope,
      FootprintNavigationSelectionClearReason.invalidIdentity ||
      null =>
        FootprintMapPlaybackSelectionRejectionReason.relationshipInvalid,
    };
  }

  void _cancelCamera({
    required FootprintMapCameraPhase phase,
    bool userGestureOverride = false,
  }) {
    _supersedeLatestPlaybackRequest();
    _cameraCoalescingTimer?.cancel();
    state = state.copyWith(
      cameraGeneration: state.cameraGeneration + 1,
      cameraPhase: phase,
      pendingLatestTarget: null,
      readyCameraTarget: null,
      executingCameraTarget: null,
      userGestureOverride: userGestureOverride,
    );
    _notify();
  }

  void _notify() {
    if (!_disposed) onStateChanged?.call();
  }

  void dispose() {
    if (_disposed) return;
    _supersedeLatestPlaybackRequest();
    _cameraCoalescingTimer?.cancel();
    state = state.copyWith(
      lifecycle: FootprintMapLifecycle.disposed,
      cameraGeneration: state.cameraGeneration + 1,
      cameraPhase: FootprintMapCameraPhase.suspended,
      pendingLatestTarget: null,
      readyCameraTarget: null,
      executingCameraTarget: null,
    );
    _disposed = true;
  }
}

typedef VoidCallback = void Function();
