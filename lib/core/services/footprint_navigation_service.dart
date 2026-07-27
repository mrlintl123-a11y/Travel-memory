import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/trip.dart';
import 'footprint_catalog_service.dart';
import 'footprint_navigation_models.dart';
import 'footprint_route_service.dart';

class FootprintNavigationService {
  const FootprintNavigationService();

  /// Starts a new selection session and resolves scope exactly once.
  FootprintNavigationResult startSession({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    String? selectedFootprintId,
    String? explicitTripId,
  }) {
    final data = _NavigationData.build(footprints, trips);
    final diagnostics = [...data.diagnostics];
    final scope = _resolveNewScope(
      data,
      selectedFootprintId: selectedFootprintId,
      explicitTripId: explicitTripId,
      diagnostics: diagnostics,
    );
    return _buildResult(
      data,
      scope: scope,
      requestedCurrentId: selectedFootprintId,
      diagnostics: diagnostics,
    );
  }

  /// Rebuilds ordering within an established scope without inferring a new one.
  ///
  /// Previous/Next navigation should use this method (or use the adjacent IDs
  /// already exposed by [FootprintNavigationResult]).
  FootprintNavigationResult rebuildInScope({
    required FootprintNavigationScope scope,
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    String? currentFootprintId,
  }) {
    final data = _NavigationData.build(footprints, trips);
    final diagnostics = [...data.diagnostics];
    return _buildResult(
      data,
      scope: _preserveScope(
        scope,
        data,
        diagnostics,
      ),
      requestedCurrentId: currentFootprintId,
      diagnostics: diagnostics,
    );
  }

  /// Coordinates selection identity and scope after repository data changes.
  ///
  /// [explicitTripId] is an explicit replacement request. Omitting it
  /// preserves an existing explicit scope. Clearing an explicit filter starts
  /// a new session through [startSession].
  FootprintNavigationResult reconcileAfterRefresh({
    required FootprintNavigationScope existingScope,
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    String? currentFootprintId,
    String? explicitTripId,
  }) {
    final data = _NavigationData.build(footprints, trips);
    final diagnostics = [...data.diagnostics];
    final scope = _scopeAfterRefresh(
      data,
      existingScope: existingScope,
      currentFootprintId: currentFootprintId,
      explicitTripId: explicitTripId,
      diagnostics: diagnostics,
    );
    return _buildResult(
      data,
      scope: scope,
      requestedCurrentId: currentFootprintId,
      diagnostics: diagnostics,
    );
  }

  /// Handles a direct marker selection.
  ///
  /// An in-scope click preserves the current scope. An out-of-scope click
  /// starts a new session. Previous/Next must not call this method.
  FootprintNavigationResult resolveScopeForDirectSelection({
    required FootprintNavigationScope currentScope,
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
    required String selectedFootprintId,
    String? currentFootprintId,
    String? explicitTripId,
  }) {
    final data = _NavigationData.build(footprints, trips);
    final diagnostics = [...data.diagnostics];
    var stableScope = currentScope;
    if (explicitTripId != null) {
      final replacementScope = _validExplicitScope(
        data,
        explicitTripId,
        diagnostics,
      );
      if (replacementScope != null) {
        stableScope = replacementScope;
      } else if (currentScope.origin !=
          FootprintNavigationScopeOrigin.explicitTrip) {
        stableScope = FootprintNavigationScope.global();
      }
    }
    stableScope = _preserveScope(stableScope, data, diagnostics);

    final inCurrentScope = _idsInScope(data, stableScope)
        .any((footprint) => footprint.id == selectedFootprintId);
    if (stableScope.origin == FootprintNavigationScopeOrigin.explicitTrip) {
      if (inCurrentScope) {
        return _buildResult(
          data,
          scope: stableScope,
          requestedCurrentId: selectedFootprintId,
          diagnostics: diagnostics,
        );
      }
      return _buildResult(
        data,
        scope: stableScope,
        requestedCurrentId: currentFootprintId,
        diagnostics: diagnostics,
        directSelectionRejectionReason:
            FootprintNavigationDirectSelectionRejectionReason.outsideScope,
      );
    }

    if (inCurrentScope) {
      return _buildResult(
        data,
        scope: stableScope,
        requestedCurrentId: selectedFootprintId,
        diagnostics: diagnostics,
      );
    }

    final selected = data.navigableFootprintsById[selectedFootprintId];
    if (selected == null) {
      return _buildResult(
        data,
        scope: stableScope,
        requestedCurrentId: selectedFootprintId,
        diagnostics: diagnostics,
      );
    }
    final newScope = _resolveNewScope(
      data,
      selectedFootprintId: selectedFootprintId,
      diagnostics: diagnostics,
    );
    return _buildResult(
      data,
      scope: newScope,
      requestedCurrentId: selectedFootprintId,
      diagnostics: diagnostics,
    );
  }

