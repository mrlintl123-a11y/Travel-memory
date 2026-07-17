import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/features/photo/presentation/pages/photo_detail_page.dart';
import 'package:travel_mate/features/photo/presentation/pages/photo_gallery_page.dart';
import 'package:travel_mate/features/share/presentation/pages/poster_preview_page.dart';
import 'package:travel_mate/features/share/presentation/widgets/poster_painter.dart';

void main() {
  late Directory root;
  late PhotoRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp(
      'external_photo_placeholder_',
    );
    Hive.init(p.join(root.path, 'hive'));
    await Future.wait([
      for (final name in _boxNames) Hive.openBox<dynamic>(name),
    ]);
    repository = PhotoRepository(DatabaseService.instance);
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets(
    'restored external photo loads from repository and renders in Gallery and Detail',
    (tester) async {
      final finderOriginal = File(
        p.join(root.path, 'Finder', 'original.jpg'),
      );
      finderOriginal.parent.createSync(recursive: true);
      finderOriginal.writeAsBytesSync(const [9, 8, 7, 6], flush: true);
      final originalBytes = finderOriginal.readAsBytesSync();
      final originalModifiedAt = finderOriginal.lastModifiedSync();

      final restored = Photo(
        id: 'external-restored',
        path: '',
        storageState: PhotoStorageState.externalUnavailable,
        originalFileName: 'original.jpg',
      );
      final persisted = restored.toJson();
      expect(persisted['path'], isNull);
      await tester.runAsync(
        () => DatabaseService.instance.photos.put(restored.id, persisted),
      );

      final repositoryPhoto = repository.getById(restored.id);
      expect(repositoryPhoto, isNotNull);
      expect(repositoryPhoto!.path, isEmpty);
      expect(
        repositoryPhoto.storageState,
        PhotoStorageState.externalUnavailable,
      );

      final galleryBundle = _RecordingAssetBundle();
      await _pumpPage(
        tester,
        const PhotoGalleryPage(),
        bundle: galleryBundle,
      );
      _expectExternalUnavailable(tester);
      expect(galleryBundle.requestedAssets, isEmpty);

      final detailBundle = _RecordingAssetBundle();
      await _pumpPage(
        tester,
        const PhotoDetailPage(photoId: 'external-restored'),
        bundle: detailBundle,
      );
      _expectExternalUnavailable(tester);
      expect(detailBundle.requestedAssets, isEmpty);

      expect(finderOriginal.readAsBytesSync(), originalBytes);
      expect(finderOriginal.lastModifiedSync(), originalModifiedAt);
    },
  );

  testWidgets('missing local photo safely falls back in Gallery and Detail',
      (tester) async {
    final photo = Photo(
      id: 'missing-local',
      path: p.join(root.path, 'imported_photos', 'missing.jpg'),
      storageState: PhotoStorageState.available,
    );
    await tester.runAsync(
      () => DatabaseService.instance.photos.put(photo.id, photo.toJson()),
    );

    await _pumpPage(tester, const PhotoGalleryPage());
    _expectLocalUnavailable(tester);

    await _pumpPage(
      tester,
      const PhotoDetailPage(photoId: 'missing-local'),
    );
    _expectLocalUnavailable(tester);
  });

  testWidgets('decode failure safely falls back in Gallery and Detail',
      (tester) async {
    final corruptFile = File(
      p.join(root.path, 'imported_photos', 'corrupt.jpg'),
    );
    corruptFile.parent.createSync(recursive: true);
    corruptFile.writeAsBytesSync(const [0, 1, 2, 3, 4, 5], flush: true);
    final photo = Photo(
      id: 'corrupt-local',
      path: corruptFile.path,
      storageState: PhotoStorageState.available,
    );
    await tester.runAsync(
      () => DatabaseService.instance.photos.put(photo.id, photo.toJson()),
    );

    await _pumpPage(tester, const PhotoGalleryPage());
    _expectLocalUnavailable(tester);

    await _pumpPage(
      tester,
      const PhotoDetailPage(photoId: 'corrupt-local'),
    );
    _expectLocalUnavailable(tester);
  });

  testWidgets('poster preview skips empty and missing photo paths',
      (tester) async {
    final trip = Trip(
      id: 'poster-trip',
      title: '安全海报',
      startDate: DateTime.utc(2026, 7, 1),
      endDate: DateTime.utc(2026, 7, 2),
    );
    final data = TripPosterData(
      trip,
      photos: [
        const TripPosterPhoto(id: 'external', path: ''),
        TripPosterPhoto(
          id: 'missing',
          path: p.join(root.path, 'missing-poster.jpg'),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: PosterPreviewPage(data: data),
        ),
      ),
    );
    await _pumpFrames(tester);

    expect(find.byType(PosterPreviewPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  _RecordingAssetBundle? bundle,
}) async {
  Widget app = ProviderScope(
    child: MaterialApp(home: page),
  );
  if (bundle != null) {
    app = DefaultAssetBundle(bundle: bundle, child: app);
  }
  await tester.pumpWidget(app);
  await _pumpFrames(tester);
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

void _expectExternalUnavailable(WidgetTester tester) {
  expect(
    find.byKey(
      const ValueKey('travel-image-placeholder-externalUnavailable'),
    ),
    findsOneWidget,
  );
  expect(find.text('原照片不可用'), findsOneWidget);
  expect(find.text('请重新关联或重新导入'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void _expectLocalUnavailable(WidgetTester tester) {
  expect(
    find.byKey(
      const ValueKey('travel-image-placeholder-localUnavailable'),
    ),
    findsOneWidget,
  );
  expect(find.text('照片无法读取'), findsOneWidget);
  expect(tester.takeException(), isNull);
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

const _boxNames = [
  StorageKeys.boxTrips,
  StorageKeys.boxFootprints,
  StorageKeys.boxPhotos,
  StorageKeys.boxGuides,
  StorageKeys.boxSettings,
  StorageKeys.boxAuth,
  StorageKeys.boxAdmin,
  StorageKeys.boxMetadata,
];
