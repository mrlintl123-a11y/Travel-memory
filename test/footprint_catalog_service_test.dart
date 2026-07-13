import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_catalog_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/location_metadata.dart';
import 'package:travel_mate/data/models/photo.dart';

void main() {
  const service = FootprintCatalogService();

  Footprint footprint(
    String id, {
    String name = '',
    double lat = 1,
    double lng = 2,
    DateTime? visitedAt,
    TimePrecision? precision,
    int? year,
    int? month,
    int? day,
    DateTime? createdAt,
    String? city,
    String? region,
    String? country,
    String? placeName,
    String? countryCode,
    String? administrativeArea,
    String? subAdministrativeArea,
    String? district,
    PhotoLocationSource? locationSource,
    GeocodingStatus geocodingStatus = GeocodingStatus.notRequested,
    String? nearbyCityName,
    double? nearbyCityDistanceKm,
    List<String> photoIds = const [],
  }) {
    return Footprint(
      id: id,
      name: name,
      lat: lat,
      lng: lng,
      visitedAt: visitedAt,
      timePrecision: precision,
      visitedYear: year,
      visitedMonth: month,
      visitedDay: day,
      createdAt: createdAt,
      city: city,
      region: region,
      country: country,
      placeName: placeName,
      countryCode: countryCode,
      administrativeArea: administrativeArea,
      subAdministrativeArea: subAdministrativeArea,
      district: district,
      locationSource: locationSource,
      geocodingStatus: geocodingStatus,
      nearbyCityName: nearbyCityName,
      nearbyCityDistanceKm: nearbyCityDistanceKm,
      photoIds: photoIds,
    );
  }

  test('travel sorting uses honest precision and keeps unknown last', () {
    final items = service.buildItems([
      footprint('unknown'),
      footprint(
        'year',
        precision: TimePrecision.year,
        year: 2019,
      ),
      footprint(
        'month',
        precision: TimePrecision.yearMonth,
        year: 2022,
        month: 8,
      ),
      footprint(
        'date',
        precision: TimePrecision.date,
        year: 2023,
        month: 5,
        day: 12,
      ),
      footprint('exact', visitedAt: DateTime(2024, 7, 8, 16, 35)),
    ]);

    final newest = service.filterAndSort(items);
    final oldest = service.filterAndSort(
      items,
      sort: FootprintSortMode.travelOldest,
    );

    expect(newest.map((item) => item.footprint.id), [
      'exact',
      'date',
      'month',
      'year',
      'unknown',
    ]);
    expect(oldest.map((item) => item.footprint.id), [
      'year',
      'month',
      'date',
      'exact',
      'unknown',
    ]);
  });

  test('recently imported uses createdAt and is never called recent travel',
      () {
    final items = service.buildItems([
      footprint(
        'older-import',
        visitedAt: DateTime(2025),
        createdAt: DateTime(2024),
      ),
      footprint(
        'newer-import',
        visitedAt: DateTime(2019),
        createdAt: DateTime(2026),
      ),
      footprint('missing-import', visitedAt: DateTime(2030)),
    ]);

    final sorted = service.filterAndSort(
      items,
      sort: FootprintSortMode.recentlyImported,
    );

    expect(FootprintSortMode.recentlyImported.label, '最近导入');
    expect(sorted.map((item) => item.footprint.id), [
      'newer-import',
      'older-import',
      'missing-import',
    ]);
  });

  test('year, month, month-unknown and unknown filters stay distinct', () {
    final items = service.buildItems([
      footprint(
        'year-only',
        precision: TimePrecision.year,
        year: 2022,
      ),
      footprint(
        'august',
        precision: TimePrecision.yearMonth,
        year: 2022,
        month: 8,
      ),
      footprint('unknown'),
    ]);

    List<String> ids(FootprintTimeFilter time) {
      return service
          .filterAndSort(
            items,
            filter: FootprintCatalogFilter(time: time),
          )
          .map((item) => item.footprint.id)
          .toList();
    }

    expect(ids(const FootprintTimeFilter(year: 2022)), [
      'august',
      'year-only',
    ]);
    expect(ids(const FootprintTimeFilter(year: 2022, month: 8)), ['august']);
    expect(
      ids(
        const FootprintTimeFilter(
          year: 2022,
          monthUnknownOnly: true,
        ),
      ),
      ['year-only'],
    );
    expect(ids(const FootprintTimeFilter(unknownOnly: true)), ['unknown']);
  });

  test('location resolution reuses footprint then linked photo metadata', () {
    final direct = footprint(
      'direct',
      name: '东京塔',
      city: '东京',
      region: '东京都',
      country: '日本',
    );
    final linked = footprint(
      'linked',
      name: '照片足迹',
      photoIds: const ['photo-1'],
    );
    final photo = Photo(
      id: 'photo-1',
      path: '/tmp/photo.jpg',
      footprintId: 'linked',
      locationName: '悉尼歌剧院',
      locationCity: '悉尼',
      locationRegion: '新南威尔士州',
      locationCountry: '澳大利亚',
    );
    final items = service.buildItems([direct, linked], photos: [photo]);

    expect(items[0].location.pathLabel, '日本 · 东京都 · 东京');
    expect(items[0].displayTitle, '东京塔');
    expect(items[1].location.pathLabel, '澳大利亚 · 新南威尔士州 · 悉尼');
    expect(items[1].displayTitle, '悉尼歌剧院');
  });

  test('unresolved GPS and invalid GPS remain distinct', () {
    final items = service.buildItems([
      footprint('pending', name: '照片足迹'),
      footprint('invalid', name: '照片足迹', lat: 0, lng: 0),
    ]);

    expect(items[0].location.pathLabel, '地区待识别');
    expect(items[1].location.pathLabel, '待补地点');
    expect(items.every((item) => item.displayTitle == '未命名足迹'), isTrue);
  });

  test('structured reverse-geocoding fields drive region grouping', () {
    final item = service.buildItem(
      footprint(
        'yulong',
        name: '照片足迹',
        placeName: '玉龙雪山',
        country: '中国',
        countryCode: 'CN',
        administrativeArea: '云南省',
        subAdministrativeArea: '丽江市',
        city: '丽江市',
        district: '玉龙纳西族自治县',
        locationSource: PhotoLocationSource.reverseGeocoded,
      ),
    );

    expect(item.displayTitle, '玉龙雪山');
    expect(item.location.pathLabel, '中国 · 云南省 · 丽江市');
    expect(item.location.countryCode, 'CN');
    expect(item.location.district, '玉龙纳西族自治县');
    expect(item.location.hasStructuredLocation, isTrue);
    expect(item.searchText, contains('玉龙纳西族自治县'));
  });

  test('nearby city groups honestly and remote approximation is not pending',
      () {
    final items = service.buildItems([
      footprint(
        'sydney-offshore',
        name: '照片足迹',
        city: 'Sydney附近',
        administrativeArea: 'New South Wales',
        country: 'Australia',
        locationSource: PhotoLocationSource.nearbyCity,
        geocodingStatus: GeocodingStatus.approximate,
        nearbyCityName: 'Sydney',
        nearbyCityDistanceKm: 10.9,
      ),
      footprint(
        'remote-water',
        name: '照片足迹',
        geocodingStatus: GeocodingStatus.approximate,
        locationSource: PhotoLocationSource.reverseGeocoded,
      ),
    ]);

    expect(
      items.first.location.pathLabel,
      'Australia · New South Wales · Sydney附近',
    );
    expect(items.first.location.isApproximate, isTrue);
    expect(items.first.location.nearbyCityName, 'Sydney');
    expect(items.first.searchText, contains('sydney'));
    expect(items.last.location.pathLabel, '无行政区位置');
    expect(items.last.location.pathLabel, isNot('地区待识别'));

    final groups = service.group(
      items,
      mode: FootprintGroupMode.region,
      sort: FootprintSortMode.travelNewest,
    );
    expect(groups.map((group) => group.label), [
      'Australia · New South Wales · Sydney附近',
      '无行政区位置',
    ]);
  });

  test('search covers title, city, region, country and honest year', () {
    final items = service.buildItems([
      footprint(
        'dali',
        name: '洱海日落',
        city: '大理',
        region: '云南',
        country: '中国',
        precision: TimePrecision.yearMonth,
        year: 2024,
        month: 4,
      ),
      footprint(
        'tokyo',
        name: '东京塔',
        city: '东京',
        country: '日本',
      ),
    ]);

    Iterable<String> search(String query) {
      return service
          .filterAndSort(
            items,
            filter: FootprintCatalogFilter(query: query),
          )
          .map((item) => item.footprint.id);
    }

    expect(search('云南'), ['dali']);
    expect(search('大理'), ['dali']);
    expect(search('2024'), ['dali']);
    expect(search('日本'), ['tokyo']);
  });

  test('time and region groups preserve partial and unresolved records', () {
    final items = service.filterAndSort(
      service.buildItems([
        footprint(
          'month',
          city: '大理',
          region: '云南',
          country: '中国',
          precision: TimePrecision.yearMonth,
          year: 2026,
          month: 7,
        ),
        footprint(
          'year',
          precision: TimePrecision.year,
          year: 2026,
        ),
        footprint('unknown'),
      ]),
    );

    final timeGroups = service.group(
      items,
      mode: FootprintGroupMode.time,
      sort: FootprintSortMode.travelNewest,
    );
    final regionGroups = service.group(
      items,
      mode: FootprintGroupMode.region,
      sort: FootprintSortMode.travelNewest,
    );

    expect(timeGroups.map((group) => group.label), [
      '2026年 · 7月',
      '2026年 · 月份未知',
      '时间待补充',
    ]);
    expect(regionGroups.map((group) => group.label), [
      '中国 · 云南 · 大理',
      '地区待识别',
    ]);
  });

  test('region survives JSON and old JSON remains compatible', () {
    final current = footprint(
      'current',
      region: '广东',
      city: '广州',
      country: '中国',
    );
    final decoded = Footprint.fromJson(current.toJson());
    final legacy = Footprint.fromJson({
      'id': 'legacy',
      'name': '旧足迹',
      'lat': 1,
      'lng': 2,
      'type': 'attraction',
    });

    expect(decoded.region, '广东');
    expect(legacy.region, isNull);
  });
}
