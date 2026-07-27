import 'dart:collection';

import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/trip.dart';

bool hasValidFootprintLocation(Footprint footprint) {
  return footprint.lat.isFinite &&
      footprint.lng.isFinite &&
      footprint.lat >= -90 &&
      footprint.lat <= 90 &&
      footprint.lng >= -180 &&
      footprint.lng <= 180 &&
      !(footprint.lat == 0 && footprint.lng == 0);
}

List<Footprint> mapMarkerFootprints(Iterable<Footprint> footprints) {
  return footprints.where(hasValidFootprintLocation).toList();
}

List<Footprint> mapRouteFootprints(Iterable<Footprint> footprints) {
  final route = footprints
      .where(hasValidFootprintLocation)
      .where((item) => item.visitTime.isRouteOrderable)
      .toList();
  route.sort((a, b) {
    final comparison = FlexibleTime.compare(a.visitTime, b.visitTime);
    return comparison != 0 ? comparison : a.id.compareTo(b.id);
  });
  return route;
}

enum FootprintTripRelationshipIssueCode {
  emptyFootprintId,
  duplicateFootprintId,
  emptyTripId,
  duplicateTripId,
  missingTrip,
  tripMembershipMismatch,
  tripReferencesMissingFootprint,
  ambiguousTripClaim,
}

class FootprintTripRelationshipIssue {
  FootprintTripRelationshipIssue({
    required this.code,
    this.footprintId,
    this.tripId,
    Iterable<String> claimTripIds = const [],
  }) : claimTripIds = List<String>.unmodifiable(claimTripIds);

  final FootprintTripRelationshipIssueCode code;
  final String? footprintId;
  final String? tripId;
  final List<String> claimTripIds;
}

/// A deterministic global index of valid Trip/Footprint relationships.
///
/// A relationship is valid only when a unique Footprint points to a unique
/// Trip, that Trip claims the Footprint, and no other valid Trip claims it.
class FootprintTripRelationshipIndex {
  FootprintTripRelationshipIndex._({
    required Map<String, Footprint> uniqueFootprintsById,
    required Set<String> invalidFootprintIds,
    required Map<String, Trip> validTripsById,
    required Map<String, List<String>> claimTripIdsByFootprintId,
    required Map<String, String> validTripIdByFootprintId,
    required Iterable<FootprintTripRelationshipIssue> issues,
  })  : uniqueFootprintsById =
            UnmodifiableMapView(Map.of(uniqueFootprintsById)),
        invalidFootprintIds = Set<String>.unmodifiable(invalidFootprintIds),
        validTripsById = UnmodifiableMapView(Map.of(validTripsById)),
        claimTripIdsByFootprintId = UnmodifiableMapView(
          {
            for (final entry in claimTripIdsByFootprintId.entries)
              entry.key: List<String>.unmodifiable(entry.value),
          },
        ),
        validTripIdByFootprintId =
            UnmodifiableMapView(Map.of(validTripIdByFootprintId)),
        issues = List<FootprintTripRelationshipIssue>.unmodifiable(issues);

