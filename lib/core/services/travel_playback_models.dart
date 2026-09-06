import 'dart:collection';

enum TravelPlaybackSnapshotFailure {
  invalidRequestedScope,
  tripNotFound,
  ambiguousTrip,
  invalidTripRelationship,
  noPlayableFootprints,
  insufficientPlayableFootprints,
}

enum TravelPlaybackStartResult {
  started,
  alreadyActive,
  disposed,
  inactive,
  invalidSnapshot,
}

class TravelPlaybackSnapshot {
  TravelPlaybackSnapshot({
    required this.tripId,
    required Iterable<String> orderedPlayableIds,
    this.excludedPartialCount = 0,
    this.excludedUnknownCount = 0,
    this.excludedInvalidCoordinateCount = 0,
    this.excludedRelationshipInvalidCount = 0,
  }) : orderedPlayableIds = List<String>.unmodifiable(orderedPlayableIds);

  final String tripId;
  final List<String> orderedPlayableIds;
  final int excludedPartialCount;
  final int excludedUnknownCount;
  final int excludedInvalidCoordinateCount;
  final int excludedRelationshipInvalidCount;

  int get playableCount => orderedPlayableIds.length;
}

class TravelPlaybackSnapshotBuildResult {
  TravelPlaybackSnapshotBuildResult._({
    required Iterable<String> orderedPlayableIds,
    required this.excludedPartialCount,
    required this.excludedUnknownCount,
    required this.excludedInvalidCoordinateCount,
    required this.excludedRelationshipInvalidCount,
    this.snapshot,
    this.failure,
  })  : assert((snapshot == null) != (failure == null)),
        orderedPlayableIds = List<String>.unmodifiable(orderedPlayableIds);

  factory TravelPlaybackSnapshotBuildResult.success(
    TravelPlaybackSnapshot snapshot,
  ) {
    return TravelPlaybackSnapshotBuildResult._(
      snapshot: snapshot,
      orderedPlayableIds: snapshot.orderedPlayableIds,
      excludedPartialCount: snapshot.excludedPartialCount,
      excludedUnknownCount: snapshot.excludedUnknownCount,
      excludedInvalidCoordinateCount: snapshot.excludedInvalidCoordinateCount,
      excludedRelationshipInvalidCount:
          snapshot.excludedRelationshipInvalidCount,
    );
  }

  factory TravelPlaybackSnapshotBuildResult.failure({
    required TravelPlaybackSnapshotFailure failure,
    Iterable<String> orderedPlayableIds = const [],
    int excludedPartialCount = 0,
    int excludedUnknownCount = 0,
    int excludedInvalidCoordinateCount = 0,
    int excludedRelationshipInvalidCount = 0,
  }) {
    return TravelPlaybackSnapshotBuildResult._(
      failure: failure,
      orderedPlayableIds: orderedPlayableIds,
      excludedPartialCount: excludedPartialCount,
      excludedUnknownCount: excludedUnknownCount,
      excludedInvalidCoordinateCount: excludedInvalidCoordinateCount,
      excludedRelationshipInvalidCount: excludedRelationshipInvalidCount,
    );
  }

  final TravelPlaybackSnapshot? snapshot;
  final TravelPlaybackSnapshotFailure? failure;
  final List<String> orderedPlayableIds;
  final int excludedPartialCount;
  final int excludedUnknownCount;
  final int excludedInvalidCoordinateCount;
  final int excludedRelationshipInvalidCount;

  bool get isSuccess => snapshot != null;
  int get playableCount => orderedPlayableIds.length;
}

class TravelPlaybackValidityFacts {
  TravelPlaybackValidityFacts({
    required Iterable<String> stillPlayableIds,
    this.tripIsValid = true,
    this.currentCoordinatesChanged = false,
  }) : stillPlayableIds = Set<String>.unmodifiable(stillPlayableIds);

  final Set<String> stillPlayableIds;
  final bool tripIsValid;
  final bool currentCoordinatesChanged;
}

enum TravelPlaybackReconcileDisposition {
  unchanged,
  continueCurrentDwell,
  retargetPendingSelection,
  pauseResumable,
  degradedToSingle,
  sessionEmpty,
  tripInvalidated,
}

