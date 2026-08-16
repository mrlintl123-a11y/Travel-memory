import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/trip.dart';
import 'footprint_navigation_models.dart';
import 'footprint_route_service.dart';
import 'travel_playback_models.dart';

class TravelPlaybackService {
  const TravelPlaybackService();

  TravelPlaybackSnapshotBuildResult buildSnapshot({
    required String requestedTripId,
    required FootprintNavigationResult navigationResult,
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    required FootprintTripRelationshipIndex relationshipIndex,
  }) {
    final scope = navigationResult.scope;
    if (scope.kind != FootprintNavigationScopeKind.trip ||
        scope.origin != FootprintNavigationScopeOrigin.explicitTrip ||
        scope.tripId != requestedTripId) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.invalidRequestedScope,
      );
    }

    final matchingTrips = [
      for (final trip in trips)
        if (trip.id == requestedTripId) trip,
    ];
    if (matchingTrips.isEmpty) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.tripNotFound,
      );
    }
    if (matchingTrips.length > 1) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.ambiguousTrip,
      );
    }
    final indexedTrip = relationshipIndex.validTripsById[requestedTripId];
    if (indexedTrip == null) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.invalidTripRelationship,
      );
    }

    // Only Navigation supplies playable ordering. Trip references are appended
    // solely as exclusion diagnostics; they can never enter the snapshot from
    // this second pass.
    final orderedIds = navigationResult.orderedFootprintIds;
    final orderedIdSet = orderedIds.toSet();
    final diagnosticIds = <String>[
      ...orderedIds,
      ...indexedTrip.footprintIds,
    ];
    final orderedPlayableIds = <String>[];
    final classifiedIds = <String>{};
    var excludedPartialCount = 0;
    var excludedUnknownCount = 0;
    var excludedInvalidCoordinateCount = 0;
    var excludedRelationshipInvalidCount = 0;

    for (final footprintId in diagnosticIds) {
      if (!classifiedIds.add(footprintId)) continue;
      final footprint = relationshipIndex.uniqueFootprintsById[footprintId];
      final hasValidRelationship = footprint != null &&
          relationshipIndex.validTripIdByFootprintId[footprintId] ==
              requestedTripId;
      if (!hasValidRelationship) {
        excludedRelationshipInvalidCount++;
        continue;
      }
      if (!hasValidFootprintLocation(footprint)) {
        excludedInvalidCoordinateCount++;
        continue;
      }

      final precision = footprint.visitTime.precision;
      if (precision == TimePrecision.year ||
          precision == TimePrecision.yearMonth) {
        excludedPartialCount++;
        continue;
      }
      if (precision == TimePrecision.unknown) {
        excludedUnknownCount++;
        continue;
      }
      if (orderedIdSet.contains(footprintId)) {
        orderedPlayableIds.add(footprintId);
      }
    }

    final common = (
      orderedPlayableIds: orderedPlayableIds,
      excludedPartialCount: excludedPartialCount,
      excludedUnknownCount: excludedUnknownCount,
      excludedInvalidCoordinateCount: excludedInvalidCoordinateCount,
      excludedRelationshipInvalidCount: excludedRelationshipInvalidCount,
    );
    if (orderedPlayableIds.isEmpty) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.noPlayableFootprints,
        orderedPlayableIds: common.orderedPlayableIds,
        excludedPartialCount: common.excludedPartialCount,
        excludedUnknownCount: common.excludedUnknownCount,
        excludedInvalidCoordinateCount: common.excludedInvalidCoordinateCount,
        excludedRelationshipInvalidCount:
            common.excludedRelationshipInvalidCount,
      );
    }
    if (orderedPlayableIds.length == 1) {
      return TravelPlaybackSnapshotBuildResult.failure(
        failure: TravelPlaybackSnapshotFailure.insufficientPlayableFootprints,
        orderedPlayableIds: common.orderedPlayableIds,
        excludedPartialCount: common.excludedPartialCount,
        excludedUnknownCount: common.excludedUnknownCount,
        excludedInvalidCoordinateCount: common.excludedInvalidCoordinateCount,
        excludedRelationshipInvalidCount:
            common.excludedRelationshipInvalidCount,
      );
    }

    return TravelPlaybackSnapshotBuildResult.success(
      TravelPlaybackSnapshot(
        tripId: requestedTripId,
        orderedPlayableIds: orderedPlayableIds,
        excludedPartialCount: excludedPartialCount,
        excludedUnknownCount: excludedUnknownCount,
        excludedInvalidCoordinateCount: excludedInvalidCoordinateCount,
        excludedRelationshipInvalidCount: excludedRelationshipInvalidCount,
      ),
    );
  }

  TravelPlaybackReconcileResult reconcileSnapshot({
    required TravelPlaybackSnapshot snapshot,
    required TravelPlaybackValidityFacts validity,
    required String? navigationCurrentId,
    required int? pendingNextIndex,
    required int? resumeIndex,
  }) {
    final originalIds = snapshot.orderedPlayableIds;
    final originalIndexById = immutablePlaybackIndex(originalIds);
    final currentOriginalIndex = originalIndexById[navigationCurrentId];
    if (!validity.tripIsValid) {
      return TravelPlaybackReconcileResult(
        retainedIds: const [],
        removedIds: originalIds,
        normalizedResumeIndex: null,
        currentWasRemoved: currentOriginalIndex != null,
        pendingTargetWasRemoved: _idAt(originalIds, pendingNextIndex) != null,
        currentCoordinatesChanged: validity.currentCoordinatesChanged,
        disposition: TravelPlaybackReconcileDisposition.tripInvalidated,
        removedCurrentOriginalIndex: currentOriginalIndex,
      );
    }

    final retainedIds = <String>[
      for (final id in originalIds)
        if (validity.stillPlayableIds.contains(id)) id,
    ];
    final retainedIndexById = immutablePlaybackIndex(retainedIds);
    final removedIds = <String>[
      for (final id in originalIds)
        if (!retainedIndexById.containsKey(id)) id,
    ];
    final currentWasRemoved = currentOriginalIndex != null &&
        !retainedIndexById.containsKey(navigationCurrentId);
    final pendingTargetId = _idAt(originalIds, pendingNextIndex);
    final pendingTargetWasRemoved = pendingTargetId != null &&
        !retainedIndexById.containsKey(pendingTargetId);
    final normalizedResumeIndex = _resolveNormalizedResumeIndex(
      originalIds: originalIds,
      retainedIds: retainedIds,
      retainedIndexById: retainedIndexById,
      navigationCurrentId: navigationCurrentId,
      currentOriginalIndex: currentOriginalIndex,
      currentWasRemoved: currentWasRemoved,
      resumeIndex: resumeIndex,
    );
    final retargetedPendingIndex = pendingTargetWasRemoved
        ? _resolvePendingSuccessorIndex(
            originalIds: originalIds,
            retainedIndexById: retainedIndexById,
            pendingNextIndex: pendingNextIndex!,
          )
        : null;

    final disposition = switch ((
      retainedIds.length,
      removedIds.isEmpty,
      currentWasRemoved,
      pendingTargetWasRemoved,
      validity.currentCoordinatesChanged,
    )) {
      (0, _, _, _, _) => TravelPlaybackReconcileDisposition.sessionEmpty,
      (_, _, true, _, _) => TravelPlaybackReconcileDisposition.pauseResumable,
      (_, _, _, true, _) =>
        TravelPlaybackReconcileDisposition.retargetPendingSelection,
      (_, _, _, _, true) => TravelPlaybackReconcileDisposition.pauseResumable,
      (1, _, _, _, _) => TravelPlaybackReconcileDisposition.degradedToSingle,
      (_, true, _, _, _) => TravelPlaybackReconcileDisposition.unchanged,
      _ => TravelPlaybackReconcileDisposition.continueCurrentDwell,
    };

    return TravelPlaybackReconcileResult(
      retainedIds: retainedIds,
      removedIds: removedIds,
      normalizedResumeIndex: normalizedResumeIndex,
      currentWasRemoved: currentWasRemoved,
      pendingTargetWasRemoved: pendingTargetWasRemoved,
      currentCoordinatesChanged: validity.currentCoordinatesChanged,
      disposition: disposition,
      removedCurrentOriginalIndex:
          currentWasRemoved ? currentOriginalIndex : null,
      retargetedPendingIndex: retargetedPendingIndex,
    );
  }

  int? resolveResumeIndex({
    required Iterable<String> orderedPlayableIds,
    required String? navigationCurrentId,
    required int? resumeIndex,
  }) {
    final ids = orderedPlayableIds.toList(growable: false);
    if (ids.isEmpty) return null;
    final currentIndex =
        navigationCurrentId == null ? -1 : ids.indexOf(navigationCurrentId);
    if (currentIndex >= 0) return currentIndex;
    return (resumeIndex ?? 0).clamp(0, ids.length - 1);
  }

  int? _resolveNormalizedResumeIndex({
    required List<String> originalIds,
    required List<String> retainedIds,
    required Map<String, int> retainedIndexById,
    required String? navigationCurrentId,
    required int? currentOriginalIndex,
    required bool currentWasRemoved,
    required int? resumeIndex,
  }) {
    if (retainedIds.isEmpty) return null;
    if (originalIds.isEmpty) return 0;
    final retainedCurrent = retainedIndexById[navigationCurrentId];
    if (retainedCurrent != null) return retainedCurrent;

    if (currentWasRemoved) {
      for (var index = currentOriginalIndex! + 1;
          index < originalIds.length;
          index++) {
        final successorIndex = retainedIndexById[originalIds[index]];
        if (successorIndex != null) return successorIndex;
      }
      for (var index = currentOriginalIndex - 1; index >= 0; index--) {
        final predecessorIndex = retainedIndexById[originalIds[index]];
        if (predecessorIndex != null) return predecessorIndex;
      }
      return null;
    }

    final anchor = (resumeIndex ?? 0).clamp(0, originalIds.length - 1);
    final anchorId = originalIds[anchor];
    final retainedAnchor = retainedIndexById[anchorId];
    if (retainedAnchor != null) return retainedAnchor;
    for (var index = anchor + 1; index < originalIds.length; index++) {
      final retainedIndex = retainedIndexById[originalIds[index]];
      if (retainedIndex != null) return retainedIndex;
    }
    return retainedIds.length - 1;
  }

  int? _resolvePendingSuccessorIndex({
    required List<String> originalIds,
    required Map<String, int> retainedIndexById,
    required int pendingNextIndex,
  }) {
    for (var index = pendingNextIndex + 1;
        index < originalIds.length;
        index++) {
      final retainedIndex = retainedIndexById[originalIds[index]];
      if (retainedIndex != null) return retainedIndex;
    }
    return null;
  }

  String? _idAt(List<String> ids, int? index) {
    if (index == null || index < 0 || index >= ids.length) return null;
    return ids[index];
  }
}