  FootprintNavigationScope _resolveNewScope(
    _NavigationData data, {
    required String? selectedFootprintId,
    String? explicitTripId,
    required List<FootprintNavigationValidationIssue> diagnostics,
  }) {
    final explicitScope = _validExplicitScope(
      data,
      explicitTripId,
      diagnostics,
    );
    if (explicitScope != null) return explicitScope;

    if (selectedFootprintId != null &&
        data.navigableFootprintsById.containsKey(selectedFootprintId)) {
      final tripId = data.tripByFootprintId[selectedFootprintId];
      final trip = tripId == null ? null : data.validTripsById[tripId];
      if (trip != null) {
        return _tripScope(
          trip,
          FootprintNavigationScopeOrigin.inferredTrip,
        );
      }
    }
    return FootprintNavigationScope.global();
  }

  FootprintNavigationScope? _validExplicitScope(
    _NavigationData data,
    String? explicitTripId,
    List<FootprintNavigationValidationIssue> diagnostics,
  ) {
    if (explicitTripId == null) return null;
    final trip = data.validTripsById[explicitTripId];
    if (trip == null) {
      diagnostics.add(
        FootprintNavigationValidationIssue(
          code: FootprintNavigationValidationCode.invalidExplicitTrip,
          tripId: explicitTripId,
        ),
      );
      return null;
    }
    return _tripScope(
      trip,
      FootprintNavigationScopeOrigin.explicitTrip,
    );
  }

  FootprintNavigationScope _scopeAfterRefresh(
    _NavigationData data, {
    required FootprintNavigationScope existingScope,
    required String? currentFootprintId,
    required String? explicitTripId,
    required List<FootprintNavigationValidationIssue> diagnostics,
  }) {
    if (explicitTripId != null) {
      final replacementScope = _validExplicitScope(
        data,
        explicitTripId,
        diagnostics,
      );
      if (replacementScope != null) return replacementScope;
      if (existingScope.origin == FootprintNavigationScopeOrigin.explicitTrip) {
        return _preserveScope(existingScope, data, diagnostics);
      }
      return _resolveNewScope(
        data,
        selectedFootprintId: currentFootprintId,
        diagnostics: diagnostics,
      );
    }

    if (existingScope.origin == FootprintNavigationScopeOrigin.explicitTrip) {
      return _preserveScope(
        existingScope,
        data,
        diagnostics,
      );
    }
    if (existingScope.kind == FootprintNavigationScopeKind.global) {
      return FootprintNavigationScope.global();
    }

    if (existingScope.origin == FootprintNavigationScopeOrigin.inferredTrip) {
      final currentIsNavigable = currentFootprintId != null &&
          data.navigableFootprintsById.containsKey(currentFootprintId);
      if (currentIsNavigable) {
        final currentTripId = data.tripByFootprintId[currentFootprintId];
        final currentTrip =
            currentTripId == null ? null : data.validTripsById[currentTripId];
        if (currentTrip != null && currentTripId != existingScope.tripId) {
          return _tripScope(
            currentTrip,
            FootprintNavigationScopeOrigin.inferredTrip,
          );
        }
      }
      final existingTrip = data.validTripsById[existingScope.tripId];
      if (existingTrip == null) return FootprintNavigationScope.global();
      return _tripScope(
        existingTrip,
        FootprintNavigationScopeOrigin.inferredTrip,
      );
    }
    return _preserveScope(existingScope, data, diagnostics);
  }

