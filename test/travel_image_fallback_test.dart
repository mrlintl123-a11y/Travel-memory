import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:travel_mate/shared/widgets/travel_image.dart';

void main() {
  late Directory tempDirectory;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'travel_image_fallback_',
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  testWidgets(
    'external unavailable always uses memory placeholder and ignores sources',
    (tester) async {
      final bundle = _RecordingAssetBundle();
      await tester.pumpWidget(
        _host(
          const TravelImage(
            filePath: '/Finder/stale-original.jpg',
            url: 'https://example.test/stale-original.jpg',
            externalPhotoUnavailable: true,
            width: 300,
            height: 180,
            borderRadius: BorderRadius.all(Radius.circular(18)),
          ),
          bundle: bundle,
        ),
      );
      await tester.pump();

      expect(
        find.byKey(
          const ValueKey(
            'travel-image-placeholder-externalUnavailable',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('原照片不可用'), findsOneWidget);
      expect(find.text('请重新关联或重新导入'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(bundle.requestedAssets, isEmpty);
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        const BorderRadius.all(Radius.circular(18)),
      );
    },
  );

  testWidgets('null empty and whitespace sources never request an asset',
      (tester) async {
    for (final path in <String?>[null, '', '   \t  ']) {
      final bundle = _RecordingAssetBundle();
      await tester.pumpWidget(
        _host(
          TravelImage(filePath: path, width: 300, height: 180),
          bundle: bundle,
        ),
      );
      await tester.pump();

      expect(
        find.byKey(
          const ValueKey('travel-image-placeholder-noSource'),
        ),
        findsOneWidget,
        reason: 'path=$path',
      );
      expect(bundle.requestedAssets, isEmpty, reason: 'path=$path');
      expect(tester.takeException(), isNull, reason: 'path=$path');
    }
  });

  testWidgets('missing and unreadable local paths use safe placeholder',
      (tester) async {
    for (final path in [
      '${tempDirectory.path}/missing.jpg',
      tempDirectory.path,
    ]) {
      await tester.pumpWidget(
        _host(TravelImage(filePath: path, width: 300, height: 180)),
      );
      await _pumpImageFrames(tester);

      expect(
        find.byKey(
          const ValueKey('travel-image-placeholder-localUnavailable'),
        ),
        findsOneWidget,
        reason: path,
      );
      expect(find.text('照片无法读取'), findsOneWidget, reason: path);
      expect(tester.takeException(), isNull, reason: path);
    }
  });

  testWidgets('image decode failure is handled without asynchronous exception',
      (tester) async {
    final corrupt = File('${tempDirectory.path}/corrupt.jpg');
    corrupt.writeAsBytesSync(const [0, 1, 2, 3, 4, 5], flush: true);

    await tester.pumpWidget(
      _host(TravelImage(filePath: corrupt.path, width: 300, height: 180)),
    );

    expect(
      find.byKey(
        const ValueKey('travel-image-placeholder-localUnavailable'),
      ),
      findsOneWidget,
    );
    expect(find.text('照片无法读取'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid explicit asset falls back once without asset recursion',
      (tester) async {
    final bundle = _RecordingAssetBundle();
    const missingAsset = 'assets/images/not-present.png';

    await tester.pumpWidget(
      _host(
        const TravelImage(
          assetPath: missingAsset,
          width: 300,
          height: 180,
        ),
        bundle: bundle,
      ),
    );
    await _pumpImageFrames(tester);

    expect(bundle.requestedAssets, hasLength(1));
    expect(bundle.requestedAssets.single, 'AssetManifest.bin');
    expect(
      bundle.requestedAssets,
      isNot(contains('assets/images/placeholder.png')),
    );
    expect(
      find.byKey(
        const ValueKey('travel-image-placeholder-assetUnavailable'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('valid app-private and Finder files still render normally',
      (tester) async {
    final privatePhoto = File('${tempDirectory.path}/imported_photos/app.jpg');
    privatePhoto.parent.createSync(recursive: true);
    privatePhoto.writeAsBytesSync(_jpegBytes(), flush: true);
    final finderPhoto = File('${tempDirectory.path}/Finder/original.jpg');
    finderPhoto.parent.createSync(recursive: true);
    finderPhoto.writeAsBytesSync(_jpegBytes(), flush: true);

    for (final file in [privatePhoto, finderPhoto]) {
      await tester.pumpWidget(
        _host(TravelImage(filePath: file.path, width: 300, height: 180)),
      );
      await _pumpImageFrames(tester);

      expect(find.byType(Image), findsOneWidget, reason: file.path);
      expect(
        find.byKey(
          const ValueKey('travel-image-placeholder-localUnavailable'),
        ),
        findsNothing,
        reason: file.path,
      );
      expect(tester.takeException(), isNull, reason: file.path);
    }
  });
}

Widget _host(Widget child, {_RecordingAssetBundle? bundle}) {
  final app = MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );
  if (bundle == null) return app;
  return DefaultAssetBundle(bundle: bundle, child: app);
}

Future<void> _pumpImageFrames(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

Uint8List _jpegBytes() {
  final image = img.Image(width: 4, height: 4);
  for (final pixel in image) {
    pixel
      ..r = 32
      ..g = 96
      ..b = 160
      ..a = 255;
  }
  return Uint8List.fromList(img.encodeJpg(image));
}

class _RecordingAssetBundle extends CachingAssetBundle {
  final List<String> requestedAssets = [];

  @override
  Future<ByteData> load(String key) {
    requestedAssets.add(key);
    return Future<ByteData>.error(
      FlutterError('Unexpected test asset request: $key'),
    );
  }
}
