enum TimePrecision { unknown, year, yearMonth, date, exact }

class FlexibleTime {
  const FlexibleTime._({
    required this.precision,
    this.year,
    this.month,
    this.day,
    this.exact,
  });

  const FlexibleTime.unknown() : this._(precision: TimePrecision.unknown);

  factory FlexibleTime.year(int year) {
    if (!_validYear(year)) return const FlexibleTime.unknown();
    return FlexibleTime._(precision: TimePrecision.year, year: year);
  }

  factory FlexibleTime.yearMonth(int year, int month) {
    if (!_validYear(year) || !_validMonth(month)) {
      return const FlexibleTime.unknown();
    }
    return FlexibleTime._(
      precision: TimePrecision.yearMonth,
      year: year,
      month: month,
    );
  }

  factory FlexibleTime.date(int year, int month, int day) {
    if (!_validDate(year, month, day)) {
      return const FlexibleTime.unknown();
    }
    return FlexibleTime._(
      precision: TimePrecision.date,
      year: year,
      month: month,
      day: day,
    );
  }

  factory FlexibleTime.exact(DateTime value) {
    return FlexibleTime._(
      precision: TimePrecision.exact,
      year: value.year,
      month: value.month,
      day: value.day,
      exact: value,
    );
  }

  factory FlexibleTime.fromStored({
    TimePrecision? precision,
    int? year,
    int? month,
    int? day,
    DateTime? exact,
  }) {
    final effectivePrecision = precision ??
        (exact == null ? TimePrecision.unknown : TimePrecision.exact);
    return switch (effectivePrecision) {
      TimePrecision.unknown => const FlexibleTime.unknown(),
      TimePrecision.year =>
        year == null ? const FlexibleTime.unknown() : FlexibleTime.year(year),
      TimePrecision.yearMonth => year == null || month == null
          ? const FlexibleTime.unknown()
          : FlexibleTime.yearMonth(year, month),
      TimePrecision.date => year == null || month == null || day == null
          ? const FlexibleTime.unknown()
          : FlexibleTime.date(year, month, day),
      TimePrecision.exact => exact == null
          ? const FlexibleTime.unknown()
          : FlexibleTime.exact(exact),
    };
  }

  final TimePrecision precision;
  final int? year;
  final int? month;
  final int? day;
  final DateTime? exact;

  bool get isKnown => precision != TimePrecision.unknown;
  bool get isExact => precision == TimePrecision.exact;
  bool get needsMoreDetail => precision != TimePrecision.exact;

  /// Only a real date or exact time provides an honest route order.
  bool get isRouteOrderable =>
      precision == TimePrecision.date || precision == TimePrecision.exact;

  String get label => switch (precision) {
        TimePrecision.unknown => '时间未知',
        TimePrecision.year => '$year年',
        TimePrecision.yearMonth => '$year年$month月',
        TimePrecision.date => '$year年$month月$day日',
        TimePrecision.exact => '${exact!.year}年${exact!.month}月${exact!.day}日 '
            '${_twoDigits(exact!.hour)}:${_twoDigits(exact!.minute)}',
      };

  static int compare(
    FlexibleTime first,
    FlexibleTime second, {
    bool descending = false,
  }) {
    if (!first.isKnown && !second.isKnown) return 0;
    if (!first.isKnown) return 1;
    if (!second.isKnown) return -1;

    final firstParts = first._sortParts;
    final secondParts = second._sortParts;
    for (var index = 0; index < firstParts.length; index++) {
      final comparison = firstParts[index].compareTo(secondParts[index]);
      if (comparison != 0) return descending ? -comparison : comparison;
    }
    return 0;
  }

  List<int> get _sortParts => [
        year ?? 0,
        month ?? 0,
        day ?? 0,
        exact?.hour ?? 0,
        exact?.minute ?? 0,
        exact?.second ?? 0,
        precision.index,
      ];

  static bool _validYear(int year) => year >= 1 && year <= 9999;
  static bool _validMonth(int month) => month >= 1 && month <= 12;

  static bool _validDate(int year, int month, int day) {
    if (!_validYear(year) || !_validMonth(month) || day < 1 || day > 31) {
      return false;
    }
    final parsed = DateTime(year, month, day);
    return parsed.year == year && parsed.month == month && parsed.day == day;
  }

  static String _twoDigits(int value) => value.toString().padLeft(2, '0');
}

TimePrecision? timePrecisionFromJson(Object? value) {
  if (value is! String) return null;
  for (final precision in TimePrecision.values) {
    if (precision.name == value) return precision;
  }
  return null;
}
