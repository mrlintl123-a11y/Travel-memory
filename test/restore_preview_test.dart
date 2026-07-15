import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_archive_validator.dart';
import 'package:travel_mate/core/services/backup_manifest.dart';
import 'package:travel_mate/core/services/backup_reader.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';

void main() {
  late Directory tempDirectory;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'travel_mate_restore_preview_',
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test(
    'creates a preview from a valid backup without decoding photos',
    () async {
      final file = await _writeBackup(
        tempDirectory,
        trips: [
          _entry('trip-1', {'id': 'trip-1'}),
          _entry('trip-2', {'id': 'trip-2'}),
        ],
        footprints: [
          _entry('footprint-1', {'id': 'footprint-1'}),
        ],
        photos: [
          _entry('photo-1', {
            'id': 'photo-1',
            'path': 'photos/not-an-image.bin',
          }),
          _entry('photo-2', {
            'id': 'photo-2',
            'path': 'https://example.test/photo.jpg',
          }),
        ],
        guides: [
          _entry('guide-1', {'id': 'guide-1'}),
        ],
        settings: [_entry('theme', 'dark')],
        privatePhotos: {
          'photos/not-an-image.bin': [0, 1, 2, 3, 4],
        },
      );

      final preview = await const RestorePreviewService().create(file);

      expect(preview.backupCreatedAt, DateTime.utc(2026, 7, 15, 8, 30));
      expect(preview.appVersion, '0.1.1+2');
      expect(preview.dataSchemaVersion, 1);
      expect(preview.tripCount, 2);
      expect(preview.footprintCount, 1);
      expect(preview.photoCount, 2);
      expect(preview.guideCount, 1);
      expect(preview.settingsCount, 1);
      expect(preview.metadataCount, 2);
      expect(preview.userDataCount, 6);
      expect(preview.totalDataCount, 9);
      expect(preview.privatePhotoCount, 1);
      expect(preview.privatePhotoSizeBytes, 5);
      expect(preview.warnings, isEmpty);
    },
  );

  test('rejects a checksum failure', () async {
    final file = await _writeBackup(
      tempDirectory,
      trips: [
        _entry('trip-1', {'id': 'trip-1'}),
      ],
    );
    final archive = await _readArchive(file);
    final trips = archive.find('data/trips.json')!.readBytes()!;
    archive.add(ArchiveFile.bytes('data/trips.json', [...trips, 0x20]));
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('checksum mismatch'),
        ),
      ),
    );
  });

  test('rejects a schema newer than this app supports', () async {
    final file = await _writeBackup(
      tempDirectory,
      dataSchemaVersion: MigrationService.currentDataSchemaVersion + 1,
    );

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('Unsupported data schema'),
        ),
      ),
    );
  });

  test('rejects an unsupported backup format version', () async {
    final file = await _writeBackup(tempDirectory);
    final archive = await _readArchive(file);
    final manifest = Map<String, dynamic>.from(
      jsonDecode(
        utf8.decode(archive.find(BackupManifest.fileName)!.readBytes()!),
      ) as Map,
    );
    manifest['backupFormatVersion'] =
        MigrationService.currentBackupFormatVersion + 1;
    archive.add(
      ArchiveFile.bytes(
        BackupManifest.fileName,
        _jsonBytes(manifest),
      ),
    );
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('Unsupported backup format'),
        ),
      ),
    );
  });

  test('rejects a backup without manifest.json', () async {
    final file = await _writeBackup(tempDirectory);
    final archive = await _readArchive(file);
    archive.removeFile(archive.find(BackupManifest.fileName)!);
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('manifest.json is missing'),
        ),
      ),
    );
  });

  test('rejects a backup with an incomplete data file set', () async {
    final file = await _writeBackup(tempDirectory);
    final archive = await _readArchive(file);
    archive.removeFile(archive.find('data/guides.json')!);
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('data/guides.json is missing'),
        ),
      ),
    );
  });

  test('rejects a photo record whose private file is missing', () async {
    final file = await _writeBackup(
      tempDirectory,
      photos: [
        _entry('photo-1', {'id': 'photo-1', 'path': 'photos/missing.jpg'}),
      ],
    );

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('missing private file'),
        ),
      ),
    );
  });

  test('rejects an unsafe archive path', () async {
    final file = await _writeBackup(tempDirectory);
    final archive = await _readArchive(file);
    archive.add(ArchiveFile.bytes('../outside.txt', [1, 2, 3]));
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    await expectLater(
      const RestorePreviewService().create(file),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('Unsafe archive path'),
        ),
      ),
    );
  });

  test('creates a warning preview for an empty backup', () async {
    final file = await _writeBackup(tempDirectory);

    final preview = await const RestorePreviewService().create(file);

    expect(preview.userDataCount, 0);
    expect(preview.privatePhotoCount, 0);
    expect(preview.privatePhotoSizeBytes, 0);
    expect(preview.hasWarnings, isTrue);
    expect(preview.warnings.single, contains('contains no'));
  });
}

