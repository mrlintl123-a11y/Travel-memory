import 'dart:math' as math;

import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/trip.dart';
import 'footprint_route_service.dart';

/// Tunable boundaries for local, read-only trip suggestions.
///
/// These values deliberately live outside presentation code so they can be
/// tested and changed without altering the suggestion algorithm or UI.
class TripSuggestionConfig {
  const TripSuggestionConfig({
    this.minimumFootprints = 2,
    this.maximumPreciseTimeGap = const Duration(days: 7),
    this.maximumNeighborDistanceKm = 500,
    this.maximumDistanceWithoutRegionKm = 200,
    this.maximumYearMonthDistanceKm = 300,
  })  : assert(minimumFootprints >= 2),
        assert(maximumNeighborDistanceKm > 0),
        assert(maximumDistanceWithoutRegionKm > 0),
        assert(maximumYearMonthDistanceKm > 0);

  final int minimumFootprints;
  final Duration maximumPreciseTimeGap;
  final double maximumNeighborDistanceKm;
  final double maximumDistanceWithoutRegionKm;
  final double maximumYearMonthDistanceKm;
}

/// Pure distance boundary used by [TripSuggestionService].
abstract interface class GeoDistanceCalculator {
  double kilometers({
    required double lat1,
    required double lng1,
    required double lat2,
    required double lng2,
  });
}

/// WGS84-compatible great-circle distance calculated without platform APIs.
class HaversineGeoDistanceCalculator implements GeoDistanceCalculator {
  const HaversineGeoDistanceCalculator();

  static const _earthRadiusKm = 6371.0088;

  @override
  double kilometers({
    required double lat1,
    required double lng1,
    required double lat2,
    required double lng2,
  }) {
    final firstLat = _radians(lat1);
    final secondLat = _radians(lat2);
    final latitudeDelta = _radians(lat2 - lat1);
    final longitudeDelta = _radians(lng2 - lng1);
    final a = math.sin(latitudeDelta / 2) * math.sin(latitudeDelta / 2) +
        math.cos(firstLat) *
            math.cos(secondLat) *
            math.sin(longitudeDelta / 2) *
            math.sin(longitudeDelta / 2);
    final bounded = a.clamp(0.0, 1.0).toDouble();
    return _earthRadiusKm *
        2 *
        math.atan2(math.sqrt(bounded), math.sqrt(1 - bounded));
  }

  double _radians(double degrees) => degrees * math.pi / 180;
}

/// A local suggestion draft. Creating it never creates or modifies a [Trip].
class TripSuggestion {
  const TripSuggestion({
    required this.id,
    required this.footprintIds,
    required this.defaultTitle,
    required this.startDate,
    required this.endDate,
    required this.timeLabel,
    required this.placeSequence,
    required this.unorderedPlaces,
    required this.orderedFootprintIds,
    required this.unorderedFootprintIds,
    required this.reasons,
  });

  /// Stable fingerprint derived only from the included footprint IDs.
  final String id;

  /// Set-like list of all included IDs. Only [orderedFootprintIds] carries a
  /// claimed travel order.
  final List<String> footprintIds;
  final String defaultTitle;

  /// Real known boundaries from date/exact footprints. They stay null for a
  /// year-month-only suggestion, so no first day of month is invented.
  final DateTime? startDate;
  final DateTime? endDate;
  final String timeLabel;

  /// Places backed by date/exact footprints in known chronological order.
  final List<String> placeSequence;

  /// Places that only have year-month precision. Their order is deliberately
  /// unspecified and must not be rendered as a travel route without input.
  final List<String> unorderedPlaces;
  final List<String> orderedFootprintIds;
  final List<String> unorderedFootprintIds;
  final List<String> reasons;
}

/// Produces in-memory trip suggestions from true visit time and GPS distance.
///
/// `createdAt` and photo import time are intentionally never read. Footprints
/// already linked through either side of the Trip/Footprint relationship are
/// excluded, avoiding an implicit move between formal trips.
class TripSuggestionService {
  const TripSuggestionService({
    this.config = const TripSuggestionConfig(),
    this.distanceCalculator = const HaversineGeoDistanceCalculator(),
  });

