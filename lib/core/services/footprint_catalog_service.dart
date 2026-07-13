import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';
import '../../data/models/location_metadata.dart';
import '../../data/models/photo.dart';
import 'footprint_route_service.dart';

enum FootprintSortMode {
  travelNewest,
  travelOldest,
  recentlyImported,
  country,
  city,
}

extension FootprintSortModeLabel on FootprintSortMode {
  String get label => switch (this) {
        FootprintSortMode.travelNewest => '时间从新到旧',
        FootprintSortMode.travelOldest => '时间从旧到新',
        FootprintSortMode.recentlyImported => '最近导入',
        FootprintSortMode.country => '国家 / 地区',
        FootprintSortMode.city => '城市',
      };
}

enum FootprintGroupMode { time, region, none }

extension FootprintGroupModeLabel on FootprintGroupMode {
  String get label => switch (this) {
        FootprintGroupMode.time => '按时间',
        FootprintGroupMode.region => '按地区',
        FootprintGroupMode.none => '不分组',
      };
}

class FootprintTimeFilter {
  const FootprintTimeFilter({
    this.year,
    this.month,
    this.monthUnknownOnly = false,
    this.unknownOnly = false,
  });

  final int? year;
  final int? month;
  final bool monthUnknownOnly;
  final bool unknownOnly;

  bool get isActive =>
      year != null || month != null || monthUnknownOnly || unknownOnly;

  String get label {
    if (unknownOnly) return '时间未知';
    final selectedYear = year;
    if (selectedYear == null) return '全部时间';
    if (monthUnknownOnly) return '$selectedYear年 · 月份未知';
    if (month != null) return '$selectedYear年 · $month月';
    return '$selectedYear年 · 全年';
  }

  bool matches(FlexibleTime time) {
    if (unknownOnly) return !time.isKnown;
    final selectedYear = year;
    if (selectedYear == null) return true;
    if (time.year != selectedYear) return false;
    if (monthUnknownOnly) return time.month == null;
    final selectedMonth = month;
    return selectedMonth == null || time.month == selectedMonth;
  }
}

class FootprintCatalogFilter {
  const FootprintCatalogFilter({
    this.query = '',
    this.time = const FootprintTimeFilter(),
    this.country,
    this.city,
  });

  final String query;
  final FootprintTimeFilter time;
  final String? country;
  final String? city;

  bool get hasStructuredFilters =>
      time.isActive || country != null || city != null;
}

class FootprintLocationInfo {
  const FootprintLocationInfo({
    required this.hasValidCoordinates,
    this.placeName,
    this.address,
    this.city,
    this.region,
    this.country,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.district,
    this.nearbyCityName,
    this.nearbyCityDistanceKm,
    this.locationSource,
    this.geocodingStatus = GeocodingStatus.notRequested,
  });

  final bool hasValidCoordinates;
  final String? placeName;
  final String? address;
  final String? city;

  /// Legacy compatibility field. New grouping uses [administrativeArea].
  final String? region;
  final String? country;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? district;
  final String? nearbyCityName;
  final double? nearbyCityDistanceKm;
  final PhotoLocationSource? locationSource;
  final GeocodingStatus geocodingStatus;

  bool get isApproximate => geocodingStatus == GeocodingStatus.approximate;

  bool get hasStructuredLocation =>
      country != null ||
      administrativeArea != null ||
      region != null ||
      city != null ||
      district != null;

  String get unresolvedLabel {
    if (!hasValidCoordinates) return '待补地点';
    if (isApproximate) return '无行政区位置';
    return '地区待识别';
  }

  String get countryLabel => country ?? unresolvedLabel;

  String get cityLabel => city ?? unresolvedLabel;

  String get pathLabel {
    final effectiveRegion = administrativeArea ?? region;
    final parts = <String>[
      if (country != null) country!,
      if (effectiveRegion != null && effectiveRegion != country)
        effectiveRegion,
      if (city != null && city != effectiveRegion && city != country) city!,
      if (city == null &&
          district != null &&
          district != effectiveRegion &&
          district != country)
        district!,
    ];
    return parts.isEmpty ? unresolvedLabel : parts.join(' · ');
  }
}