class TravelPlaybackReconcileResult {
  TravelPlaybackReconcileResult({
    required Iterable<String> retainedIds,
    required Iterable<String> removedIds,
    required this.normalizedResumeIndex,
    required this.currentWasRemoved,
    required this.pendingTargetWasRemoved,
    required this.currentCoordinatesChanged,
    required this.disposition,
    this.removedCurrentOriginalIndex,
    this.retargetedPendingIndex,
  })  : retainedIds = List<String>.unmodifiable(retainedIds),
        removedIds = List<String>.unmodifiable(removedIds);

  final List<String> retainedIds;
  final List<String> removedIds;
  final int? normalizedResumeIndex;
  final bool currentWasRemoved;
  final bool pendingTargetWasRemoved;
  final bool currentCoordinatesChanged;
  final TravelPlaybackReconcileDisposition disposition;
  final int? removedCurrentOriginalIndex;
  final int? retargetedPendingIndex;
}

enum TravelPlaybackStatus {
  idle,
  preparing,
  playing,
  paused,
  completed,
  disposed,
}

enum TravelPlaybackPauseReason {
  user,
  gesture,
  manualNavigation,
  markerSelection,
  cardClosed,
  lifecycle,
  modeChanged,
  cameraFailure,
  dataChanged,
  currentUnavailable,
}

enum TravelPlaybackSpeed {
  half('0.5×', 0.5, Duration(seconds: 8)),
  normal('1×', 1, Duration(seconds: 4)),
  oneAndHalf('1.5×', 1.5, Duration(milliseconds: 2700)),
  double('2×', 2, Duration(seconds: 2));

  const TravelPlaybackSpeed(
    this.label,
    this.multiplier,
    this.baseDwellDuration,
  );

  final String label;
  final num multiplier;
  final Duration baseDwellDuration;

  Duration effectiveDwellDuration({required bool reduceMotion}) {
    const minimum = Duration(milliseconds: 2500);
    if (reduceMotion && baseDwellDuration < minimum) return minimum;
    return baseDwellDuration;
  }
}

enum TravelPlaybackMapMode { online, preview }

enum TravelPlaybackLifecycle { active, inactive, disposed }

enum TravelPlaybackSelectionCause {
  start,
  advance,
  resume,
  replay,
  reduceMotionRefresh,
  manualPrevious,
  manualNext,
  markerSelection,
}

class TravelPlaybackSelectionIntent {
  const TravelPlaybackSelectionIntent({
    required this.requestToken,
    required this.playbackGeneration,
    required this.footprintId,
    required this.expectedTripId,
    required this.expectedSnapshotIndex,
    required this.cause,
  });

  final int requestToken;
  final int playbackGeneration;
  final String footprintId;
  final String expectedTripId;
  final int? expectedSnapshotIndex;
  final TravelPlaybackSelectionCause cause;

  bool get isAutomatic => switch (cause) {
        TravelPlaybackSelectionCause.start ||
        TravelPlaybackSelectionCause.advance ||
        TravelPlaybackSelectionCause.resume ||
        TravelPlaybackSelectionCause.replay ||
        TravelPlaybackSelectionCause.reduceMotionRefresh =>
          true,
        TravelPlaybackSelectionCause.manualPrevious ||
        TravelPlaybackSelectionCause.manualNext ||
        TravelPlaybackSelectionCause.markerSelection =>
          false,
      };
}

enum TravelPlaybackPresentationDisposition {
  waitingForMap,
  cameraPending,
  previewFrameRequired,
}

sealed class TravelPlaybackSelectionAck {
  const TravelPlaybackSelectionAck({
    required this.requestToken,
    required this.playbackGeneration,
  });

  final int requestToken;
  final int playbackGeneration;
}

class TravelPlaybackSelectionAccepted extends TravelPlaybackSelectionAck {
  const TravelPlaybackSelectionAccepted({
    required super.requestToken,
    required super.playbackGeneration,
    required this.currentFootprintId,
    required this.navigationScopeTripId,
    required this.navigationGeneration,
    required this.presentationDisposition,
  });

  final String currentFootprintId;
  final String? navigationScopeTripId;
  final int navigationGeneration;
  final TravelPlaybackPresentationDisposition presentationDisposition;
}

enum TravelPlaybackSelectionRejectionReason {
  notFound,
  invalidCoordinate,
  outsideScope,
  invalidRelationship,
  navigationUnavailable,
  stale,
  unknown,
}

