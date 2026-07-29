import 'dart:async';

import '../../../../core/services/footprint_navigation_models.dart';
import '../../../../core/services/footprint_navigation_service.dart';
import '../../../../core/services/footprint_route_service.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/trip.dart';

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

enum FootprintMapSelectionCause {
  external,
  marker,
  previous,
  next,
  returnToCurrent,
}

class FootprintMapCameraTarget {
  const FootprintMapCameraTarget({
    required this.footprintId,
    required this.lat,
    required this.lng,
    required this.generation,
    required this.targetZoom,
    required this.cause,
  });

  final String footprintId;
  final double lat;
  final double lng;
  final int generation;
  final double targetZoom;
  final FootprintMapSelectionCause cause;
}

class FootprintMapNavigationState {
  const FootprintMapNavigationState({
    required this.navigationResult,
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
  final String? _explicitTripId;
  Timer? _cameraCoalescingTimer;
  bool _disposed = false;

  String? get currentFootprintId => state.navigationResult.currentFootprintId;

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
      _refreshCurrentCameraTarget();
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
        FootprintMapSelectionCause.returnToCurrent,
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

  void setMapMode(FootprintMapMode mode) {
    if (_disposed || state.mapMode == mode) return;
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
        state.lifecycle == FootprintMapLifecycle.active &&
        currentFootprintId != null) {
      _scheduleCurrentCamera(FootprintMapSelectionCause.returnToCurrent);
    }
  }

  void setLifecycle(FootprintMapLifecycle lifecycle) {
    if (_disposed || state.lifecycle == lifecycle) return;
    if (lifecycle == FootprintMapLifecycle.inactive) {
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
      if (shouldResumeLatest) {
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
      return false;
    }
    state = state.copyWith(
      cameraPhase: FootprintMapCameraPhase.idle,
      readyCameraTarget: null,
      pendingLatestTarget: null,
      executingCameraTarget: null,
      isCurrentFootprintOutsideSafeViewport: false,
    );
    _notify();
    return true;
  }

  bool failCameraExecution({
    required int generation,
    required String footprintId,
  }) {
    final executing = state.executingCameraTarget;
    if (_disposed ||
        state.mapMode != FootprintMapMode.online ||
        executing == null ||
        executing.generation != generation ||
        executing.footprintId != footprintId ||
        generation != state.cameraGeneration) {
      return false;
    }
    state = state.copyWith(
      cameraPhase: state.lifecycle == FootprintMapLifecycle.active
          ? FootprintMapCameraPhase.idle
          : FootprintMapCameraPhase.suspended,
      executingCameraTarget: null,
    );
    _notify();
    return true;
  }

  void _replaceNavigationResult(FootprintNavigationResult result) {
    final previousId = currentFootprintId;
    state = state.copyWith(navigationResult: result);
    if (result.currentFootprintId != previousId) {
      onCurrentFootprintChanged?.call(result.currentFootprintId);
    }
    _notify();
  }

  void _scheduleCurrentCamera(FootprintMapSelectionCause cause) {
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
    final target = _targetForCurrent(generation, cause);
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
    FootprintMapSelectionCause cause,
  ) {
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
        first.targetZoom == second.targetZoom;
  }

  void _refreshCurrentCameraTarget() {
    _cameraCoalescingTimer?.cancel();
    final generation = state.cameraGeneration + 1;
    final target = _targetForCurrent(
      generation,
      FootprintMapSelectionCause.returnToCurrent,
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

  void _cancelCamera({
    required FootprintMapCameraPhase phase,
    bool userGestureOverride = false,
  }) {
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