class FootprintCatalogItem {
  const FootprintCatalogItem({
    required this.footprint,
    required this.location,
    required this.displayTitle,
    required this.searchText,
  });

  final Footprint footprint;
  final FootprintLocationInfo location;
  final String displayTitle;
  final String searchText;
}

class FootprintCatalogGroup {
  const FootprintCatalogGroup({
    required this.key,
    required this.label,
    required this.items,
  });

  final String key;
  final String label;
  final List<FootprintCatalogItem> items;
}

class FootprintCatalogService {
  const FootprintCatalogService();

  List<FootprintCatalogItem> buildItems(
    Iterable<Footprint> footprints, {
    Iterable<Photo> photos = const [],
  }) {
    final photoList = photos.toList(growable: false);
    final photosById = <String, Photo>{
      for (final photo in photoList) photo.id: photo,
    };
    final photosByFootprint = <String, List<Photo>>{};
    for (final photo in photoList) {
      final footprintId = photo.footprintId;
      if (footprintId == null) continue;
      photosByFootprint.putIfAbsent(footprintId, () => []).add(photo);
    }
    return [
      for (final footprint in footprints)
        buildItem(
          footprint,
          linkedPhotos: <String, Photo>{
            for (final photoId in footprint.photoIds)
              if (photosById[photoId] case final photo?) photo.id: photo,
            for (final photo
                in photosByFootprint[footprint.id] ?? const <Photo>[])
              photo.id: photo,
          }.values,
        ),
    ];
  }

  FootprintCatalogItem buildItem(
    Footprint footprint, {
    Iterable<Photo> linkedPhotos = const [],
  }) {
    return _buildItem(footprint, linkedPhotos);
  }

