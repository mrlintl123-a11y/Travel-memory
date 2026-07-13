import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/photo_map_point_selection.dart';
import 'package:travel_mate/core/services/reverse_geocoding_service.dart';
import 'package:travel_mate/features/photo/presentation/widgets/photo_map_picker_dialog.dart';

void main() {
  testWidgets('selected map coordinate stays a draft until confirmation',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    PhotoMapPointSelection? returned;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                returned = await showDialog<PhotoMapPointSelection>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => const PhotoMapPickerDialog(
                    initialLat: -33.9173,
                    initialLng: 151.2313,
                    reverseGeocodingService: _FakeReverseGeocoder(),
                    showMapTiles: false,
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(returned, isNull);
    final confirm = tester.widget<FilledButton>(
      find.byKey(const Key('photo-map-picker-confirm')),
    );
    expect(confirm.onPressed, isNotNull);
    expect(returned, isNull);
    expect(find.textContaining('-33.917300'), findsOneWidget);

    await tester.tap(find.byKey(const Key('photo-map-picker-confirm')));
    await tester.pumpAndSettle();
    expect(returned, isNotNull);
    expect(returned!.isValid, isTrue);
    expect(returned!.lat, -33.9173);
    expect(returned!.lng, 151.2313);
  });

  testWidgets('cancel returns no point and writes nothing', (tester) async {
    PhotoMapPointSelection? returned = const PhotoMapPointSelection(
      lat: 1,
      lng: 1,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                returned = await showDialog<PhotoMapPointSelection>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => const PhotoMapPickerDialog(
                    showMapTiles: false,
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-map-picker-cancel')));
    await tester.pumpAndSettle();

    expect(returned, isNull);
  });
}

class _FakeReverseGeocoder implements ReverseGeocodingService {
  const _FakeReverseGeocoder();

  @override
  bool get requiresNetwork => false;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) async {
    return const ReverseGeocodingResult(
      placeName: '测试地点',
      city: '测试城市',
      country: '测试国家',
      provider: 'fake',
    );
  }
}
