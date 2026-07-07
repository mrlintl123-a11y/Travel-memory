import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// ignore: implementation_imports
import 'package:image/src/util/rational.dart';
import 'package:travel_mate/core/services/local_image_import_service.dart';
import 'package:travel_mate/data/models/photo.dart';

void main() {
  late Directory tempDir;
  const service = LocalImageImportService();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_image_import_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('reads DateTimeOriginal and GPS coordinates from JPEG EXIF', () async {
    final file = File('${tempDir.path}/ready.jpg');
    await file.writeAsBytes(
      _jpegWithExif(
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

    final candidate = await service.inspectPath(
      file.path,
      source: PhotoSource.localFile,
    );

    expect(candidate.status, PhotoMetadataStatus.ready);
    expect(candidate.canCreateFootprint, isTrue);
    expect(candidate.takenAt, DateTime(2024, 5, 6, 7, 8, 9));
    expect(candidate.lat, closeTo(31.24175, 0.00001));
    expect(candidate.lng, closeTo(121.46917, 0.00001));
  });

  test('reads S/W GPS EXIF coordinates as negative values', () async {
    final file = File('${tempDir.path}/south_west.jpg');
    await file.writeAsBytes(
      _jpegWithExif(
        dateTimeOriginal: '2024:05:06 07:08:09',
        latitudeRef: 'S',
        latitude: [
          Rational(33, 1),
          Rational(51, 1),
          Rational(0, 1),
        ],
        longitudeRef: 'W',
        longitude: [
          Rational(151, 1),
          Rational(12, 1),
          Rational(0, 1),
        ],
      ),
    );

    final candidate = await service.inspectPath(
      file.path,
      source: PhotoSource.localFile,
    );

    expect(candidate.status, PhotoMetadataStatus.ready);
    expect(candidate.lat, closeTo(-33.85, 0.00001));
    expect(candidate.lng, closeTo(-151.2, 0.00001));
  });

  test('marks JPEG with taken time but no GPS as missing GPS', () async {
    final file = File('${tempDir.path}/missing_gps.jpg');
    await file.writeAsBytes(
      _jpegWithExif(dateTimeOriginal: '2024:05:06 07:08:09'),
    );

    final candidate = await service.inspectPath(
      file.path,
      source: PhotoSource.localFile,
    );

    expect(candidate.status, PhotoMetadataStatus.missingGps);
    expect(candidate.canCreateFootprint, isFalse);
    expect(candidate.takenAt, DateTime(2024, 5, 6, 7, 8, 9));
    expect(candidate.hasGps, isFalse);
  });

  test('reads GPS metadata directly from image bytes', () {
    final bytes = _jpegWithExif(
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
    );

    final candidate = service.inspectBytes(
      bytes,
      fileName: 'album-photo.jpg',
      source: PhotoSource.gallery,
    );

    expect(candidate.status, PhotoMetadataStatus.ready);
    expect(candidate.takenAt, DateTime(2024, 5, 6, 7, 8, 9));
    expect(candidate.lat, closeTo(31.24175, 0.00001));
    expect(candidate.lng, closeTo(121.46917, 0.00001));
  });

  test('marks unsupported image formats explicitly', () async {
    final file = File('${tempDir.path}/photo.heic');
    await file.writeAsBytes(const [0, 1, 2, 3]);

    final candidate = await service.inspectPath(
      file.path,
      source: PhotoSource.localFile,
    );

    expect(candidate.status, PhotoMetadataStatus.unsupportedFormat);
    expect(candidate.canCreateFootprint, isFalse);
  });

  test('marks iCloud placeholder paths as unreadable', () async {
    final candidate = await service.inspectPath(
      '${tempDir.path}/photo.jpg.icloud',
      source: PhotoSource.localFolder,
    );

    expect(candidate.status, PhotoMetadataStatus.unreadablePath);
    expect(candidate.canCreateFootprint, isFalse);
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