Map<String, dynamic> _entry(Object? key, Object? value) => {
      'key': key,
      'value': value,
    };

Future<File> _writeBackup(
  Directory directory, {
  int dataSchemaVersion = MigrationService.currentDataSchemaVersion,
  List<Map<String, dynamic>> trips = const [],
  List<Map<String, dynamic>> footprints = const [],
  List<Map<String, dynamic>> photos = const [],
  List<Map<String, dynamic>> guides = const [],
  List<Map<String, dynamic>> settings = const [],
  Map<String, List<int>> privatePhotos = const {},
}) async {
  final metadata = [
    _entry(StorageKeys.metadataDataSchemaVersion, dataSchemaVersion),
    _entry(
      StorageKeys.metadataBackupFormatVersion,
      MigrationService.currentBackupFormatVersion,
    ),
  ];
  final payload = <String, Uint8List>{
    'data/trips.json': _jsonBytes(_document(StorageKeys.boxTrips, trips)),
    'data/footprints.json': _jsonBytes(
      _document(StorageKeys.boxFootprints, footprints),
    ),
    'data/photos.json': _jsonBytes(_document(StorageKeys.boxPhotos, photos)),
    'data/guides.json': _jsonBytes(_document(StorageKeys.boxGuides, guides)),
    'data/settings.json': _jsonBytes(
      _document(StorageKeys.boxSettings, settings),
    ),
    'data/metadata.json': _jsonBytes(
      _document(StorageKeys.boxMetadata, metadata),
    ),
    for (final photo in privatePhotos.entries)
      photo.key: Uint8List.fromList(photo.value),
  };
  var manifest = BackupManifest(
    backupFormatVersion: MigrationService.currentBackupFormatVersion,
    dataSchemaVersion: dataSchemaVersion,
    appVersion: '0.1.1+2',
    createdAt: DateTime.utc(2026, 7, 15, 8, 30),
    tripCount: trips.length,
    footprintCount: footprints.length,
    photoCount: photos.length,
    checksum: 'pending',
  );
  manifest = manifest.copyWithChecksum(
    BackupChecksum.compute(manifest: manifest, payloadEntries: payload),
  );

  final archive = Archive()
    ..add(
      ArchiveFile.bytes(BackupManifest.fileName, _jsonBytes(manifest.toJson())),
    )
    ..add(ArchiveFile.directory('data/'))
    ..add(ArchiveFile.directory('photos/'));
  for (final entry in payload.entries) {
    archive.add(ArchiveFile.bytes(entry.key, entry.value));
  }

  final file = File(
    p.join(directory.path, 'fixture${BackupReader.fileExtension}'),
  );
  await file.writeAsBytes(ZipEncoder().encodeBytes(archive));
  return file;
}

Map<String, dynamic> _document(
  String box,
  List<Map<String, dynamic>> entries,
) =>
    {'box': box, 'entries': entries};

Uint8List _jsonBytes(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

Future<Archive> _readArchive(File file) async =>
    ZipDecoder().decodeBytes(await file.readAsBytes());