  FootprintNavigationScope _preserveScope(
    FootprintNavigationScope scope,
    _NavigationData data,
    List<FootprintNavigationValidationIssue> diagnostics,
  ) {
    if (scope.kind == FootprintNavigationScopeKind.global) {
      return FootprintNavigationScope.global();
    }
    final trip = data.validTripsById[scope.tripId];
    if (trip != null) return _tripScope(trip, scope.origin);
    if (scope.origin == FootprintNavigationScopeOrigin.explicitTrip) {
      final alreadyReported = diagnostics.any(
        (issue) =>
            issue.code ==
                FootprintNavigationValidationCode.invalidExplicitTrip &&
            issue.tripId == scope.tripId,
      );
      if (!alreadyReported) {
        diagnostics.add(
          FootprintNavigationValidationIssue(
            code: FootprintNavigationValidationCode.invalidExplicitTrip,
            tripId: scope.tripId,
          ),
        );
      }
    }
    return scope;
  }

  FootprintNavigationScope _tripScope(
    Trip trip,
    FootprintNavigationScopeOrigin origin,
  ) {
    final title = trip.title.trim();
    return FootprintNavigationScope.trip(
      tripId: trip.id,
      label: title.isEmpty ? '未命名行程' : title,
      origin: origin,
    );
  }

  FootprintNavigationResult _buildResult(
    _NavigationData data, {
    required FootprintNavigationScope scope,
    required String? requestedCurrentId,
    required Iterable<FootprintNavigationValidationIssue> diagnostics,
    FootprintNavigationDirectSelectionRejectionReason?
        directSelectionRejectionReason,
  }) {
    final entries = [
      for (final footprint in _idsInScope(data, scope))
        _NavigationEntry.fromFootprint(footprint),
    ]..sort(_compareEntries);
    final ids = [for (final entry in entries) entry.footprint.id];
    final groups = {
      for (final entry in entries) entry.footprint.id: entry.sortKey.group,
    };
    final sortKeys = {
      for (final entry in entries) entry.footprint.id: entry.sortKey,
    };

    String? currentId;
    int? currentIndex;
    FootprintNavigationSelectionClearReason? clearReason;
    if (requestedCurrentId != null) {
      if (data.invalidFootprintIds.contains(requestedCurrentId)) {
        clearReason = FootprintNavigationSelectionClearReason.invalidIdentity;
      } else if (!data.allUniqueFootprintsById
          .containsKey(requestedCurrentId)) {
        clearReason = FootprintNavigationSelectionClearReason.notFound;
      } else if (!data.navigableFootprintsById
          .containsKey(requestedCurrentId)) {
        clearReason = FootprintNavigationSelectionClearReason.invalidCoordinate;
      } else {
        final index = ids.indexOf(requestedCurrentId);
        if (index < 0) {
          clearReason = FootprintNavigationSelectionClearReason.outsideScope;
        } else {
          currentId = requestedCurrentId;
          currentIndex = index;
        }
      }
    }

    final sortedDiagnostics = diagnostics.toList()..sort(_compareDiagnostics);
    return FootprintNavigationResult(
      scope: scope,
      orderedFootprintIds: ids,
      groupByFootprintId: groups,
      sortKeyByFootprintId: sortKeys,
      currentFootprintId: currentId,
      currentIndex: currentIndex,
      currentSelectionClearReason: clearReason,
      directSelectionRejectionReason: directSelectionRejectionReason,
      diagnostics: sortedDiagnostics,
    );
  }

