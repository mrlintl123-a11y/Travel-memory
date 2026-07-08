import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:travel_mate/core/services/imported_photo_storage_service.dart';

void main() {
  late Directory tempDir;
  late ImportedPhotoStorageService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('imported_photo_storage_');
    service = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => tempDir,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('copies imported photo into app-owned storage', () async {
    final source = File('${tempDir.path}/Original Photo.JPG');
    final bytes = _jpegBytes();
    await source.writeAsBytes(bytes);

    final storedPath = await service.importFile(source);
    final storedFile = File(storedPath);

    expect(storedPath, contains('/imported_photos/Original_Photo-'));
    expect(storedPath, endsWith('.jpg'));
    expect(await storedFile.readAsBytes(), bytes);

    await source.delete();

    expect(await source.exists(), isFalse);
    expect(await storedFile.exists(), isTrue);
    expect(await storedFile.readAsBytes(), bytes);
    expect(img.decodeImage(await storedFile.readAsBytes()), isNotNull);
  });

  test('uses content hash for stable duplicate imports', () async {
    final bytes = _jpegBytes();

    final first = await service.importBytes(
      bytes,
      preferredFileName: 'snow.jpg',
    );
    final second = await service.importBytes(
      bytes,
      preferredFileName: 'snow.jpg',
    );

    expect(second, first);
    expect(await File(first).readAsBytes(), bytes);
  });

  test('imports multiple folder images into app-owned storage', () async {
    final firstSource = File('${tempDir.path}/folder-a.jpg');
    final secondSource = File('${tempDir.path}/folder-b.jpg');
    await firstSource.writeAsBytes(_jpegBytes(red: 40));
    await secondSource.writeAsBytes(_jpegBytes(red: 90));

    final storedPaths = <String>[
      await service.importFilePath(firstSource.path),
      await service.importFilePath(secondSource.path),
    ];

    expect(storedPaths, hasLength(2));
    expect(storedPaths.toSet(), hasLength(2));
    for (final path in storedPaths) {
      expect(path, contains('/imported_photos/'));
      expect(await File(path).exists(), isTrue);
      expect(img.decodeImage(await File(path).readAsBytes()), isNotNull);
    }
  });
}

Uint8List _jpegBytes({int red = 32}) {
  final image = img.Image(width: 4, height: 4);
  for (final pixel in image) {
    pixel
      ..r = red
      ..g = 96
      ..b = 160
      ..a = 255;
  }
  return Uint8List.fromList(img.encodeJpg(image));
}
