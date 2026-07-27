import 'dart:collection';

import '../../data/models/flexible_time.dart';

enum FootprintNavigationScopeKind { global, trip }

enum FootprintNavigationScopeOrigin {
  defaultGlobal,
  inferredTrip,
  explicitTrip,
}

class FootprintNavigationScope {
  const FootprintNavigationScope._({
    required this.kind,
    required this.label,
    required this.origin,
    required this.filterSignature,
    this.tripId,
  });

  factory FootprintNavigationScope.global() {
    return const FootprintNavigationScope._(
      kind: FootprintNavigationScopeKind.global,
      label: '全部足迹',
      origin: FootprintNavigationScopeOrigin.defaultGlobal,
      filterSignature: 'global',
    );
  }

  factory FootprintNavigationScope.trip({
    required String tripId,
    required String label,
    required FootprintNavigationScopeOrigin origin,
  }) {
    assert(origin != FootprintNavigationScopeOrigin.defaultGlobal);
    return FootprintNavigationScope._(
      kind: FootprintNavigationScopeKind.trip,
      tripId: tripId,
      label: label,
      origin: origin,
      filterSignature: 'trip:$tripId',
    );
  }

  final FootprintNavigationScopeKind kind;
  final String? tripId;
  final String label;
  final FootprintNavigationScopeOrigin origin;
  final String filterSignature;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'tripId': tripId,
        'label': label,
        'origin': origin.name,
        'filterSignature': filterSignature,
      };

  @override
  bool operator ==(Object other) {
    return other is FootprintNavigationScope &&
        other.kind == kind &&
        other.tripId == tripId &&
        other.label == label &&
        other.origin == origin &&
        other.filterSignature == filterSignature;
  }

  @override
  int get hashCode => Object.hash(kind, tripId, label, origin, filterSignature);
}

enum FootprintNavigationTimeGroup { dated, partialDate, unknown }

class FootprintNavigationSortKey {
  const FootprintNavigationSortKey({
    required this.group,
    required this.precision,
    this.year,
    this.month,
    this.day,
    this.exact,
    this.normalizedTitle,
  });

  final FootprintNavigationTimeGroup group;
  final TimePrecision precision;
  final int? year;
  final int? month;
  final int? day;
  final DateTime? exact;
  final String? normalizedTitle;

  Map<String, Object?> toJson() => {
        'group': group.name,
        'precision': precision.name,
        'year': year,
        'month': month,
        'day': day,
        'exact': exact?.toIso8601String(),
        'normalizedTitle': normalizedTitle,
      };
}

enum FootprintNavigationValidationCode {
  emptyFootprintId,
  duplicateFootprintId,
  emptyTripId,
  duplicateTripId,
  invalidCoordinate,
  invalidTime,
  missingTrip,
  tripMembershipMismatch,
  tripReferencesMissingFootprint,
  ambiguousTripClaim,
  invalidExplicitTrip,
}

class FootprintNavigationValidationIssue {
  FootprintNavigationValidationIssue({
    required this.code,
    this.footprintId,
    this.tripId,
    Iterable<String> claimTripIds = const [],
  }) : claimTripIds = List<String>.unmodifiable(claimTripIds);

  final FootprintNavigationValidationCode code;
  final String? footprintId;
  final String? tripId;
  final List<String> claimTripIds;

  Map<String, Object?> toJson() => {
        'code': code.name,
        'footprintId': footprintId,
        'tripId': tripId,
        'claimTripIds': claimTripIds,
      };
}

enum FootprintNavigationSelectionClearReason {
  notFound,
  invalidCoordinate,
  outsideScope,
  invalidIdentity,
}

enum FootprintNavigationDirectSelectionRejectionReason { outsideScope }

class FootprintNavigationResult {
  FootprintNavigationResult({
    required this.scope,
    required Iterable<String> orderedFootprintIds,
    required Map<String, FootprintNavigationTimeGroup> groupByFootprintId,
    required Map<String, FootprintNavigationSortKey> sortKeyByFootprintId,
    required this.currentFootprintId,
    required this.currentIndex,
    required Iterable<FootprintNavigationValidationIssue> diagnostics,
    this.currentSelectionClearReason,
    this.directSelectionRejectionReason,
  })  : orderedFootprintIds = List<String>.unmodifiable(orderedFootprintIds),
        groupByFootprintId = UnmodifiableMapView(Map.of(groupByFootprintId)),
        sortKeyByFootprintId =
            UnmodifiableMapView(Map.of(sortKeyByFootprintId)),
        diagnostics =
            List<FootprintNavigationValidationIssue>.unmodifiable(diagnostics);

  final FootprintNavigationScope scope;
  final List<String> orderedFootprintIds;
  final Map<String, FootprintNavigationTimeGroup> groupByFootprintId;
  final Map<String, FootprintNavigationSortKey> sortKeyByFootprintId;
  final String? currentFootprintId;
  final int? currentIndex;
  final List<FootprintNavigationValidationIssue> diagnostics;
  final FootprintNavigationSelectionClearReason? currentSelectionClearReason;
  final FootprintNavigationDirectSelectionRejectionReason?
      directSelectionRejectionReason;

  int get totalCount => orderedFootprintIds.length;

  String? get previousFootprintId {
    final index = currentIndex;
    if (index == null || index <= 0) return null;
    return orderedFootprintIds[index - 1];
  }

  String? get nextFootprintId {
    final index = currentIndex;
    if (index == null || index >= orderedFootprintIds.length - 1) return null;
    return orderedFootprintIds[index + 1];
  }

  bool get isFirst => currentIndex == 0;

  bool get isLast =>
      currentIndex != null && currentIndex == orderedFootprintIds.length - 1;

  FootprintNavigationTimeGroup? get currentTimeGroup {
    final id = currentFootprintId;
    return id == null ? null : groupByFootprintId[id];
  }

  Map<String, Object?> toJson() => {
        'scope': scope.toJson(),
        'orderedFootprintIds': orderedFootprintIds,
        'groupByFootprintId': {
          for (final entry in groupByFootprintId.entries)
            entry.key: entry.value.name,
        },
        'sortKeyByFootprintId': {
          for (final entry in sortKeyByFootprintId.entries)
            entry.key: entry.value.toJson(),
        },
        'currentFootprintId': currentFootprintId,
        'currentIndex': currentIndex,
        'totalCount': totalCount,
        'currentSelectionClearReason': currentSelectionClearReason?.name,
        'directSelectionRejectionReason': directSelectionRejectionReason?.name,
        'diagnostics': [
          for (final issue in diagnostics) issue.toJson(),
        ],
      };
}
