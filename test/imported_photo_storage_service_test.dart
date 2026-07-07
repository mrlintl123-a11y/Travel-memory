import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5]);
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
  });

  test('uses content hash for stable duplicate imports', () async {
    final bytes = Uint8List.fromList([9, 8, 7]);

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
}
