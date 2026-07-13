import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/features/photo/presentation/pages/photo_footprint_draft_page.dart';

void main() {
  test('photo with GPS but no takenAt can create a footprint', () {
    final photo = Photo(
      id: 'gps-no-time',
      path: '/tmp/photo.jpg',
      lat: 31.2304,
      lng: 121.4737,
    );

    expect(photo.hasGps, isTrue);
    expect(photo.takenAt, isNull);
    expect(canCreatePhotoFootprint(photo), isTrue);
  });

  test('photo with GPS and exact time can create a footprint', () {
    final photo = Photo(
      id: 'ready',
      path: '/tmp/photo.jpg',
      lat: 31.2304,
      lng: 121.4737,
      takenAt: DateTime(2024, 5, 6, 7, 8, 9),
    );

    expect(canCreatePhotoFootprint(photo), isTrue);
  });

  test('zero coordinates are never treated as valid GPS', () {
    final photo = Photo(
      id: 'zero-gps',
      path: '/tmp/photo.jpg',
      lat: 0,
      lng: 0,
      takenAt: DateTime(2024, 5, 6),
    );

    expect(photo.hasGps, isFalse);
    expect(canCreatePhotoFootprint(photo), isFalse);
  });

  test('manual location source and duplicate fields survive JSON round trip',
      () {
    final photo = Photo(
      id: 'manual-location',
      path: '/app/imported.jpg',
      lat: 35.658581,
      lng: 139.745438,
      takenAt: DateTime(2024, 5, 6),
      locationSource: PhotoLocationSource.geocoded,
      assetId: 'asset-1',
      sourcePath: '/finder/original.jpg',
      originalFileName: 'original.jpg',
      fileSize: 1234,
      sourceModifiedAt: DateTime(2024, 5, 7),
      contentHash: 'abc123',
      importedAt: DateTime(2024, 5, 8),
    );

    final decoded = Photo.fromJson(photo.toJson());

    expect(decoded.locationSource, PhotoLocationSource.geocoded);
    expect(decoded.assetId, 'asset-1');
    expect(decoded.sourcePath, '/finder/original.jpg');
    expect(decoded.originalFileName, 'original.jpg');
    expect(decoded.fileSize, 1234);
    expect(decoded.contentHash, 'abc123');
    expect(decoded.importedAt, DateTime(2024, 5, 8));
  });
}