  Iterable<Footprint> _idsInScope(
    _NavigationData data,
    FootprintNavigationScope scope,
  ) sync* {
    for (final footprint in data.navigableFootprintsById.values) {
      if (scope.kind == FootprintNavigationScopeKind.global ||
          data.tripByFootprintId[footprint.id] == scope.tripId) {
        yield footprint;
      }
    }
  }
}

class _NavigationEntry {
  const _NavigationEntry({
    required this.footprint,
    required this.sortKey,
  });

  factory _NavigationEntry.fromFootprint(Footprint footprint) {
    final time = footprint.visitTime;
    final group = switch (time.precision) {
      TimePrecision.exact ||
      TimePrecision.date =>
        FootprintNavigationTimeGroup.dated,
      TimePrecision.yearMonth ||
      TimePrecision.year =>
        FootprintNavigationTimeGroup.partialDate,
      TimePrecision.unknown => FootprintNavigationTimeGroup.unknown,
    };
    final normalizedTitle = group == FootprintNavigationTimeGroup.unknown
        ? _normalizedDisplayTitle(footprint)
        : null;
    return _NavigationEntry(
      footprint: footprint,
      sortKey: FootprintNavigationSortKey(
        group: group,
        precision: time.precision,
        year: time.year,
        month: time.month,
        day: time.day,
        exact: time.exact,
        normalizedTitle: normalizedTitle,
      ),
    );
  }

  final Footprint footprint;
  final FootprintNavigationSortKey sortKey;
}

int _compareEntries(_NavigationEntry first, _NavigationEntry second) {
  final groupComparison =
      first.sortKey.group.index.compareTo(second.sortKey.group.index);
  if (groupComparison != 0) return groupComparison;

  final comparison = switch (first.sortKey.group) {
    FootprintNavigationTimeGroup.dated => _compareDated(first, second),
    FootprintNavigationTimeGroup.partialDate => _comparePartial(first, second),
    FootprintNavigationTimeGroup.unknown => _compareUnknown(first, second),
  };
  return comparison != 0
      ? comparison
      : first.footprint.id.compareTo(second.footprint.id);
}

int _compareDated(_NavigationEntry first, _NavigationEntry second) {
  for (final comparison in [
    first.sortKey.year!.compareTo(second.sortKey.year!),
    first.sortKey.month!.compareTo(second.sortKey.month!),
    first.sortKey.day!.compareTo(second.sortKey.day!),
  ]) {
    if (comparison != 0) return comparison;
  }
  final firstIsDate = first.sortKey.precision == TimePrecision.date;
  final secondIsDate = second.sortKey.precision == TimePrecision.date;
  if (firstIsDate != secondIsDate) return firstIsDate ? -1 : 1;
  if (!firstIsDate) {
    final comparison = first.sortKey.exact!.compareTo(second.sortKey.exact!);
    if (comparison != 0) return comparison;
  }
  return 0;
}

int _comparePartial(_NavigationEntry first, _NavigationEntry second) {
  final yearComparison = first.sortKey.year!.compareTo(second.sortKey.year!);
  if (yearComparison != 0) return yearComparison;
  final firstMonth = first.sortKey.month;
  final secondMonth = second.sortKey.month;
  if (firstMonth == null) return secondMonth == null ? 0 : 1;
  if (secondMonth == null) return -1;
  return firstMonth.compareTo(secondMonth);
}

int _compareUnknown(_NavigationEntry first, _NavigationEntry second) {
  return first.sortKey.normalizedTitle!
      .compareTo(second.sortKey.normalizedTitle!);
}

String _normalizedDisplayTitle(Footprint footprint) {
  final title =
      const FootprintCatalogService().buildItem(footprint).displayTitle.trim();
  try {
    return unorm.nfc(title.toLowerCase());
  } on Object {
    return title.toLowerCase();
  }
}

