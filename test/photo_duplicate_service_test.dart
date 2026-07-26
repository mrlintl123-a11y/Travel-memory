import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/imported_photo_storage_service.dart';
import 'package:travel_mate/core/services/photo_duplicate_service.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory tempDir;
  late PhotoRepository repository;
  late ImportedPhotoStorageService storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('photo_duplicates_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
    ]);
    storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => tempDir,
    );
    repository = PhotoRepository(
      DatabaseService.instance,
      photoStorage: storage,
    );
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('groups identical content as strong duplicates and recommends metadata',
      () async {
    final firstFile = File('${tempDir.path}/first.jpg');
    final secondFile = File('${tempDir.path}/second.jpg');
    await firstFile.writeAsBytes(List<int>.filled(100, 7));
    await secondFile.writeAsBytes(List<int>.filled(100, 7));
    await repository.create(
      Photo(id: 'plain', path: firstFile.path, width: 100, height: 100),
    );
    await repository.create(
      Photo(
        id: 'rich',
        path: secondFile.path,
        width: 100,
        height: 100,
        lat: 31.2304,
        lng: 121.4737,
        takenAt: DateTime(2024, 5, 6),
      ),
    );

    final groups =
        await PhotoDuplicateService(storage: storage).scan(repository);

    expect(groups, hasLength(1));
    expect(groups.single.confidence, PhotoDuplicateConfidence.strong);
    expect(groups.single.recommendedKeepId, 'rich');
    expect(repository.getById('plain')?.contentHash, isNotEmpty);
  });

  test('keeps metadata-only matches as suspected duplicates', () async {
    final firstFile = File('${tempDir.path}/IMG_100.jpg');
    final secondFile = File('${tempDir.path}/IMG_100 copy.jpg');
    await firstFile.writeAsBytes(List<int>.filled(100, 3));
    await secondFile.writeAsBytes(List<int>.filled(101, 4));
    await repository.create(
      Photo(
        id: 'first',
        path: firstFile.path,
        originalFileName: 'IMG_100.jpg',
        width: 4000,
        height: 3000,
        fileSize: 100,
        takenAt: DateTime(2024, 5, 6, 7, 8, 9),
        lat: 31.23040,
        lng: 121.47370,
      ),
    );
    await repository.create(
      Photo(
        id: 'second',
        path: secondFile.path,
        originalFileName: 'IMG_100 copy.jpg',
        width: 4000,
        height: 3000,
        fileSize: 101,
        takenAt: DateTime(2024, 5, 6, 7, 8, 11),
        lat: 31.23041,
        lng: 121.47371,
      ),
    );

    final groups =
        await PhotoDuplicateService(storage: storage).scan(repository);

    expect(groups, hasLength(1));
    expect(groups.single.confidence, PhotoDuplicateConfidence.suspected);
    expect(groups.single.photos, hasLength(2));
  });

  test('different hashes with identical metadata are only suspected', () async {
    final firstFile = File('${tempDir.path}/first-content.jpg');
    final secondFile = File('${tempDir.path}/second-content.jpg');
    await firstFile.writeAsBytes(List<int>.filled(128, 1));
    await secondFile.writeAsBytes(List<int>.filled(128, 2));
    final takenAt = DateTime(2024, 8, 9, 10, 11, 12);
    await repository.create(
      Photo(
        id: 'content-a',
        path: firstFile.path,
        width: 6000,
        height: 4000,
        fileSize: 128,
        takenAt: takenAt,
      ),
    );
    await repository.create(
      Photo(
        id: 'content-b',
        path: secondFile.path,
        width: 6000,
        height: 4000,
        fileSize: 128,
        takenAt: takenAt,
      ),
    );

    final groups =
        await PhotoDuplicateService(storage: storage).scan(repository);

    expect(groups, hasLength(1));
    expect(groups.single.confidence, PhotoDuplicateConfidence.suspected);
    expect(groups.single.reasons, contains('拍摄时间非常接近'));
    expect(groups.single.reasons, contains('图片尺寸相同'));
    expect(groups.single.reasons, contains('文件大小接近'));
    expect(repository.getById('content-a'), isNotNull);
    expect(repository.getById('content-b'), isNotNull);
    expect(
      repository.getById('content-a')!.contentHash,
      isNot(repository.getById('content-b')!.contentHash),
    );
  });
}