  final TripSuggestionConfig config;
  final GeoDistanceCalculator distanceCalculator;

  List<TripSuggestion> buildSuggestions(
    Iterable<Footprint> footprints, {
    Iterable<Trip> existingTrips = const [],
  }) {
    final linkedIds = <String>{
      for (final trip in existingTrips) ...trip.footprintIds,
    };
    final candidates = footprints.where((footprint) {
      return hasValidFootprintLocation(footprint) &&
          _clean(footprint.tripId) == null &&
          !linkedIds.contains(footprint.id) &&
          _participates(footprint.visitTime);
    }).toList(growable: false);

    final precise = candidates
        .where((item) => item.visitTime.isRouteOrderable)
        .toList(growable: false)
      ..sort(_comparePrecise);
    final monthOnly = candidates
        .where((item) => item.visitTime.precision == TimePrecision.yearMonth)
        .toList(growable: false);

    final clusters = _buildPreciseClusters(precise);
    final monthClusters = _buildYearMonthClusters(monthOnly);
    for (final monthCluster in monthClusters) {
      final target = _closestPreciseCluster(monthCluster, clusters);
      if (target == null) {
        clusters.add(_SuggestionCluster(monthOnly: monthCluster));
      } else {
        target.monthOnly.addAll(monthCluster);
      }
    }

    final eligible = clusters
        .where((cluster) => cluster.length >= config.minimumFootprints)
        .toList(growable: false)
      ..sort(_compareClustersNewestFirst);
    return [for (final cluster in eligible) _toSuggestion(cluster)];
  }

  List<_SuggestionCluster> _buildPreciseClusters(List<Footprint> source) {
    final result = <_SuggestionCluster>[];
    for (final footprint in source) {
      if (result.isEmpty ||
          !_canAddToCountryGroup(result.last.precise, footprint) ||
          !_preciseNeighbors(result.last.precise.last, footprint)) {
        result.add(_SuggestionCluster(precise: [footprint]));
      } else {
        result.last.precise.add(footprint);
      }
    }
    return result;
  }