int _compareDiagnostics(
  FootprintNavigationValidationIssue first,
  FootprintNavigationValidationIssue second,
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

class _NavigationData {
  const _NavigationData({
    required this.allUniqueFootprintsById,
    required this.navigableFootprintsById,
    required this.invalidFootprintIds,
    required this.validTripsById,
    required this.tripByFootprintId,
    required this.diagnostics,
  });

  factory _NavigationData.build(
    Iterable<Footprint> footprints,
    Iterable<Trip> trips,
  ) {
    final relationshipIndex = FootprintTripRelationshipIndex.build(
      footprints: footprints,
      trips: trips,
    );
    final diagnostics = [
      for (final issue in relationshipIndex.issues)
        FootprintNavigationValidationIssue(
          code: _navigationCodeForRelationshipIssue(issue.code),
          footprintId: issue.footprintId,
          tripId: issue.tripId,
          claimTripIds: issue.claimTripIds,
        ),
    ];
    final navigableFootprintsById = <String, Footprint>{};
    for (final footprint in relationshipIndex.uniqueFootprintsById.values) {
      if (hasValidFootprintLocation(footprint)) {
        navigableFootprintsById[footprint.id] = footprint;
      } else {
        diagnostics.add(
          FootprintNavigationValidationIssue(
            code: FootprintNavigationValidationCode.invalidCoordinate,
            footprintId: footprint.id,
          ),
        );
      }
      if (footprint.timePrecision != TimePrecision.unknown &&
          footprint.visitTime.precision == TimePrecision.unknown) {
        diagnostics.add(
          FootprintNavigationValidationIssue(
            code: FootprintNavigationValidationCode.invalidTime,
            footprintId: footprint.id,
          ),
        );
      }
    }

    diagnostics.sort(_compareDiagnostics);
    return _NavigationData(
      allUniqueFootprintsById: relationshipIndex.uniqueFootprintsById,
      navigableFootprintsById: navigableFootprintsById,
      invalidFootprintIds: relationshipIndex.invalidFootprintIds,
      validTripsById: relationshipIndex.validTripsById,
      tripByFootprintId: relationshipIndex.validTripIdByFootprintId,
      diagnostics: diagnostics,
    );
  }

  final Map<String, Footprint> allUniqueFootprintsById;
  final Map<String, Footprint> navigableFootprintsById;
  final Set<String> invalidFootprintIds;
  final Map<String, Trip> validTripsById;
  final Map<String, String> tripByFootprintId;
  final List<FootprintNavigationValidationIssue> diagnostics;
}

FootprintNavigationValidationCode _navigationCodeForRelationshipIssue(
  FootprintTripRelationshipIssueCode code,
) {
  return switch (code) {
    FootprintTripRelationshipIssueCode.emptyFootprintId =>
      FootprintNavigationValidationCode.emptyFootprintId,
    FootprintTripRelationshipIssueCode.duplicateFootprintId =>
      FootprintNavigationValidationCode.duplicateFootprintId,
    FootprintTripRelationshipIssueCode.emptyTripId =>
      FootprintNavigationValidationCode.emptyTripId,
    FootprintTripRelationshipIssueCode.duplicateTripId =>
      FootprintNavigationValidationCode.duplicateTripId,
    FootprintTripRelationshipIssueCode.missingTrip =>
      FootprintNavigationValidationCode.missingTrip,
    FootprintTripRelationshipIssueCode.tripMembershipMismatch =>
      FootprintNavigationValidationCode.tripMembershipMismatch,
    FootprintTripRelationshipIssueCode.tripReferencesMissingFootprint =>
      FootprintNavigationValidationCode.tripReferencesMissingFootprint,
    FootprintTripRelationshipIssueCode.ambiguousTripClaim =>
      FootprintNavigationValidationCode.ambiguousTripClaim,
  };
}
