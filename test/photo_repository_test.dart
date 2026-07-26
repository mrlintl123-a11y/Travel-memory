import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/imported_photo_storage_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory tempDir;
  late PhotoRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('photo_repository_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
    ]);
    repository = PhotoRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('delete removes photo and clears footprint photo references', () async {
    final db = DatabaseService.instance;
    final photo = Photo(id: 'photo-1', path: '/tmp/missing.jpg');
    final footprint = Footprint(
      id: 'fp-1',
      name: '上海',
      lat: 31.2304,
      lng: 121.4737,
      photoIds: const ['photo-1', 'photo-2'],
    );

    await db.photos.put(photo.id, photo.toJson());
    await db.footprints.put(footprint.id, footprint.toJson());

    await repository.delete(photo.id);

    expect(db.photos.get(photo.id), isNull);
    final storedFootprint = Footprint.fromJson(
      Map<String, dynamic>.from(db.footprints.get(footprint.id) as Map),
    );
    expect(storedFootprint.photoIds, const ['photo-2']);
  });

  test('findDuplicate prefers asset id and content hash across paths',
      () async {
    final contentHash = List.filled(64, 'a').join();
    await repository.create(
      Photo(
        id: 'photo-asset',
        path: '/app/first-aaaaaaaaaaaaaaaaaaaa.jpg',
        assetId: 'asset-123',
        contentHash: contentHash,
      ),
    );

    expect(repository.findDuplicate(assetId: 'asset-123')?.id, 'photo-asset');
    expect(
      repository.findDuplicate(contentHash: contentHash)?.id,
      'photo-asset',
    );
    expect(repository.findDuplicate(assetId: 'different'), isNull);
  });

  test('different hashes are never skipped by identical weak metadata',
      () async {
    final takenAt = DateTime(2024, 5, 6, 7, 8, 9);
    await repository.create(
      Photo(
        id: 'existing-different-content',
        path: '/app/existing.jpg',
        contentHash: List.filled(64, 'a').join(),
        takenAt: takenAt,
        fileSize: 2048,
        width: 4000,
        height: 3000,
      ),
    );

    final duplicate = repository.findDuplicate(
      contentHash: List.filled(64, 'b').join(),
      takenAt: takenAt,
      fileSize: 2048,
      width: 4000,
      height: 3000,
    );

    expect(duplicate, isNull);
  });

  test('private copy is deleted only after its last record is removed',
      () async {
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => tempDir,
    );
    final privateRepository = PhotoRepository(
      DatabaseService.instance,
      photoStorage: storage,
    );
    final storedPath = await storage.importBytes(
      Uint8List.fromList(const [1, 2, 3, 4]),
      preferredFileName: 'duplicate.jpg',
    );
    await privateRepository.create(Photo(id: 'first', path: storedPath));
    await privateRepository.create(Photo(id: 'second', path: storedPath));

    await privateRepository.delete('first');
    expect(await File(storedPath).exists(), isTrue);

    await privateRepository.delete('second');
    expect(await File(storedPath).exists(), isFalse);
  });

  test('never deletes a Finder source path outside app private storage',
      () async {
    final storage = ImportedPhotoStorageService(
      baseDirectoryResolver: () async => tempDir,
    );
    final privateRepository = PhotoRepository(
      DatabaseService.instance,
      photoStorage: storage,
    );
    final finderOriginal = File('${tempDir.path}/finder-original.jpg');
    await finderOriginal.writeAsBytes(const [9, 8, 7]);
    await privateRepository.create(
      Photo(id: 'finder-record', path: finderOriginal.path),
    );

    await privateRepository.delete('finder-record');

    expect(await finderOriginal.exists(), isTrue);
  });

  test('deletion impact includes footprint list and its linked trip', () async {
    final db = DatabaseService.instance;
    final photo = Photo(id: 'impact-photo', path: '/tmp/impact.jpg');
    final footprint = Footprint(
      id: 'impact-footprint',
      name: '东京塔',
      lat: 35.658581,
      lng: 139.745438,
      photoIds: const ['impact-photo'],
      tripId: 'trip-japan',
    );
    await db.photos.put(photo.id, photo.toJson());
    await db.footprints.put(footprint.id, footprint.toJson());

    final impact = repository.deletionImpactFor(const ['impact-photo']);

    expect(impact.footprintIds, const {'impact-footprint'});
    expect(impact.tripIds, const {'trip-japan'});
  });
}
