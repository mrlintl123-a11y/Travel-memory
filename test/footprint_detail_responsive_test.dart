import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/features/footprint/presentation/pages/footprint_detail_page.dart';
import 'package:travel_mate/shared/widgets/travel_image.dart';

void main() {
  group('FootprintDetailLayoutMetrics', () {
    test('uses a bounded 55/45 two-column layout on a wide window', () {
      final metrics = FootprintDetailLayoutMetrics.resolve(
        viewportWidth: 1440,
        viewportHeight: 900,
      );

      expect(metrics.isWide, isTrue);
      expect(
        metrics.contentWidth,
        FootprintDetailLayoutMetrics.maxContentWidth,
      );
      expect(
        metrics.previewWidth,
        closeTo(
          (metrics.contentWidth - metrics.columnGap) *
              FootprintDetailLayoutMetrics.widePhotoFraction,
          0.01,
        ),
      );
      expect(
        metrics.contentWidth - metrics.columnGap - metrics.previewWidth,
        greaterThanOrEqualTo(
          FootprintDetailLayoutMetrics.minimumInformationWidth,
        ),
      );
      expect(
        metrics.previewMaxHeight,
        FootprintDetailLayoutMetrics.maxWidePreviewHeight,
      );
    });

    test('keeps a compact vertical layout below the desktop breakpoint', () {
      final metrics = FootprintDetailLayoutMetrics.resolve(
        viewportWidth: 840,
        viewportHeight: 780,
      );

      expect(metrics.isWide, isFalse);
      expect(metrics.columnGap, 0);
      expect(metrics.previewWidth, lessThanOrEqualTo(720));
      expect(
        metrics.previewMaxHeight,
        lessThanOrEqualTo(
          FootprintDetailLayoutMetrics.maxCompactPreviewHeight,
        ),
      );
    });

    test('portrait and landscape previews stay within deliberate bounds', () {
      final metrics = FootprintDetailLayoutMetrics.resolve(
        viewportWidth: 1280,
        viewportHeight: 820,
      );
      final portrait = Photo(
        id: 'portrait',
        path: '/missing/portrait.jpg',
        width: 2000,
        height: 3000,
      );
      final landscape = Photo(
        id: 'landscape',
        path: '/missing/landscape.jpg',
        width: 4000,
        height: 1000,
      );

      expect(
        metrics.previewHeightFor(portrait),
        metrics.previewMaxHeight,
      );
      expect(metrics.previewHeightFor(landscape), 240);
      expect(
        metrics.previewHeightFor(portrait),
        lessThanOrEqualTo(
          FootprintDetailLayoutMetrics.maxWidePreviewHeight,
        ),
      );
    });
  });

  testWidgets('photo preview opens and closes a zoomable full-window viewer',
      (tester) async {
    const previewWidth = 600.0;
    const previewHeight = 300.0;
    final photo = Photo(
      id: 'viewer-photo',
      path: '/missing/viewer-photo.jpg',
      width: 4000,
      height: 3000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: FootprintPhotoPreview(
              photo: photo,
              width: previewWidth,
              height: previewHeight,
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const Key('footprint-photo-preview'))),
      const Size(previewWidth, previewHeight),
    );
    expect(
      tester.widget<TravelImage>(find.byType(TravelImage)).fit,
      BoxFit.contain,
    );

    await tester.tap(find.byKey(const Key('footprint-photo-viewer-entry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('footprint-photo-viewer')), findsOneWidget);
    final viewer = tester.widget<InteractiveViewer>(
      find.byKey(const Key('footprint-photo-interactive-viewer')),
    );
    expect(viewer.minScale, 0.8);
    expect(viewer.maxScale, 5);

    await tester.tap(find.byKey(const Key('footprint-photo-viewer-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('footprint-photo-viewer')), findsNothing);
  });
}