class TravelPlaybackSelectionRejected extends TravelPlaybackSelectionAck {
  const TravelPlaybackSelectionRejected({
    required super.requestToken,
    required super.playbackGeneration,
    required this.reason,
  });

  final TravelPlaybackSelectionRejectionReason reason;
}

enum TravelPlaybackPresentationStableKind {
  cameraAnimated,
  alreadyInsideSafeViewport,
  immediateMove,
  previewFrame,
}

class TravelPlaybackPresentationStable {
  const TravelPlaybackPresentationStable({
    required this.requestToken,
    required this.playbackGeneration,
    required this.footprintId,
    required this.snapshotIndex,
    required this.kind,
    this.navigationGeneration,
  });

  final int requestToken;
  final int playbackGeneration;
  final String footprintId;
  final int snapshotIndex;
  final TravelPlaybackPresentationStableKind kind;
  final int? navigationGeneration;
}

enum TravelPlaybackCameraFailureReason {
  moveRejected,
  animationProducedNoAcceptedMove,
  targetUnavailable,
  mapUnavailable,
  unknown,
}

class TravelPlaybackCameraFailure {
  const TravelPlaybackCameraFailure({
    required this.requestToken,
    required this.playbackGeneration,
    required this.footprintId,
    required this.snapshotIndex,
    required this.reason,
  });

  final int requestToken;
  final int playbackGeneration;
  final String footprintId;
  final int snapshotIndex;
  final TravelPlaybackCameraFailureReason reason;
}

enum TravelPlaybackEffectCause {
  pause,
  manualNavigation,
  stop,
  cameraFailure,
  cardClosed,
  dataReconcile,
  tripDeleted,
  modeChanged,
  reduceMotion,
  lifecycle,
}

sealed class TravelPlaybackEffect {
  const TravelPlaybackEffect({
    required this.playbackGeneration,
    required this.requestToken,
    required this.expectedTripId,
  });

  final int playbackGeneration;
  final int requestToken;
  final String expectedTripId;
}

class TravelPlaybackRequestSelectionEffect extends TravelPlaybackEffect {
  TravelPlaybackRequestSelectionEffect({required this.intent})
      : super(
          playbackGeneration: intent.playbackGeneration,
          requestToken: intent.requestToken,
          expectedTripId: intent.expectedTripId,
        );

  final TravelPlaybackSelectionIntent intent;
}

class TravelPlaybackCancelCameraEffect extends TravelPlaybackEffect {
  const TravelPlaybackCancelCameraEffect({
    required super.playbackGeneration,
    required super.requestToken,
    required super.expectedTripId,
    required this.cause,
  });

  final TravelPlaybackEffectCause cause;
}

class TravelPlaybackClearNavigationSelectionEffect
    extends TravelPlaybackEffect {
  const TravelPlaybackClearNavigationSelectionEffect({
    required super.playbackGeneration,
    required super.requestToken,
    required super.expectedTripId,
  });
}

class TravelPlaybackExitTripToGlobalEffect extends TravelPlaybackEffect {
  const TravelPlaybackExitTripToGlobalEffect({
    required super.playbackGeneration,
    required super.requestToken,
    required super.expectedTripId,
  });
}

enum TravelPlaybackMarkerClassification {
  inSnapshot,
  sameTripExcluded,
  outsidePlaybackTrip,
  invalid,
}

enum TravelPlaybackStepDirection { previous, next }

enum TravelPlaybackUiEventType {
  automaticCurrentPresented,
  playbackPaused,
  playbackCompleted,
  speedChanged,
  manualSelectionPresented,
  selectionRejected,
  cameraFailure,
  sessionUnavailable,
}

class TravelPlaybackUiEvent {
  const TravelPlaybackUiEvent({
    required this.type,
    required this.playbackGeneration,
    this.footprintId,
    this.pauseReason,
    this.speed,
    this.selectionRejectionReason,
    this.cameraFailureReason,
  });

  final TravelPlaybackUiEventType type;
  final int playbackGeneration;
  final String? footprintId;
  final TravelPlaybackPauseReason? pauseReason;
  final TravelPlaybackSpeed? speed;
  final TravelPlaybackSelectionRejectionReason? selectionRejectionReason;
  final TravelPlaybackCameraFailureReason? cameraFailureReason;
}

Map<String, int> immutablePlaybackIndex(Iterable<String> ids) {
  var index = 0;
  return UnmodifiableMapView({
    for (final id in ids) id: index++,
  });
}
