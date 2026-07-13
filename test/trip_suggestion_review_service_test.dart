import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/trip_suggestion_review_service.dart';
import 'package:travel_mate/core/services/trip_suggestion_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

void main() {
  const service = TripSuggestionReviewService();

  Footprint footprint(
    String id, {
    TimePrecision precision = TimePrecision.date,
    int year = 2026,
    int? month = 2,
    int? day = 1,
    DateTime? exact,
    String? city = '丽江',
    String? region = '云南',
    String? country = '中国',
    String? tripId,
  }) {
    return Footprint(
      id: id,
      name: id,
      lat: 26.87,
      lng: 100.23,
      city: city,
      region: region,
      country: country,
      tripId: tripId,
      visitedAt: exact,
      timePrecision: exact == null ? precision : TimePrecision.exact,
      visitedYear: year,
      visitedMonth: month,
      visitedDay: day,
    );
  }

  TripSuggestion suggestion({
    List<String> ordered = const [],
    List<String> unordered = const [],
  }) {
    return TripSuggestion(
      id: 'suggestion:${[...ordered, ...unordered].join('|')}',
      footprintIds: [...ordered, ...unordered],
      defaultTitle: '2026年2月 · 云南旅行',
      startDate: null,
      endDate: null,
      timeLabel: '2026年2月',
      placeSequence: const [],
      unorderedPlaces: const [],
      orderedFootprintIds: ordered,
      unorderedFootprintIds: unordered,
      reasons: const [],
    );
  }

  Matcher reviewError(TripSuggestionReviewError error) {
    return isA<TripSuggestionReviewException>().having(
      (value) => value.error,
      'error',
      error,
    );
  }

  test('year-month selection requires an explicit real date range', () {
    final items = [
      footprint(
        'month-a',
        precision: TimePrecision.yearMonth,
        day: null,
      ),
      footprint(
        'month-b',
        precision: TimePrecision.yearMonth,
        day: null,
      ),
    ];

    expect(
      () => service.confirm(
        suggestion: suggestion(unordered: const ['month-a', 'month-b']),
        currentFootprints: items,
        selectedFootprintIds: const ['month-a', 'month-b'],
        title: '云南旅行',
      ),
      throwsA(
        reviewError(TripSuggestionReviewError.explicitDateRangeRequired),
      ),
    );
  });

  test('explicit range is used exactly for a year-month selection', () {
    final items = [
      footprint(
        'month-a',
        precision: TimePrecision.yearMonth,
        day: null,
        city: '大理',
      ),
      footprint(
        'month-b',
        precision: TimePrecision.yearMonth,
        day: null,
        city: '丽江',
      ),
    ];

    final confirmation = service.confirm(
      suggestion: suggestion(unordered: const ['month-a', 'month-b']),
      currentFootprints: items,
      selectedFootprintIds: const ['month-a', 'month-b'],
      title: '  云南旅行  ',
      explicitStartDate: DateTime(2026, 2, 10, 18),
      explicitEndDate: DateTime(2026, 2, 18, 9),
    );

    expect(confirmation.title, '云南旅行');
    expect(confirmation.startDate, DateTime(2026, 2, 10));
    expect(confirmation.endDate, DateTime(2026, 2, 18));
    expect(confirmation.usedExplicitDateRange, isTrue);
    expect(confirmation.destinations, ['大理', '丽江']);
  });

  test('date and exact selection derives only its real calendar boundaries',
      () {
    final items = [
      footprint('first', day: 3, city: '大理'),
      footprint(
        'second',
        exact: DateTime(2026, 2, 6, 16, 35),
        day: 6,
        city: '丽江',
      ),
      footprint('third', day: 9, city: '丽江'),
    ];

    final confirmation = service.confirm(
      suggestion: suggestion(ordered: const ['first', 'second', 'third']),
      currentFootprints: items,
      selectedFootprintIds: const ['second', 'third'],
      title: '丽江短途',
    );

    expect(confirmation.footprintIds, ['second', 'third']);
    expect(confirmation.startDate, DateTime(2026, 2, 6));
    expect(confirmation.endDate, DateTime(2026, 2, 9));
    expect(confirmation.usedExplicitDateRange, isFalse);
  });

  test('invalid explicit end date is rejected', () {
    final items = [
      footprint(
        'month-a',
        precision: TimePrecision.yearMonth,
        day: null,
      ),
      footprint(
        'month-b',
        precision: TimePrecision.yearMonth,
        day: null,
      ),
    ];

    expect(
      () => service.confirm(
        suggestion: suggestion(unordered: const ['month-a', 'month-b']),
        currentFootprints: items,
        selectedFootprintIds: const ['month-a', 'month-b'],
        title: '云南旅行',
        explicitStartDate: DateTime(2026, 2, 20),
        explicitEndDate: DateTime(2026, 2, 10),
      ),
      throwsA(reviewError(TripSuggestionReviewError.invalidDateRange)),
    );
  });

  test('requires a title and at least two selected footprints', () {
    final items = [footprint('first'), footprint('second', day: 2)];
    final draft = suggestion(ordered: const ['first', 'second']);

    expect(
      () => service.confirm(
        suggestion: draft,
        currentFootprints: items,
        selectedFootprintIds: const ['first', 'second'],
        title: '   ',
      ),
      throwsA(reviewError(TripSuggestionReviewError.titleRequired)),
    );
    expect(
      () => service.confirm(
        suggestion: draft,
        currentFootprints: items,
        selectedFootprintIds: const ['first'],
        title: '旅行',
      ),
      throwsA(reviewError(TripSuggestionReviewError.tooFewFootprints)),
    );
  });

  test('rejects a footprint newly linked after suggestion generation', () {
    final items = [footprint('first'), footprint('second', day: 2)];
    final existing = Trip(
      id: 'formal',
      title: '正式行程',
      startDate: DateTime(2026, 2, 1),
      endDate: DateTime(2026, 2, 2),
      footprintIds: const ['second'],
    );

    expect(
      () => service.confirm(
        suggestion: suggestion(ordered: const ['first', 'second']),
        currentFootprints: items,
        selectedFootprintIds: const ['first', 'second'],
        title: '旅行',
        existingTrips: [existing],
      ),
      throwsA(reviewError(TripSuggestionReviewError.footprintAlreadyLinked)),
    );
  });

  test('never accepts year-only or unknown time as a hidden fallback', () {
    final items = [
      footprint(
        'year',
        precision: TimePrecision.year,
        month: null,
        day: null,
      ),
      footprint(
        'unknown',
        precision: TimePrecision.unknown,
        month: null,
        day: null,
      ),
    ];

    expect(
      () => service.confirm(
        suggestion: suggestion(ordered: const ['year', 'unknown']),
        currentFootprints: items,
        selectedFootprintIds: const ['year', 'unknown'],
        title: '旅行',
      ),
      throwsA(reviewError(TripSuggestionReviewError.unsupportedTime)),
    );
  });
}
