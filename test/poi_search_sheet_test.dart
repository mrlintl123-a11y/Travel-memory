import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/place_search_service.dart';
import 'package:travel_mate/features/map/presentation/widgets/poi_search_sheet.dart';

void main() {
  testWidgets(
      'POI sheet defaults to global, forwards scope and requires a manual pick',
      (tester) async {
    final service = _CapturingPoiService();
    PoiSearchSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                selection = await showModalBottomSheet<PoiSearchSelection>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => PoiSearchSheet(
                    service: service,
                    proximityHint: const PlaceSearchProximity(
                      lat: -33.86,
                      lng: 151.21,
                    ),
                  ),
                );
              },
              child: const Text('搜索 POI'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('搜索 POI'));
    await tester.pumpAndSettle();
    expect(find.text('全球'), findsOneWidget);
    expect(find.textContaining('不使用 IP'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('poi-search-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('澳大利亚').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('poi-search-city')),
      'Sydney',
    );
    await tester.enterText(
      find.byKey(const ValueKey('poi-search-query')),
      'Opera House',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(service.options?.scope, PlaceSearchScope.australia);
    expect(service.options?.preferredCountryCode, 'AU');
    expect(service.options?.cityHint, 'Sydney');
    expect(service.options?.proximity?.lng, 151.21);
    expect(find.text('悉尼歌剧院'), findsOneWidget);
    expect(find.textContaining('澳大利亚 · 新南威尔士州 · 悉尼'), findsOneWidget);
    expect(find.textContaining('Bennelong Point'), findsOneWidget);
    expect(
      find.textContaining('-33.856784, 151.215297 · WGS84'),
      findsOneWidget,
    );
    expect(find.textContaining('来源：系统在线地点服务'), findsOneWidget);
    expect(selection, isNull, reason: '搜索不得自动选择第一项');

    await tester.tap(find.text('悉尼歌剧院'));
    await tester.pumpAndSettle();
    expect(selection?.result.name, '悉尼歌剧院');
    expect(selection?.action, PoiSearchAction.locate);
  });

  testWidgets('POI sheet clearly labels the finite offline fallback',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => const PoiSearchSheet(
                  service: LocalPlaceSearchService(),
                ),
              ),
              child: const Text('打开离线 POI'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开离线 POI'));
    await tester.pumpAndSettle();

    expect(find.textContaining('离线有限目录'), findsOneWidget);
    expect(find.textContaining('默认搜索全球'), findsOneWidget);
  });
}

class _CapturingPoiService implements PlaceSearchService {
  PlaceSearchOptions? options;

  @override
  Future<List<PlaceSearchResult>> search(
    String query, {
    PlaceSearchOptions options = const PlaceSearchOptions(),
  }) async {
    this.options = options;
    return const [
      PlaceSearchResult(
        id: 'sydney-opera-house-online',
        name: '悉尼歌剧院',
        lat: -33.856784,
        lng: 151.215297,
        city: '悉尼',
        administrativeArea: '新南威尔士州',
        country: '澳大利亚',
        countryCode: 'AU',
        address: 'Bennelong Point, Sydney NSW',
        provider: 'test-online',
        source: PlaceSearchResultSource.platformOnline,
      ),
    ];
  }
}
