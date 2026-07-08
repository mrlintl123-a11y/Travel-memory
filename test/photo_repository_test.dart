import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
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
}