  List<List<Footprint>> _buildYearMonthClusters(List<Footprint> source) {
    final byMonth = <(int, int), List<Footprint>>{};
    for (final footprint in source) {
      final time = footprint.visitTime;
      final year = time.year;
      final month = time.month;
      if (year == null || month == null) continue;
      byMonth.putIfAbsent((year, month), () => []).add(footprint);
    }

    final result = <List<Footprint>>[];
    final monthKeys = byMonth.keys.toList()
      ..sort(
        (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
      );
    for (final key in monthKeys) {
      final remaining = [...byMonth[key]!]
        ..sort((a, b) => a.id.compareTo(b.id));
      while (remaining.isNotEmpty) {
        final component = <Footprint>[remaining.removeAt(0)];
        var index = 0;
        while (index < component.length) {
          final current = component[index++];
          for (var candidateIndex = remaining.length - 1;
              candidateIndex >= 0;
              candidateIndex--) {
            final candidate = remaining[candidateIndex];
            if (_canAddToCountryGroup(component, candidate) &&
                _yearMonthNeighbors(current, candidate)) {
              component.add(candidate);
              remaining.removeAt(candidateIndex);
            }
          }
        }
        component.sort((a, b) => a.id.compareTo(b.id));
        result.add(component);
      }
    }
    return result;
  }

  _SuggestionCluster? _closestPreciseCluster(
    List<Footprint> monthCluster,
    List<_SuggestionCluster> preciseClusters,
  ) {
    _SuggestionCluster? best;
    var bestDistance = double.infinity;
    for (final cluster in preciseClusters) {
      if (cluster.precise.isEmpty) continue;
      if (!_canMergeCountryGroups(monthCluster, cluster.precise)) continue;
      for (final monthFootprint in monthCluster) {
        final monthTime = monthFootprint.visitTime;
        for (final preciseFootprint in cluster.precise) {
          final preciseTime = preciseFootprint.visitTime;
          if (monthTime.year != preciseTime.year ||
              monthTime.month != preciseTime.month ||
              !_countriesCompatible(monthFootprint, preciseFootprint)) {
            continue;
          }
          final distance = _distance(monthFootprint, preciseFootprint);
          final limit = _distanceLimit(
            monthFootprint,
            preciseFootprint,
            config.maximumYearMonthDistanceKm,
          );
          if (distance <= limit && distance < bestDistance) {
            bestDistance = distance;
            best = cluster;
          }
        }
      }
    }
    return best;
  }

  bool _preciseNeighbors(Footprint first, Footprint second) {
    if (!_countriesCompatible(first, second)) return false;
    if (_preciseGap(first, second) > config.maximumPreciseTimeGap) return false;
    final limit = _distanceLimit(
      first,
      second,
      config.maximumNeighborDistanceKm,
    );
    return _distance(first, second) <= limit;
  }

  bool _yearMonthNeighbors(Footprint first, Footprint second) {
    final firstTime = first.visitTime;
    final secondTime = second.visitTime;
    if (firstTime.year != secondTime.year ||
        firstTime.month != secondTime.month ||
        !_countriesCompatible(first, second)) {
      return false;
    }
    final limit = _distanceLimit(
      first,
      second,
      config.maximumYearMonthDistanceKm,
    );
    return _distance(first, second) <= limit;
  }

  Duration _preciseGap(Footprint first, Footprint second) {
    final firstTime = first.visitTime;
    final secondTime = second.visitTime;
    if (firstTime.precision == TimePrecision.exact &&
        secondTime.precision == TimePrecision.exact) {
      return secondTime.exact!.difference(firstTime.exact!);
    }
    return _knownDate(secondTime).difference(_knownDate(firstTime));
  }

  int _comparePrecise(Footprint first, Footprint second) {
    final firstTime = first.visitTime;
    final secondTime = second.visitTime;
    if (firstTime.precision == TimePrecision.exact &&
        secondTime.precision == TimePrecision.exact) {
      final exactComparison = firstTime.exact!.compareTo(secondTime.exact!);
      if (exactComparison != 0) return exactComparison;
    }
    final dateComparison =
        _knownDate(firstTime).compareTo(_knownDate(secondTime));
    if (dateComparison != 0) return dateComparison;
    return first.id.compareTo(second.id);
  }

  int _compareClustersNewestFirst(
    _SuggestionCluster first,
    _SuggestionCluster second,
  ) {
    final firstKey = _clusterTimeKey(first);
    final secondKey = _clusterTimeKey(second);
    for (var index = 0; index < firstKey.length; index++) {
      final comparison = secondKey[index].compareTo(firstKey[index]);
      if (comparison != 0) return comparison;
    }
    return _clusterFingerprint(first).compareTo(_clusterFingerprint(second));
  }

  List<int> _clusterTimeKey(_SuggestionCluster cluster) {
    if (cluster.precise.isNotEmpty) {
      final time = cluster.precise.first.visitTime;
      return [time.year!, time.month!, time.day!];
    }
    final time = cluster.monthOnly.first.visitTime;
    return [time.year!, time.month!, 0];
  }

  TripSuggestion _toSuggestion(_SuggestionCluster cluster) {
    final ordered = List<Footprint>.unmodifiable(cluster.precise);
    final sortedMonthOnly = <Footprint>[...cluster.monthOnly]
      ..sort((a, b) => a.id.compareTo(b.id));
    final unordered = List<Footprint>.unmodifiable(sortedMonthOnly);
    final all = [...ordered, ...unordered];
    final timeLabel = _timeLabel(cluster);
    final area = _sharedArea(all);
    final title = area == null ? '$timeLabel · 旅行建议' : '$timeLabel · $area旅行';
    final orderedPlaces = _uniquePlaces(ordered);
    final unorderedPlaces = _uniquePlaces(unordered);
    final orderedIds = [for (final item in ordered) item.id];
    final unorderedIds = [for (final item in unordered) item.id];
    final footprintIds = [...orderedIds, ...unorderedIds];
    final reasons = <String>[
      if (ordered.length > 1)
        '相邻足迹的真实旅行时间间隔不超过 ${config.maximumPreciseTimeGap.inDays} 天',
      if (unordered.isNotEmpty) '包含 ${unordered.length} 个仅知年月的足迹，未推断组内时间顺序',
      'GPS 邻接距离符合当前旅行建议配置',
      if (area != null) '具有共同地区线索：$area',
      if (all.any((item) => !_hasRegionContext(item)))
        '部分足迹缺少结构化地区，已使用更保守的 GPS 距离',
    ];
    final startDate =
        ordered.isEmpty ? null : _suggestionBoundary(ordered.first);
    final endDate = ordered.isEmpty ? null : _suggestionBoundary(ordered.last);
    return TripSuggestion(
      id: _stableId(footprintIds),
      footprintIds: List.unmodifiable(footprintIds),
      defaultTitle: title,
      startDate: startDate,
      endDate: endDate,
      timeLabel: timeLabel,
      placeSequence: List.unmodifiable(orderedPlaces),
      unorderedPlaces: List.unmodifiable(unorderedPlaces),
      orderedFootprintIds: List.unmodifiable(orderedIds),
      unorderedFootprintIds: List.unmodifiable(unorderedIds),
      reasons: List.unmodifiable(reasons),
    );
  }

  String _timeLabel(_SuggestionCluster cluster) {
    if (cluster.precise.isEmpty) {
      final time = cluster.monthOnly.first.visitTime;
      return '${time.year}年${time.month}月';
    }
    if (cluster.monthOnly.isNotEmpty) {
      final times = [
        for (final item in cluster.precise) item.visitTime,
        for (final item in cluster.monthOnly) item.visitTime,
      ];
      final years = {for (final time in times) time.year!};
      final yearMonths = {
        for (final time in times) (time.year!, time.month!),
      };
      if (yearMonths.length == 1) {
        final value = yearMonths.single;
        return '${value.$1}年${value.$2}月';
      }
      if (years.length == 1) return '${years.single}年';
      final sortedYears = years.toList()..sort();
      return '${sortedYears.first}年–${sortedYears.last}年';
    }
    final first = cluster.precise.first.visitTime;
    final last = cluster.precise.last.visitTime;
    if (first.year == last.year && first.month == last.month) {
      if (first.day == last.day) {
        return '${first.year}年${first.month}月${first.day}日';
      }
      return '${first.year}年${first.month}月';
    }
    if (first.year == last.year) return '${first.year}年';
    return '${first.year}年–${last.year}年';
  }

  DateTime _suggestionBoundary(Footprint footprint) {
    final time = footprint.visitTime;
    if (time.precision == TimePrecision.exact) return time.exact!;
    // A date-precision record knows this actual calendar day. This DateTime is
    // only a transport representation of that known day, never a fabricated
    // display time and never used for year/year-month records.
    return DateTime(time.year!, time.month!, time.day!);
  }

  DateTime _knownDate(FlexibleTime time) {
    return DateTime.utc(time.year!, time.month!, time.day!);
  }

  double _distanceLimit(
    Footprint first,
    Footprint second,
    double normalLimit,
  ) {
    if (!_hasRegionContext(first) || !_hasRegionContext(second)) {
      return math.min(normalLimit, config.maximumDistanceWithoutRegionKm);
    }
    return normalLimit;
  }

  bool _countriesCompatible(Footprint first, Footprint second) {
    final firstCountry = _normalized(first.country);
    final secondCountry = _normalized(second.country);
    return firstCountry == null ||
        secondCountry == null ||
        firstCountry == secondCountry;
  }

  bool _canAddToCountryGroup(
    Iterable<Footprint> group,
    Footprint candidate,
  ) {
    final candidateCountry = _normalized(candidate.country);
    if (candidateCountry == null) return true;
    final knownCountries = {
      for (final item in group)
        if (_normalized(item.country) case final country?) country,
    };
    return knownCountries.isEmpty || knownCountries.contains(candidateCountry);
  }

  bool _canMergeCountryGroups(
    Iterable<Footprint> first,
    Iterable<Footprint> second,
  ) {
    final knownCountries = <String>{
      for (final item in first)
        if (_normalized(item.country) case final country?) country,
      for (final item in second)
        if (_normalized(item.country) case final country?) country,
    };
    return knownCountries.length <= 1;
  }

  bool _hasRegionContext(Footprint footprint) {
    return _clean(footprint.administrativeArea ?? footprint.region) != null ||
        _clean(footprint.city) != null;
  }

  double _distance(Footprint first, Footprint second) {
    return distanceCalculator.kilometers(
      lat1: first.lat,
      lng1: first.lng,
      lat2: second.lat,
      lng2: second.lng,
    );
  }

  bool _participates(FlexibleTime time) {
    return time.precision == TimePrecision.date ||
        time.precision == TimePrecision.exact ||
        time.precision == TimePrecision.yearMonth;
  }

  String? _sharedArea(List<Footprint> footprints) {
    String? shared(String? Function(Footprint item) select) {
      final counts = <String, ({String display, int count})>{};
      for (final footprint in footprints) {
        final display = _clean(select(footprint));
        final normalized = _normalized(display);
        if (display == null || normalized == null) continue;
        final current = counts[normalized];
        counts[normalized] = (
          display: current?.display ?? display,
          count: (current?.count ?? 0) + 1,
        );
      }
      if (counts.isEmpty) return null;
      final ranked = counts.values.toList()
        ..sort((a, b) {
          final countComparison = b.count.compareTo(a.count);
          return countComparison != 0
              ? countComparison
              : a.display.compareTo(b.display);
        });
      final winner = ranked.first;
      return winner.count * 2 > footprints.length ? winner.display : null;
    }

    return shared((item) => item.administrativeArea ?? item.region) ??
        shared((item) => item.city) ??
        shared((item) => item.country);
  }

  List<String> _uniquePlaces(Iterable<Footprint> footprints) {
    final seen = <String>{};
    final result = <String>[];
    for (final footprint in footprints) {
      final place = _placeLabel(footprint);
      final normalized = place.toLowerCase();
      if (seen.add(normalized)) result.add(place);
    }
    return result;
  }

  String _placeLabel(Footprint footprint) {
    final name = _clean(footprint.name);
    if (name != null &&
        name != '照片足迹' &&
        !RegExp(r'^旅行照片\s*\d+$').hasMatch(name)) {
      return name;
    }
    return _clean(footprint.placeName) ??
        _clean(footprint.city) ??
        _clean(footprint.administrativeArea ?? footprint.region) ??
        _clean(footprint.country) ??
        '地区待识别';
  }

  String _clusterFingerprint(_SuggestionCluster cluster) {
    final ids = [...cluster.precise, ...cluster.monthOnly]
        .map((item) => item.id)
        .toList()
      ..sort();
    return ids.join('|');
  }

  String _stableId(Iterable<String> footprintIds) {
    final sorted = footprintIds.toList()..sort();
    return 'trip-suggestion:${sorted.join('|')}';
  }

  String? _normalized(String? value) => _clean(value)?.toLowerCase();

  String? _clean(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }
}

class _SuggestionCluster {
  _SuggestionCluster({
    List<Footprint>? precise,
    List<Footprint>? monthOnly,
  })  : precise = precise ?? <Footprint>[],
        monthOnly = monthOnly ?? <Footprint>[];

  final List<Footprint> precise;
  final List<Footprint> monthOnly;

  int get length => precise.length + monthOnly.length;
}
