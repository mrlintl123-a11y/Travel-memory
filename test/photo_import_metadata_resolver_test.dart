import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// ignore: implementation_imports
import 'package:image/src/util/rational.dart';
import 'package:travel_mate/core/services/photo_import_metadata_resolver.dart';

void main() {
  const resolver = PhotoImportMetadataResolver();

  test('falls back to async GPS when embedded coordinates are invalid',
      () async {
    final result = await resolver.resolve(
      fileName: 'album-photo.jpg',
      embeddedGps: (lat: 0, lng: 0),
      asyncGpsLoader: () async => (lat: 31.2304, lng: 121.4737),
      fallbackTakenAt: DateTime(2024, 5, 6, 7, 8, 9),
    );

    expect(result.lat, 31.2304);
    expect(result.lng, 121.4737);
    expect(result.takenAt, DateTime(2024, 5, 6, 7, 8, 9));
    expect(result.warning, isNull);
  });

  test('falls back to original JPEG EXIF bytes when async GPS is missing',
      () async {
    final result = await resolver.resolve(
      fileName: 'album-photo.jpg',
      asyncGpsLoader: () async => null,
      originBytesLoader: () async => _jpegWithExif(
        dateTimeOriginal: '2024:05:06 07:08:09',
        latitudeRef: 'N',
        latitude: [
          Rational(31, 1),
          Rational(14, 1),
          Rational(3030, 100),
        ],
        longitudeRef: 'E',
        longitude: [
          Rational(121, 1),
          Rational(28, 1),
          Rational(900, 100),
        ],
      ),
    );

    expect(result.lat, closeTo(31.24175, 0.00001));
    expect(result.lng, closeTo(121.46917, 0.00001));
    expect(result.takenAt, DateTime(2024, 5, 6, 7, 8, 9));
    expect(result.warning, isNull);
  });

  test('does not treat 0,0 as valid GPS', () async {
    final result = await resolver.resolve(
      fileName: 'zero.jpg',
      embeddedGps: (lat: 0.0, lng: 0.0),
      asyncGpsLoader: () async => (lat: 0.0, lng: 0.0),
      fallbackTakenAt: DateTime(2024, 5, 6, 7, 8, 9),
    );

    expect(result.hasGps, isFalse);
    expect(result.lat, isNull);
    expect(result.lng, isNull);
  });

  test('explains iCloud original availability when GPS cannot be read',
      () async {
    final result = await resolver.resolve(
      fileName: 'IMG_0001.HEIC',
      asyncGpsLoader: () async => null,
      originLocallyAvailableLoader: () async => false,
      fallbackTakenAt: DateTime(2024, 5, 6, 7, 8, 9),
    );

    expect(result.hasGps, isFalse);
    expect(result.warning, contains('iCloud 原图尚未下载'));
  });
}

Uint8List _jpegWithExif({
  String? dateTimeOriginal,
  String? latitudeRef,
  List<Rational>? latitude,
  String? longitudeRef,
  List<Rational>? longitude,
}) {
  final image = img.Image(width: 2, height: 2);
  final exif = img.ExifData();

  if (dateTimeOriginal != null) {
    exif.imageIfd.sub['exif'][0x9003] = img.IfdValueAscii(dateTimeOriginal);
  }

  final hasGps = latitudeRef != null ||
      latitude != null ||
      longitudeRef != null ||
      longitude != null;
  if (hasGps) {
    final gps = exif.imageIfd.sub['gps'];
    if (latitudeRef != null) gps[0x0001] = img.IfdValueAscii(latitudeRef);
    if (latitude != null) {
      gps[0x0002] = img.IfdValueRational.list(latitude);
    }
    if (longitudeRef != null) gps[0x0003] = img.IfdValueAscii(longitudeRef);
    if (longitude != null) {
      gps[0x0004] = img.IfdValueRational.list(longitude);
    }
  }

  final jpeg = Uint8List.fromList(img.encodeJpg(image));
  final withExif = img.injectJpgExif(jpeg, exif);
  if (withExif == null) {
    fail('Unable to inject EXIF into test JPEG.');
  }
  return withExif;
}