  factory FootprintTripRelationshipIndex.build({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
  }) {
    final footprintList = footprints.toList(growable: false);
    final tripList = trips.toList(growable: false);
    final issues = <FootprintTripRelationshipIssue>[];

    final footprintCounts = <String, int>{};
    for (final footprint in footprintList) {
      if (footprint.id.trim().isEmpty) {
        issues.add(
          FootprintTripRelationshipIssue(
            code: FootprintTripRelationshipIssueCode.emptyFootprintId,
          ),
        );
        continue;
      }
      footprintCounts.update(
        footprint.id,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final duplicateFootprintIds = <String>{
      for (final entry in footprintCounts.entries)
        if (entry.value > 1) entry.key,
    };
    final invalidFootprintIds = <String>{
      for (final footprint in footprintList)
        if (footprint.id.trim().isEmpty) footprint.id,
      ...duplicateFootprintIds,
    };
    for (final footprintId in duplicateFootprintIds) {
      issues.add(
        FootprintTripRelationshipIssue(
          code: FootprintTripRelationshipIssueCode.duplicateFootprintId,
          footprintId: footprintId,
        ),
      );
    }
    final uniqueFootprintsById = <String, Footprint>{
      for (final footprint in footprintList)
        if (!invalidFootprintIds.contains(footprint.id))
          footprint.id: footprint,
    };

    final tripCounts = <String, int>{};
    for (final trip in tripList) {
      if (trip.id.trim().isEmpty) {
        issues.add(
          FootprintTripRelationshipIssue(
            code: FootprintTripRelationshipIssueCode.emptyTripId,
          ),
        );
        continue;
      }
      tripCounts.update(
        trip.id,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final duplicateTripIds = <String>{
      for (final entry in tripCounts.entries)
        if (entry.value > 1) entry.key,
    };
    for (final tripId in duplicateTripIds) {
      issues.add(
        FootprintTripRelationshipIssue(
          code: FootprintTripRelationshipIssueCode.duplicateTripId,
          tripId: tripId,
        ),
      );
    }
    final validTripsById = <String, Trip>{
      for (final trip in tripList)
        if (trip.id.trim().isNotEmpty && !duplicateTripIds.contains(trip.id))
          trip.id: trip,
    };

    final claimSetsByFootprintId = <String, Set<String>>{};
    final issueKeys = <String>{};
    void addIssue(
      FootprintTripRelationshipIssueCode code, {
      String? footprintId,
      String? tripId,
      Iterable<String> claimTripIds = const [],
    }) {
      final sortedClaims = claimTripIds.toList()..sort();
      final key = '${code.name}\u0000${footprintId ?? ''}\u0000'
          '${tripId ?? ''}\u0000${sortedClaims.join('\u0000')}';
      if (!issueKeys.add(key)) return;
      issues.add(
        FootprintTripRelationshipIssue(
          code: code,
          footprintId: footprintId,
          tripId: tripId,
          claimTripIds: sortedClaims,
        ),
      );
    }

    for (final trip in validTripsById.values) {
      for (final footprintId in trip.footprintIds.toSet()) {
        if (!uniqueFootprintsById.containsKey(footprintId)) {
          addIssue(
            FootprintTripRelationshipIssueCode.tripReferencesMissingFootprint,
            footprintId: footprintId,
            tripId: trip.id,
          );
          continue;
        }
        claimSetsByFootprintId
            .putIfAbsent(footprintId, () => <String>{})
            .add(trip.id);
      }
    }

    final claimTripIdsByFootprintId = <String, List<String>>{
      for (final entry in claimSetsByFootprintId.entries)
        entry.key: entry.value.toList()..sort(),
    };
    final validTripIdByFootprintId = <String, String>{};
    for (final footprint in uniqueFootprintsById.values) {
      final assignedTripId = footprint.tripId;
      final hasAssignedTrip =
          assignedTripId != null && assignedTripId.trim().isNotEmpty;
      final claims =
          claimTripIdsByFootprintId[footprint.id] ?? const <String>[];

      if (hasAssignedTrip && !validTripsById.containsKey(assignedTripId)) {
        addIssue(
          FootprintTripRelationshipIssueCode.missingTrip,
          footprintId: footprint.id,
          tripId: assignedTripId,
        );
      }
      if (claims.length > 1) {
        addIssue(
          FootprintTripRelationshipIssueCode.ambiguousTripClaim,
          footprintId: footprint.id,
          claimTripIds: claims,
        );
        continue;
      }
      if (claims.isEmpty) {
        if (hasAssignedTrip && validTripsById.containsKey(assignedTripId)) {
          addIssue(
            FootprintTripRelationshipIssueCode.tripMembershipMismatch,
            footprintId: footprint.id,
            tripId: assignedTripId,
          );
        }
        continue;
      }

      final onlyClaim = claims.single;
      if (assignedTripId == onlyClaim) {
        validTripIdByFootprintId[footprint.id] = onlyClaim;
      } else {
        addIssue(
          FootprintTripRelationshipIssueCode.tripMembershipMismatch,
          footprintId: footprint.id,
          tripId: onlyClaim,
        );
        if (hasAssignedTrip && validTripsById.containsKey(assignedTripId)) {
          addIssue(
            FootprintTripRelationshipIssueCode.tripMembershipMismatch,
            footprintId: footprint.id,
            tripId: assignedTripId,
          );
        }
      }
    }

    issues.sort(_compareRelationshipIssues);
    return FootprintTripRelationshipIndex._(
      uniqueFootprintsById: uniqueFootprintsById,
      invalidFootprintIds: invalidFootprintIds,
      validTripsById: validTripsById,
      claimTripIdsByFootprintId: claimTripIdsByFootprintId,
      validTripIdByFootprintId: validTripIdByFootprintId,
      issues: issues,
    );
  }

  final Map<String, Footprint> uniqueFootprintsById;
  final Set<String> invalidFootprintIds;
  final Map<String, Trip> validTripsById;
  final Map<String, List<String>> claimTripIdsByFootprintId;
  final Map<String, String> validTripIdByFootprintId;
  final List<FootprintTripRelationshipIssue> issues;
}

class FootprintRouteGroup {
  FootprintRouteGroup({
    required this.tripId,
    required Iterable<Footprint> footprints,
  }) : footprints = List<Footprint>.unmodifiable(footprints);

  final String tripId;
  final List<Footprint> footprints;

  List<String> get orderedFootprintIds =>
      List<String>.unmodifiable(footprints.map((item) => item.id));

  Map<String, Object?> toJson() => {
        'tripId': tripId,
        'orderedFootprintIds': orderedFootprintIds,
      };
}

/// Builds independent route sequences and never connects different trips.
///
/// Navigation and route grouping share [FootprintTripRelationshipIndex], so
/// ambiguous or otherwise invalid relationships cannot enter either result.
List<FootprintRouteGroup> mapFootprintRouteGroups({
  required Iterable<Footprint> footprints,
  required Iterable<Trip> trips,
  String? tripId,
}) {
  final relationshipIndex = FootprintTripRelationshipIndex.build(
    footprints: footprints,
    trips: trips,
  );
  final requestedTripIds = tripId == null
      ? relationshipIndex.validTripsById.keys.toList()
      : <String>[
          if (relationshipIndex.validTripsById.containsKey(tripId)) tripId,
        ];
  requestedTripIds.sort();

  final routeCandidatesByTrip = <String, List<Footprint>>{};
  for (final entry in relationshipIndex.validTripIdByFootprintId.entries) {
    final footprint = relationshipIndex.uniqueFootprintsById[entry.key]!;
    routeCandidatesByTrip.putIfAbsent(entry.value, () => []).add(footprint);
  }

  final groups = <FootprintRouteGroup>[];
  for (final currentTripId in requestedTripIds) {
    final route = mapRouteFootprints(
      routeCandidatesByTrip[currentTripId] ?? const [],
    );
    if (route.isEmpty) continue;
    groups.add(
      FootprintRouteGroup(
        tripId: currentTripId,
        footprints: route,
      ),
    );
  }
  return List<FootprintRouteGroup>.unmodifiable(groups);
}

int _compareRelationshipIssues(
  FootprintTripRelationshipIssue first,
  FootprintTripRelationshipIssue second,
) {
  final code = first.code.name.compareTo(second.code.name);
  if (code != 0) return code;
  final footprint =
      (first.footprintId ?? '').compareTo(second.footprintId ?? '');
  if (footprint != 0) return footprint;
  final trip = (first.tripId ?? '').compareTo(second.tripId ?? '');
  if (trip != 0) return trip;
  return first.claimTripIds.join('\u0000').compareTo(
        second.claimTripIds.join('\u0000'),
      );
}
