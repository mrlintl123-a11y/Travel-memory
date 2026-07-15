import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_archive_validator.dart';
import 'package:travel_mate/core/services/backup_manifest.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';

void main() {
  late Directory tempDirectory;
  late Directory importedPhotosDirectory;
  late Directory outputDirectory;
  late Map<String, Box<dynamic>> boxes;
  late BackupService service;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'travel_mate_backup_',
    );
    importedPhotosDirectory = Directory(
      p.join(tempDirectory.path, 'support', 'imported_photos'),
    );
    outputDirectory = await Directory(
      p.join(tempDirectory.path, 'output'),
    ).create(recursive: true);
    Hive.init(p.join(tempDirectory.path, 'hive'));
    boxes = {
      for (final name in _backupBoxNames)
        name: await Hive.openBox<dynamic>(name),
    };
    await boxes[StorageKeys.boxMetadata]!.putAll({
      StorageKeys.metadataDataSchemaVersion:
          MigrationService.currentDataSchemaVersion,
      StorageKeys.metadataBackupFormatVersion:
          MigrationService.currentBackupFormatVersion,
      StorageKeys.metadataMigrationStatus:
          MigrationStatus.completed.storedValue,
      StorageKeys.metadataLastMigration: {
        'status': MigrationStatus.completed.storedValue,
      },
    });
    service = BackupService(
      tripsBox: boxes[StorageKeys.boxTrips],
      footprintsBox: boxes[StorageKeys.boxFootprints],
      photosBox: boxes[StorageKeys.boxPhotos],
      guidesBox: boxes[StorageKeys.boxGuides],
      settingsBox: boxes[StorageKeys.boxSettings],
      metadataBox: boxes[StorageKeys.boxMetadata],
      importedPhotosDirectoryResolver: () async => importedPhotosDirectory,
      clock: () => DateTime.utc(2026, 7, 15, 8, 30),
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('empty database backup contains the complete portable structure',
      () async {
    final destination = _destination(outputDirectory, 'empty');

    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final archive = await _readArchive(destination);

    expect(await result.file.exists(), isTrue);
    expect(result.manifest.tripCount, 0);
    expect(result.manifest.footprintCount, 0);
    expect(result.manifest.photoCount, 0);
    expect(result.manifest.dataSchemaVersion, 1);
    expect(result.manifest.backupFormatVersion, 1);
    expect(result.manifest.appVersion, '0.1.1+2');
    expect(result.manifest.createdAt, DateTime.utc(2026, 7, 15, 8, 30));
    expect(result.manifest.checksum, matches(RegExp(r'^sha256:[0-9a-f]{64}$')));
    expect(
      archive.files.map((entry) => entry.name),
      containsAll(<String>{
        BackupManifest.fileName,
        'data/',
        'photos/',
        ...BackupArchiveValidator.requiredDataFiles.keys,
      }),
    );
    for (final path in BackupArchiveValidator.requiredDataFiles.keys.where(
      (path) => path != 'data/metadata.json',
    )) {
      expect(_dataDocument(archive, path)['entries'], isEmpty);
    }
    expect(
      _entries(_dataDocument(archive, 'data/metadata.json')),
      isNotEmpty,
    );
    expect(
      (await const BackupArchiveValidator().validate(destination))
          .manifest
          .checksum,
      result.manifest.checksum,
    );
  });

  test('multiple trips are preserved with Hive keys and manifest count',
      () async {
    await boxes[StorageKeys.boxTrips]!.putAll({
      'trip-3': {'id': 'trip-3', 'title': '成都'},
      'trip-1': {'id': 'trip-1', 'title': '杭州'},
      'trip-2': {'id': 'trip-2', 'title': '西安'},
    });

    final destination = _destination(outputDirectory, 'trips');
    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final entries = _entries(
      _dataDocument(await _readArchive(destination), 'data/trips.json'),
    );

    expect(result.manifest.tripCount, 3);
    expect(
      entries.map((entry) => entry['key']),
      ['trip-1', 'trip-2', 'trip-3'],
    );
    expect(
      entries.map((entry) => (entry['value'] as Map)['title']),
      ['杭州', '西安', '成都'],
    );
  });

  test('multiple photo records are backed up and counted', () async {
    await boxes[StorageKeys.boxPhotos]!.putAll({
      for (var index = 0; index < 4; index++)
        'photo-$index': {
          'id': 'photo-$index',
          'path': 'https://example.test/photo-$index.jpg',
          'source': 'network',
        },
    });

    final destination = _destination(outputDirectory, 'photo-records');
    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final entries = _entries(
      _dataDocument(await _readArchive(destination), 'data/photos.json'),
    );

    expect(result.manifest.photoCount, 4);
    expect(entries, hasLength(4));
    expect(
      entries.every(
        (entry) => (entry['value'] as Map)['path'].toString().startsWith(
              'https://example.test/',
            ),
      ),
      isTrue,
    );
  });

  test('private imported photo is copied and paths become backup-relative',
      () async {
    final album = await Directory(
      p.join(importedPhotosDirectory.path, 'album'),
    ).create(recursive: true);
    final privatePhoto = File(p.join(album.path, 'lake.jpg'));
    final bytes = Uint8List.fromList([0xff, 0xd8, 1, 2, 3, 0xff, 0xd9]);
    await privatePhoto.writeAsBytes(bytes);
    final externalSource = p.join(tempDirectory.path, 'Finder', 'original.jpg');
    await boxes[StorageKeys.boxPhotos]!.put('photo-private', {
      'id': 'photo-private',
      'path': privatePhoto.path,
      'sourcePath': externalSource,
      'source': 'localFile',
    });

    final destination = _destination(outputDirectory, 'private-photo');
    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final archive = await _readArchive(destination);
    final entry = _entries(_dataDocument(archive, 'data/photos.json')).single;
    final value = Map<String, dynamic>.from(entry['value'] as Map);

    expect(result.privatePhotoCount, 1);
    expect(value['path'], 'photos/album/lake.jpg');
    expect(value['sourcePath'], isNull);
    expect(_archiveFile(archive, 'photos/album/lake.jpg').readBytes(), bytes);
    expect(jsonEncode(value), isNot(contains(privatePhoto.path)));
    expect(jsonEncode(value), isNot(contains(externalSource)));
  });

  test('external photo paths and files never enter the archive', () async {
    final externalDirectory = await Directory(
      p.join(tempDirectory.path, 'user-selected'),
    ).create();
    final externalPhoto = File(p.join(externalDirectory.path, 'outside.jpg'));
    await externalPhoto.writeAsBytes([9, 8, 7, 6]);
    await boxes[StorageKeys.boxPhotos]!.put('photo-external', {
      'id': 'photo-external',
      'path': externalPhoto.path,
      'sourcePath': externalPhoto.path,
      'source': 'localFile',
    });

    final destination = _destination(outputDirectory, 'external-photo');
    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final archive = await _readArchive(destination);
    final entry = _entries(_dataDocument(archive, 'data/photos.json')).single;
    final value = Map<String, dynamic>.from(entry['value'] as Map);

    expect(result.privatePhotoCount, 0);
    expect(value['path'], isNull);
    expect(value['sourcePath'], isNull);
    expect(
      archive.files.where(
        (item) => item.isFile && item.name.startsWith('photos/'),
      ),
      isEmpty,
    );
    expect(
      archive.files
          .where((item) => item.isFile)
          .map((item) => utf8.decode(item.readBytes()!, allowMalformed: true))
          .join(),
      isNot(contains(externalPhoto.path)),
    );
  });

  test('checksum validation rejects a modified payload', () async {
    final destination = _destination(outputDirectory, 'valid');
    await service.createBackup(
      destination: destination,
      appVersion: '0.1.1+2',
    );
    final archive = await _readArchive(destination);
    final originalTrips = _archiveFile(archive, 'data/trips.json').readBytes()!;
    archive.add(
      ArchiveFile.bytes('data/trips.json', [...originalTrips, 0x20]),
    );
    final tampered = _destination(outputDirectory, 'tampered');
    await tampered.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const BackupArchiveValidator().validate(tampered),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('checksum mismatch'),
        ),
      ),
    );
  });

  test('an existing backup is never overwritten', () async {
    final destination = _destination(outputDirectory, 'existing');
    final originalBytes = Uint8List.fromList([4, 2, 4, 2]);
    await destination.writeAsBytes(originalBytes);

    await expectLater(
      service.createBackup(
        destination: destination,
        appVersion: '0.1.1+2',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(await destination.readAsBytes(), originalBytes);
  });
}

const _backupBoxNames = <String>[
  StorageKeys.boxTrips,
  StorageKeys.boxFootprints,
  StorageKeys.boxPhotos,
  StorageKeys.boxGuides,
  StorageKeys.boxSettings,
  StorageKeys.boxMetadata,
];

File _destination(Directory directory, String name) => File(
      p.join(directory.path, '$name${BackupService.fileExtension}'),
    );

Future<Archive> _readArchive(File file) async =>
    ZipDecoder().decodeBytes(await file.readAsBytes());

ArchiveFile _archiveFile(Archive archive, String name) {
  final file = archive.find(name);
  if (file == null) throw StateError('Missing archive file $name');
  return file;
}

Map<String, dynamic> _dataDocument(Archive archive, String name) =>
    Map<String, dynamic>.from(
      jsonDecode(utf8.decode(_archiveFile(archive, name).readBytes()!)) as Map,
    );

List<Map<String, dynamic>> _entries(Map<String, dynamic> document) =>
    (document['entries'] as List)
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
