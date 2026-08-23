import '../../../../core/services/footprint_navigation_models.dart';

/// Opaque, value-comparable correlation identity for one Playback map request.
///
/// Navigation deliberately does not interpret this value as a Playback
/// generation or as the identity of the current Footprint.
class FootprintMapRequestToken {
  const FootprintMapRequestToken(this.value);

  final int value;

  @override
  bool operator ==(Object other) {
    return other is FootprintMapRequestToken && other.value == value;
  }

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'FootprintMapRequestToken($value)';
}

enum FootprintMapSelectionCause {
  external,
  marker,
  previous,
  next,
  returnToCurrent,
  playback,
}

enum FootprintMapPlaybackCameraDisposition {
  waitingForMap,
  cameraPending,
  previewFrameRequired,
}

sealed class FootprintMapPlaybackSelectionAck {
  const FootprintMapPlaybackSelectionAck({required this.requestToken});

  final FootprintMapRequestToken requestToken;
}

class FootprintMapPlaybackSelectionAccepted
    extends FootprintMapPlaybackSelectionAck {
  const FootprintMapPlaybackSelectionAccepted({
    required super.requestToken,
    required this.currentFootprintId,
    required this.navigationScope,
    required this.navigationGeneration,
    required this.cameraDisposition,
    required this.cameraGeneration,
  });

  final String currentFootprintId;
  final FootprintNavigationScope navigationScope;
  final int navigationGeneration;
  final FootprintMapPlaybackCameraDisposition cameraDisposition;
  final int? cameraGeneration;

  String? get navigationScopeTripId => navigationScope.tripId;
}

enum FootprintMapPlaybackSelectionRejectionReason {
  disposed,
  invalidTripScope,
  outsideScope,
  footprintUnavailable,
  invalidCoordinate,
  relationshipInvalid,
  requestSuperseded,
}

class FootprintMapPlaybackSelectionRejected
    extends FootprintMapPlaybackSelectionAck {
  const FootprintMapPlaybackSelectionRejected({
    required super.requestToken,
    required this.reason,
  });

  final FootprintMapPlaybackSelectionRejectionReason reason;
}

sealed class FootprintMapPlaybackScopePreparationResult {
  const FootprintMapPlaybackScopePreparationResult();
}

class FootprintMapPlaybackScopePreparationAccepted
    extends FootprintMapPlaybackScopePreparationResult {
  const FootprintMapPlaybackScopePreparationAccepted({
    required this.navigationScope,
    required this.currentFootprintId,
    required this.navigationGeneration,
    required this.cameraGeneration,
  });

  final FootprintNavigationScope navigationScope;
  final String? currentFootprintId;
  final int navigationGeneration;
  final int cameraGeneration;
}

enum FootprintMapPlaybackScopePreparationRejectionReason {
  disposed,
  invalidRequestedTrip,
}

class FootprintMapPlaybackScopePreparationRejected
    extends FootprintMapPlaybackScopePreparationResult {
  const FootprintMapPlaybackScopePreparationRejected({required this.reason});

  final FootprintMapPlaybackScopePreparationRejectionReason reason;
}

enum FootprintMapAutomaticCameraCancelResult {
  cancelled,
  noMatchingTarget,
  disposed,
}

enum FootprintMapCameraStableKind {
  cameraAnimated,
  alreadyInsideSafeViewport,
  immediateMove,
}

class FootprintMapCameraStableFact {
  const FootprintMapCameraStableFact({
    required this.requestToken,
    required this.footprintId,
    required this.navigationGeneration,
    required this.cameraGeneration,
    required this.cause,
    required this.kind,
  });

  final FootprintMapRequestToken? requestToken;
  final String footprintId;
  final int navigationGeneration;
  final int cameraGeneration;
  final FootprintMapSelectionCause cause;
  final FootprintMapCameraStableKind kind;
}

enum FootprintMapCameraFailureReason {
  moveRejected,
  animationProducedNoAcceptedMove,
  targetUnavailable,
  mapUnavailable,
  unknown,
}

class FootprintMapCameraFailureFact {
  const FootprintMapCameraFailureFact({
    required this.requestToken,
    required this.footprintId,
    required this.navigationGeneration,
    required this.cameraGeneration,
    required this.cause,
    required this.reason,
  });

  final FootprintMapRequestToken? requestToken;
  final String footprintId;
  final int navigationGeneration;
  final int cameraGeneration;
  final FootprintMapSelectionCause cause;
  final FootprintMapCameraFailureReason reason;
}

sealed class FootprintMapExitExplicitTripScopeResult {
  const FootprintMapExitExplicitTripScopeResult();
}

class FootprintMapExitExplicitTripScopeAccepted
    extends FootprintMapExitExplicitTripScopeResult {
  const FootprintMapExitExplicitTripScopeAccepted({
    required this.navigationScope,
    required this.currentFootprintId,
    required this.navigationGeneration,
    required this.cameraGeneration,
  });

  final FootprintNavigationScope navigationScope;
  final String? currentFootprintId;
  final int navigationGeneration;
  final int cameraGeneration;
}

enum FootprintMapExitExplicitTripScopeRejectionReason {
  disposed,
  notInExplicitTripScope,
  unexpectedTripScope,
}

class FootprintMapExitExplicitTripScopeRejected
    extends FootprintMapExitExplicitTripScopeResult {
  const FootprintMapExitExplicitTripScopeRejected({required this.reason});

  final FootprintMapExitExplicitTripScopeRejectionReason reason;
}