  List<FootprintCatalogItem> filterAndSort(
    Iterable<FootprintCatalogItem> source, {
    FootprintCatalogFilter filter = const FootprintCatalogFilter(),
    FootprintSortMode sort = FootprintSortMode.travelNewest,
  }) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    final result = source.where((item) {
      if (!filter.time.matches(item.footprint.visitTime)) return false;
      if (filter.country != null &&
          item.location.countryLabel != filter.country) {
        return false;
      }
      if (filter.city != null && item.location.cityLabel != filter.city) {
        return false;
      }
      return normalizedQuery.isEmpty ||
          item.searchText.contains(normalizedQuery);
    }).toList();
    result.sort((first, second) => _compare(first, second, sort));
    return result;
  }

  List<FootprintCatalogGroup> group(
    Iterable<FootprintCatalogItem> source, {
    required FootprintGroupMode mode,
    required FootprintSortMode sort,
  }) {
    final items = source.toList(growable: false);
    if (mode == FootprintGroupMode.none) {
      return [FootprintCatalogGroup(key: 'all', label: '', items: items)];
    }
    final byKey = <String, List<FootprintCatalogItem>>{};
    final labels = <String, String>{};
    for (final item in items) {
      final (key, label) = mode == FootprintGroupMode.time
          ? _timeGroup(item.footprint.visitTime)
          : _regionGroup(item.location);
      byKey.putIfAbsent(key, () => []).add(item);
      labels[key] = label;
    }
    final groups = [
      for (final entry in byKey.entries)
        FootprintCatalogGroup(
          key: entry.key,
          label: labels[entry.key]!,
          items: entry.value,
        ),
    ];
    groups.sort((first, second) {
      if (mode == FootprintGroupMode.region) {
        final firstUnknown = first.key.startsWith('~');
        final secondUnknown = second.key.startsWith('~');
        if (firstUnknown != secondUnknown) return firstUnknown ? 1 : -1;
        return first.label.compareTo(second.label);
      }
      if (first.key == '~unknown') return second.key == '~unknown' ? 0 : 1;
      if (second.key == '~unknown') return -1;
      final comparison = first.key.compareTo(second.key);
      final ascending = sort == FootprintSortMode.travelOldest;
      return ascending ? comparison : -comparison;
    });
    return groups;
  }

  List<int> availableYears(Iterable<FootprintCatalogItem> items) {
    final years = <int>{
      for (final item in items)
        if (item.footprint.visitTime.year != null)
          item.footprint.visitTime.year!,
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    return years;
  }

  List<String> availableCountries(Iterable<FootprintCatalogItem> items) {
    final values = items.map((item) => item.location.countryLabel).toSet();
    return _locationValues(values);
  }

  List<String> availableCities(
    Iterable<FootprintCatalogItem> items, {
    String? country,
  }) {
    final values = items
        .where(
          (item) => country == null || item.location.countryLabel == country,
        )
        .map((item) => item.location.cityLabel)
        .toSet();
    return _locationValues(values);
  }

  FootprintCatalogItem _buildItem(
    Footprint footprint,
    Iterable<Photo> linkedPhotos,
  ) {
    final photos = linkedPhotos.toList(growable: false)
      ..sort(
        (first, second) => _locationSourceRank(second.locationSource)
            .compareTo(_locationSourceRank(first.locationSource)),
      );
    String? photoField(String? Function(Photo photo) select) {
      for (final photo in photos) {
        final value = _clean(select(photo));
        if (value != null) return value;
      }
      return null;
    }

    final location = FootprintLocationInfo(
      hasValidCoordinates: hasValidFootprintLocation(footprint),
      placeName: _clean(footprint.placeName) ??
          photoField((photo) => photo.locationName),
      address: _clean(footprint.address) ??
          photoField((photo) => photo.locationAddress),
      city: _clean(footprint.city) ?? photoField((photo) => photo.locationCity),
      region: _clean(footprint.region) ??
          photoField((photo) => photo.locationRegion),
      country: _clean(footprint.country) ??
          photoField((photo) => photo.locationCountry),
      countryCode: _clean(footprint.countryCode) ??
          photoField((photo) => photo.locationCountryCode),
      administrativeArea: _clean(footprint.administrativeArea) ??
          photoField((photo) => photo.locationAdministrativeArea),
      subAdministrativeArea: _clean(footprint.subAdministrativeArea) ??
          photoField((photo) => photo.locationSubAdministrativeArea),
      district: _clean(footprint.district) ??
          photoField((photo) => photo.locationDistrict),
      nearbyCityName: _clean(footprint.nearbyCityName) ??
          photoField((photo) => photo.nearbyCityName),
      nearbyCityDistanceKm:
          footprint.nearbyCityDistanceKm ?? _firstNearbyDistance(photos),
      locationSource: footprint.locationSource ??
          (photos.isEmpty ? null : photos.first.locationSource),
      geocodingStatus: footprint.geocodingStatus != GeocodingStatus.notRequested
          ? footprint.geocodingStatus
          : _bestGeocodingStatus(photos),
    );
    final displayTitle = _displayTitle(footprint, location);
    final searchParts = <String?>[
      displayTitle,
      footprint.name,
      footprint.address,
      footprint.note,
      location.placeName,
      location.city,
      location.region,
      location.administrativeArea,
      location.subAdministrativeArea,
      location.district,
      location.country,
      location.countryCode,
      location.nearbyCityName,
      location.pathLabel,
      footprint.visitTime.label,
      footprint.visitTime.year?.toString(),
    ];
    return FootprintCatalogItem(
      footprint: footprint,
      location: location,
      displayTitle: displayTitle,
      searchText:
          searchParts.map(_clean).whereType<String>().join(' ').toLowerCase(),
    );
  }

  String _displayTitle(
    Footprint footprint,
    FootprintLocationInfo location,
  ) {
    final storedName = _clean(footprint.name);
    if (storedName != null && !_isPlaceholderTitle(storedName)) {
      return storedName;
    }
    final place = _clean(location.placeName);
    if (place != null) return place;
    final city = _clean(location.city);
    if (city != null) return city;
    final region = _clean(location.administrativeArea ?? location.region);
    if (region != null) return '$region · ${footprint.visitTime.label}';
    final country = _clean(location.country);
    if (country != null) return '$country · ${footprint.visitTime.label}';
    return '未命名足迹';
  }

  int _compare(
    FootprintCatalogItem first,
    FootprintCatalogItem second,
    FootprintSortMode sort,
  ) {
    final comparison = switch (sort) {
      FootprintSortMode.travelNewest => FlexibleTime.compare(
          first.footprint.visitTime,
          second.footprint.visitTime,
          descending: true,
        ),
      FootprintSortMode.travelOldest => FlexibleTime.compare(
          first.footprint.visitTime,
          second.footprint.visitTime,
        ),
      FootprintSortMode.recentlyImported => _compareImported(
          first.footprint.createdAt,
          second.footprint.createdAt,
        ),
      FootprintSortMode.country => _compareLocation(
          first.location.country,
          second.location.country,
        ),
      FootprintSortMode.city => _compareLocation(
          first.location.city,
          second.location.city,
        ),
    };
    if (comparison != 0) return comparison;
    final titleComparison = first.displayTitle.compareTo(second.displayTitle);
    return titleComparison != 0
        ? titleComparison
        : first.footprint.id.compareTo(second.footprint.id);
  }

  int _compareImported(DateTime? first, DateTime? second) {
    if (first == null) return second == null ? 0 : 1;
    if (second == null) return -1;
    return second.compareTo(first);
  }

  int _compareLocation(String? first, String? second) {
    final normalizedFirst = _clean(first);
    final normalizedSecond = _clean(second);
    if (normalizedFirst == null) return normalizedSecond == null ? 0 : 1;
    if (normalizedSecond == null) return -1;
    return normalizedFirst.compareTo(normalizedSecond);
  }

  (String, String) _timeGroup(FlexibleTime time) {
    if (!time.isKnown || time.year == null) {
      return ('~unknown', '时间待补充');
    }
    final year = time.year!;
    final month = time.month;
    if (month == null) {
      return (
        '$year-00',
        '$year年 · 月份未知',
      );
    }
    return (
      '$year-${month.toString().padLeft(2, '0')}',
      '$year年 · $month月',
    );
  }

  (String, String) _regionGroup(FootprintLocationInfo location) {
    if (!location.hasStructuredLocation) {
      return ('~${location.unresolvedLabel}', location.unresolvedLabel);
    }
    final label = location.pathLabel;
    return (label.toLowerCase(), label);
  }

  List<String> _locationValues(Set<String> values) {
    final result = values.toList()
      ..sort((first, second) {
        final firstUnknown = first == '地区待识别' || first == '待补地点';
        final secondUnknown = second == '地区待识别' || second == '待补地点';
        if (firstUnknown != secondUnknown) return firstUnknown ? 1 : -1;
        return first.compareTo(second);
      });
    return result;
  }

  bool _isPlaceholderTitle(String value) {
    if (value == '照片足迹') return true;
    return RegExp(r'^旅行照片\s*\d+$').hasMatch(value);
  }

  int _locationSourceRank(PhotoLocationSource? source) {
    return switch (source) {
      PhotoLocationSource.manual => 60,
      PhotoLocationSource.mapPoint => 55,
      PhotoLocationSource.geocoded => 50,
      PhotoLocationSource.nearbyCity => 45,
      PhotoLocationSource.reverseGeocoded => 40,
      PhotoLocationSource.systemAsset => 30,
      PhotoLocationSource.exif => 20,
      null => 0,
    };
  }

  GeocodingStatus _bestGeocodingStatus(List<Photo> photos) {
    for (final status in const [
      GeocodingStatus.success,
      GeocodingStatus.approximate,
      GeocodingStatus.pending,
      GeocodingStatus.failed,
      GeocodingStatus.unavailable,
    ]) {
      if (photos.any((photo) => photo.geocodingStatus == status)) return status;
    }
    return GeocodingStatus.notRequested;
  }

  double? _firstNearbyDistance(List<Photo> photos) {
    for (final photo in photos) {
      final distance = photo.nearbyCityDistanceKm;
      if (distance != null && distance.isFinite && distance >= 0) {
        return distance;
      }
    }
    return null;
  }

  String? _clean(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }
}
