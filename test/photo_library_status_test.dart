import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/photo_library_status.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';

void main() {
  final footprint = Footprint(
    id: 'footprint-1',
    name: '东京塔',
    lat: 35.65,
    lng: 139.74,
    photoIds: const ['generated-photo'],
  );
  final resolver = PhotoLibraryStatusResolver([footprint]);

  test('GPS without footprint is ready to generate', () {
    final facts = resolver.factsFor(
      Photo(id: 'ready', path: '/tmp/a.jpg', lat: 1, lng: 2),
    );
    expect(facts.ready, isTrue);
    expect(facts.generated, isFalse);
  });

  test('missing or invalid GPS needs location', () {
    expect(
      resolver.factsFor(Photo(id: 'none', path: '/tmp/a.jpg')).needsLocation,
      isTrue,
    );
    expect(
      resolver
          .factsFor(Photo(id: 'zero', path: '/tmp/a.jpg', lat: 0, lng: 0))
          .needsLocation,
      isTrue,
    );
  });

  test('actual footprint photoIds marks photo as generated', () {
    final facts = resolver.factsFor(
      Photo(id: 'generated-photo', path: '/tmp/a.jpg', lat: 1, lng: 2),
    );
    expect(facts.generated, isTrue);
    expect(facts.ready, isFalse);
  });

  test('unknown, year and year-month all remain time pending', () {
    final photos = [
      Photo(id: 'unknown', path: '/tmp/a.jpg'),
      Photo(
        id: 'year',
        path: '/tmp/b.jpg',
        timePrecision: TimePrecision.year,
        takenYear: 2019,
      ),
      Photo(
        id: 'month',
        path: '/tmp/c.jpg',
        timePrecision: TimePrecision.yearMonth,
        takenYear: 2022,
        takenMonth: 8,
      ),
    ];
    expect(
      photos.every((photo) => resolver.factsFor(photo).needsTime),
      isTrue,
    );
  });
}
