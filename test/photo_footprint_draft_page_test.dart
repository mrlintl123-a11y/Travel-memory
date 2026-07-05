import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/features/photo/presentation/pages/photo_footprint_draft_page.dart';

void main() {
  test('photo with GPS but no takenAt cannot create an automatic footprint',
      () {
    final photo = Photo(
      id: 'gps-no-time',
      path: '/tmp/photo.jpg',
      lat: 31.2304,
      lng: 121.4737,
    );

    expect(photo.hasGps, isTrue);
    expect(photo.takenAt, isNull);
    expect(canCreatePhotoFootprint(photo), isFalse);
  });

  test('photo requires both GPS and takenAt to create an automatic footprint',
      () {
    final photo = Photo(
      id: 'ready',
      path: '/tmp/photo.jpg',
      lat: 31.2304,
      lng: 121.4737,
      takenAt: DateTime(2024, 5, 6, 7, 8, 9),
    );

    expect(canCreatePhotoFootprint(photo), isTrue);
  });
}
