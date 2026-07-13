import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/place_search_service.dart';
import 'package:travel_mate/data/models/location_metadata.dart';
import 'package:travel_mate/features/photo/presentation/widgets/place_search_dialog.dart';

void main() {
  testWidgets('shows search mode and requires an explicit candidate selection',
      (tester) async {
    PlaceSearchResult? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                selected = await showPlaceSearchDialog(
                  context,
                  service: const _FakePlaceSearchService(),
                );
              },
              child: const Text('打开搜索'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开搜索'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前模式：已配置地点搜索服务'), findsOneWidget);
    expect(find.textContaining('手动模式：'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('place-search-query')),
      '故宫',
    );
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(find.text('故宫东门'), findsOneWidget);
    expect(find.textContaining('来源：系统在线地点服务'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('故宫博物院'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('故宫博物院'), findsOneWidget);
    expect(find.textContaining('来源：系统在线地点服务'), findsOneWidget);
    expect(selected, isNull, reason: '搜索结果不得自动采用第一项。');

    await tester.tap(find.text('故宫博物院'));
    await tester.pumpAndSettle();

    expect(selected?.name, '故宫博物院');
    expect(selected?.coordinateSystem, CoordinateReferenceSystem.wgs84);
    expect(selected?.lat, closeTo(39.916345, 0.00001));
    expect(selected?.lng, closeTo(116.397155, 0.00001));
  });

  testWidgets('identifies the finite offline directory without overclaiming',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showPlaceSearchDialog(
                context,
                service: const LocalPlaceSearchService(),
              ),
              child: const Text('打开离线搜索'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开离线搜索'));
    await tester.pumpAndSettle();

    expect(find.textContaining('离线有限目录；不能覆盖所有真实地点'), findsOneWidget);
  });

  testWidgets(
      'defaults to global and forwards an explicit country and GPS hint',
      (tester) async {
    final service = _CapturingPlaceSearchService();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showPlaceSearchDialog(
                context,
                service: service,
                proximityHint:
                    const PlaceSearchProximity(lat: 40.78, lng: -73.96),
              ),
              child: const Text('打开全球搜索'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开全球搜索'));
    await tester.pumpAndSettle();
    expect(find.text('全球'), findsOneWidget);
    expect(find.textContaining('不使用 IP 定位'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('place-search-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('美国').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('place-search-city')),
      'New York',
    );
    await tester.enterText(
      find.byKey(const ValueKey('place-search-query')),
      'Central Park',
    );
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(service.options?.scope, PlaceSearchScope.unitedStates);
    expect(service.options?.preferredCountryCode, 'US');
    expect(service.options?.cityHint, 'New York');
    expect(service.options?.proximity?.lat, 40.78);
    expect(find.text('Central Park'), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.textContaining('New York'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('来源：系统在线地点服务'), findsOneWidget);
  });

  testWidgets('other country scope requires an explicit country or region',
      (tester) async {
    final service = _CapturingPlaceSearchService();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showPlaceSearchDialog(
                context,
                service: service,
                initialScope: PlaceSearchScope.other,
              ),
              child: const Text('打开其他地区'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开其他地区'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('place-search-query')),
      'Paris',
    );
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(find.text('请先输入要搜索的国家或地区。'), findsOneWidget);
    expect(service.callCount, 0);
  });
}

class _FakePlaceSearchService implements PlaceSearchService {
  const _FakePlaceSearchService();

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    return const [
      PlaceSearchResult(
        id: 'east-gate',
        name: '故宫东门',
        lat: 39.9181,
        lng: 116.4040,
        city: '北京市',
        administrativeArea: '北京市',
        district: '东城区',
        country: '中国',
        provider: 'test-online',
        coordinateSystem: CoordinateReferenceSystem.gcj02,
        source: PlaceSearchResultSource.platformOnline,
      ),
      PlaceSearchResult(
        id: 'forbidden-city',
        name: '故宫博物院',
        lat: 39.917748748,
        lng: 116.403399477,
        city: '北京市',
        administrativeArea: '北京市',
        district: '东城区',
        country: '中国',
        address: '北京市东城区景山前街4号',
        provider: 'test-online',
        coordinateSystem: CoordinateReferenceSystem.gcj02,
        source: PlaceSearchResultSource.platformOnline,
      ),
    ];
  }
}

class _CapturingPlaceSearchService implements PlaceSearchService {
  PlaceSearchOptions? options;
  int callCount = 0;

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    callCount += 1;
    this.options = options;
    return const [
      PlaceSearchResult(
        id: 'central-park-us',
        name: 'Central Park',
        lat: 40.7829,
        lng: -73.9654,
        city: 'New York',
        administrativeArea: 'New York',
        country: 'United States',
        countryCode: 'US',
        address: 'New York, NY 10024',
        provider: 'test-online',
        source: PlaceSearchResultSource.platformOnline,
      ),
    ];
  }
}
