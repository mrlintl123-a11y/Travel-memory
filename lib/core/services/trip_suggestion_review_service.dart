import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/trip.dart';
import '../../data/repositories/trip_repository.dart';
import 'footprint_route_service.dart';
import 'trip_suggestion_service.dart';

enum TripSuggestionReviewError {
  titleRequired,
  tooFewFootprints,
  footprintUnavailable,
  footprintAlreadyLinked,
  unsupportedTime,
  explicitDateRangeRequired,
  invalidDateRange,
}

extension TripSuggestionReviewErrorMessage on TripSuggestionReviewError {
  String get message => switch (this) {
        TripSuggestionReviewError.titleRequired => '请输入行程名称',
        TripSuggestionReviewError.tooFewFootprints => '至少保留 2 个足迹',
        TripSuggestionReviewError.footprintUnavailable =>
          '部分足迹已不存在或定位无效，请刷新后重试',
        TripSuggestionReviewError.footprintAlreadyLinked =>
          '部分足迹已经加入正式行程，请刷新建议后重试',
        TripSuggestionReviewError.unsupportedTime =>
          '所选足迹包含仅年份或时间未知记录，不能自动确认行程日期',
        TripSuggestionReviewError.explicitDateRangeRequired =>
          '所选足迹包含仅年月记录，请手动确认真实行程日期范围',
        TripSuggestionReviewError.invalidDateRange => '行程结束日期不能早于开始日期',
      };
}

class TripSuggestionReviewException implements Exception {
  const TripSuggestionReviewException(this.error);

  final TripSuggestionReviewError error;

  @override
  String toString() => error.message;
}

/// User-confirmed values ready for the existing TripRepository workflow.
class TripSuggestionConfirmation {
  const TripSuggestionConfirmation({
    required this.title,
    required this.footprintIds,
    required this.startDate,
    required this.endDate,
    required this.destinations,
    required this.usedExplicitDateRange,
  });

  final String title;
  final List<String> footprintIds;
  final DateTime startDate;
  final DateTime endDate;
  final List<String> destinations;
  final bool usedExplicitDateRange;
}

/// The only write boundary for a reviewed trip suggestion.
///
/// Building, viewing, editing or ignoring a suggestion never calls this
/// service. A formal trip is created only after the review dialog produces a
/// [TripSuggestionConfirmation].
class TripSuggestionCommitService {
  const TripSuggestionCommitService();

  Future<Trip> createConfirmedTrip({
    required TripSuggestionConfirmation confirmation,
    required TripRepository tripRepository,
  }) async {
    final created = await tripRepository.create(
      Trip(
        id: '',
        title: confirmation.title,
        startDate: confirmation.startDate,
        endDate: confirmation.endDate,
        status: TripStatus.finished,
        destinations: confirmation.destinations,
        footprintIds: confirmation.footprintIds,
      ),
    );
    await tripRepository.addFootprints(
      created.id,
      confirmation.footprintIds,
    );
    return tripRepository.getById(created.id) ?? created;
  }
}

/// Validates a reviewed suggestion without reading or writing a repository.
class TripSuggestionReviewService {
  const TripSuggestionReviewService({this.minimumFootprints = 2})
      : assert(minimumFootprints >= 2);

  final int minimumFootprints;

  bool requiresExplicitDateRange(Iterable<Footprint> selected) {
    return selected.any(
      (item) => item.visitTime.precision == TimePrecision.yearMonth,
    );
  }

