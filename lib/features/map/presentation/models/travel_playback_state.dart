import '../../../../core/services/travel_playback_models.dart';

class TravelPlaybackState {
  TravelPlaybackState({
    this.status = TravelPlaybackStatus.idle,
    this.playbackTripId,
    Iterable<String> playableFootprintIds = const [],
    this.resumeIndex,
    this.pendingNextIndex,
    this.speed = TravelPlaybackSpeed.normal,
    this.generation = 0,
    this.pauseReason,
    this.excludedPartialCount = 0,
    this.excludedUnknownCount = 0,
    this.excludedInvalidCoordinateCount = 0,
    this.excludedRelationshipInvalidCount = 0,
    this.mapMode = TravelPlaybackMapMode.online,
    this.lifecycle = TravelPlaybackLifecycle.active,
    this.reduceMotion = false,
  }) : playableFootprintIds = List<String>.unmodifiable(playableFootprintIds);

  final TravelPlaybackStatus status;
  final String? playbackTripId;
  final List<String> playableFootprintIds;
  final int? resumeIndex;
  final int? pendingNextIndex;
  final TravelPlaybackSpeed speed;
  final int generation;
  final TravelPlaybackPauseReason? pauseReason;
  final int excludedPartialCount;
  final int excludedUnknownCount;
  final int excludedInvalidCoordinateCount;
  final int excludedRelationshipInvalidCount;
  final TravelPlaybackMapMode mapMode;
  final TravelPlaybackLifecycle lifecycle;
  final bool reduceMotion;

  Duration get effectiveDwellDuration =>
      speed.effectiveDwellDuration(reduceMotion: reduceMotion);
  int get playableCount => playableFootprintIds.length;
  bool get isDisposed => status == TravelPlaybackStatus.disposed;
  bool get canResume =>
      status == TravelPlaybackStatus.paused &&
      playableFootprintIds.isNotEmpty &&
      lifecycle == TravelPlaybackLifecycle.active;

  int? resolveCurrentPlaybackIndex(String? navigationCurrentId) {
    if (navigationCurrentId == null) return null;
    final index = playableFootprintIds.indexOf(navigationCurrentId);
    return index < 0 ? null : index;
  }

  TravelPlaybackState copyWith({
    TravelPlaybackStatus? status,
    String? playbackTripId,
    bool clearPlaybackTripId = false,
    Iterable<String>? playableFootprintIds,
    int? resumeIndex,
    bool clearResumeIndex = false,
    int? pendingNextIndex,
    bool clearPendingNextIndex = false,
    TravelPlaybackSpeed? speed,
    int? generation,
    TravelPlaybackPauseReason? pauseReason,
    bool clearPauseReason = false,
    int? excludedPartialCount,
    int? excludedUnknownCount,
    int? excludedInvalidCoordinateCount,
    int? excludedRelationshipInvalidCount,
    TravelPlaybackMapMode? mapMode,
    TravelPlaybackLifecycle? lifecycle,
    bool? reduceMotion,
  }) {
    return TravelPlaybackState(
      status: status ?? this.status,
      playbackTripId:
          clearPlaybackTripId ? null : playbackTripId ?? this.playbackTripId,
      playableFootprintIds: playableFootprintIds ?? this.playableFootprintIds,
      resumeIndex: clearResumeIndex ? null : resumeIndex ?? this.resumeIndex,
      pendingNextIndex: clearPendingNextIndex
          ? null
          : pendingNextIndex ?? this.pendingNextIndex,
      speed: speed ?? this.speed,
      generation: generation ?? this.generation,
      pauseReason: clearPauseReason ? null : pauseReason ?? this.pauseReason,
      excludedPartialCount: excludedPartialCount ?? this.excludedPartialCount,
      excludedUnknownCount: excludedUnknownCount ?? this.excludedUnknownCount,
      excludedInvalidCoordinateCount:
          excludedInvalidCoordinateCount ?? this.excludedInvalidCoordinateCount,
      excludedRelationshipInvalidCount: excludedRelationshipInvalidCount ??
          this.excludedRelationshipInvalidCount,
      mapMode: mapMode ?? this.mapMode,
      lifecycle: lifecycle ?? this.lifecycle,
      reduceMotion: reduceMotion ?? this.reduceMotion,
    );
  }
}