  TripSuggestionConfirmation confirm({
    required TripSuggestion suggestion,
    required Iterable<Footprint> currentFootprints,
    required Iterable<String> selectedFootprintIds,
    required String title,
    Iterable<Trip> existingTrips = const [],
    DateTime? explicitStartDate,
    DateTime? explicitEndDate,
  }) {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.titleRequired,
      );
    }

    final allowedIds = suggestion.footprintIds.toSet();
    final requestedIds = selectedFootprintIds.toSet();
    if (requestedIds.length < minimumFootprints) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.tooFewFootprints,
      );
    }
    if (!allowedIds.containsAll(requestedIds)) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.footprintUnavailable,
      );
    }

    final byId = <String, Footprint>{
      for (final footprint in currentFootprints) footprint.id: footprint,
    };
    final orderedIds = <String>[
      for (final id in suggestion.orderedFootprintIds)
        if (requestedIds.contains(id)) id,
      for (final id in suggestion.unorderedFootprintIds)
        if (requestedIds.contains(id)) id,
    ];
    final selected = <Footprint>[];
    for (final id in orderedIds) {
      final footprint = byId[id];
      if (footprint == null || !hasValidFootprintLocation(footprint)) {
        throw const TripSuggestionReviewException(
          TripSuggestionReviewError.footprintUnavailable,
        );
      }
      selected.add(footprint);
    }
    if (selected.length < minimumFootprints) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.tooFewFootprints,
      );
    }

    final linkedFromTrips = <String>{
      for (final trip in existingTrips) ...trip.footprintIds,
    };
    if (selected.any(
      (item) =>
          _clean(item.tripId) != null || linkedFromTrips.contains(item.id),
    )) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.footprintAlreadyLinked,
      );
    }

    if (selected.any(
      (item) =>
          item.visitTime.precision == TimePrecision.year ||
          item.visitTime.precision == TimePrecision.unknown,
    )) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.unsupportedTime,
      );
    }

    final needsExplicitRange = requiresExplicitDateRange(selected);
    late final DateTime startDate;
    late final DateTime endDate;
    if (needsExplicitRange) {
      if (explicitStartDate == null || explicitEndDate == null) {
        throw const TripSuggestionReviewException(
          TripSuggestionReviewError.explicitDateRangeRequired,
        );
      }
      startDate = _dateOnly(explicitStartDate);
      endDate = _dateOnly(explicitEndDate);
    } else {
      final precise = selected.where((item) {
        return item.visitTime.precision == TimePrecision.date ||
            item.visitTime.precision == TimePrecision.exact;
      }).toList()
        ..sort((a, b) => _knownDate(a).compareTo(_knownDate(b)));
      if (precise.length != selected.length || precise.isEmpty) {
        throw const TripSuggestionReviewException(
          TripSuggestionReviewError.unsupportedTime,
        );
      }
      startDate = _knownDate(precise.first);
      endDate = _knownDate(precise.last);
    }
    if (endDate.isBefore(startDate)) {
      throw const TripSuggestionReviewException(
        TripSuggestionReviewError.invalidDateRange,
      );
    }

    return TripSuggestionConfirmation(
      title: normalizedTitle,
      footprintIds: List.unmodifiable(orderedIds),
      startDate: startDate,
      endDate: endDate,
      destinations: List.unmodifiable(_destinations(selected)),
      usedExplicitDateRange: needsExplicitRange,
    );
  }

  DateTime _knownDate(Footprint footprint) {
    final time = footprint.visitTime;
    if (time.precision == TimePrecision.exact) {
      final exact = time.exact!;
      return DateTime(exact.year, exact.month, exact.day);
    }
    return DateTime(time.year!, time.month!, time.day!);
  }

  DateTime _dateOnly(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }

  List<String> _destinations(Iterable<Footprint> footprints) {
    final result = <String>[];
    final seen = <String>{};
    for (final footprint in footprints) {
      final value = _clean(footprint.city) ??
          _clean(footprint.administrativeArea ?? footprint.region) ??
          _clean(footprint.country) ??
          _nonPlaceholderName(footprint.name);
      if (value == null) continue;
      if (seen.add(value.toLowerCase())) result.add(value);
    }
    return result;
  }

  String? _nonPlaceholderName(String value) {
    final normalized = _clean(value);
    if (normalized == null ||
        normalized == '照片足迹' ||
        RegExp(r'^旅行照片\s*\d+$').hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  String? _clean(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }
}
