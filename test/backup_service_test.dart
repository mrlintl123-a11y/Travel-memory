import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_archive_validator.dart';
import 'package:travel_mate/core/services/backup_manifest.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/business_write_coordinator.dart';
import 'package:travel_mate/core/services/data_reset_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';
import 'package:travel_mate/core/services/secure_managed_file.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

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
    await importedPhotosDirectory.parent.create(recursive: true);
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
      'contentHash': sha256.convert(bytes).toString(),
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
    await tampered.writeAsBytes(_encodeStoredArchive(archive));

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

  test('validator independently rejects photo and JSON CRC corruption',
      () async {
    final album = await Directory(
      p.join(importedPhotosDirectory.path, 'crc'),
    ).create(recursive: true);
    final photo = File(p.join(album.path, 'photo.jpg'));
    final photoBytes = Uint8List.fromList([2, 7, 1, 8, 2, 8, 1, 8]);
    await photo.writeAsBytes(photoBytes);
    await boxes[StorageKeys.boxPhotos]!.put('crc-photo', {
      'id': 'crc-photo',
      'path': photo.path,
      'contentHash': sha256.convert(photoBytes).toString(),
    });
    final valid = _destination(outputDirectory, 'crc-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');

    for (final entryName in ['data/trips.json', 'photos/crc/photo.jpg']) {
      final bytes = Uint8List.fromList(await valid.readAsBytes());
      final local = _findLocalZipEntry(bytes, entryName);
      bytes[local.dataOffset] ^= 0x01;
      final corrupt = _destination(
        outputDirectory,
        'crc-${entryName.replaceAll('/', '-')}',
      );
      await corrupt.writeAsBytes(bytes);
      await expectLater(
        const BackupArchiveValidator().validate(corrupt),
        throwsA(
          isA<BackupValidationException>()
              .having(
                (error) => error.kind,
                'kind',
                BackupValidationFailureKind.crc,
              )
              .having((error) => error.entryName, 'entryName', entryName),
        ),
      );
    }
  });

  test('validator rejects a central-directory CRC mismatch', () async {
    final valid = _destination(outputDirectory, 'central-crc-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');
    final bytes = Uint8List.fromList(await valid.readAsBytes());
    final central = _findCentralZipEntry(bytes, 'manifest.json');
    bytes[central.headerOffset + 16] ^= 0x01;
    final corrupt = _destination(outputDirectory, 'central-crc-corrupt');
    await corrupt.writeAsBytes(bytes);

    await expectLater(
      const BackupArchiveValidator().validate(corrupt),
      throwsA(
        isA<BackupValidationException>()
            .having(
              (error) => error.kind,
              'kind',
              BackupValidationFailureKind.crc,
            )
            .having(
              (error) => error.entryName,
              'entryName',
              'manifest.json',
            ),
      ),
    );
  });

  test('validator rejects data-descriptor compressed and uncompressed sizes',
      () async {
    final valid = _destination(outputDirectory, 'descriptor-size-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');

    for (final mutation in <({int offset, String field})>[
      (offset: 8, field: 'descriptor compressed size'),
      (offset: 12, field: 'descriptor uncompressed size'),
    ]) {
      final bytes = Uint8List.fromList(await valid.readAsBytes());
      final local = _findLocalZipEntry(bytes, 'manifest.json');
      expect(_readUint32(bytes, local.descriptorOffset), 0x08074b50);
      _writeUint32(
        bytes,
        local.descriptorOffset + mutation.offset,
        local.compressedSize + 1,
      );
      final corrupt = _destination(
        outputDirectory,
        'descriptor-${mutation.offset}',
      );
      await corrupt.writeAsBytes(bytes);

      await expectLater(
        const BackupArchiveValidator().validate(corrupt),
        throwsA(
          isA<BackupValidationException>()
              .having(
                (error) => error.message,
                'message',
                contains(mutation.field),
              )
              .having(
                (error) => error.entryName,
                'entryName',
                'manifest.json',
              ),
        ),
      );
    }
  });

  test('validator rejects truncated and ZIP64-marked data descriptors',
      () async {
    final valid = _destination(outputDirectory, 'descriptor-boundary-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');

    final zip64 = Uint8List.fromList(await valid.readAsBytes());
    final zip64Local = _findLocalZipEntry(zip64, 'manifest.json');
    _writeUint32(zip64, zip64Local.descriptorOffset + 8, 0xffffffff);
    final zip64File = _destination(outputDirectory, 'descriptor-zip64');
    await zip64File.writeAsBytes(zip64);
    await expectLater(
      const BackupArchiveValidator().validate(zip64File),
      throwsA(
        isA<BackupValidationException>()
            .having(
              (error) => error.kind,
              'kind',
              BackupValidationFailureKind.limit,
            )
            .having(
              (error) => error.entryName,
              'entryName',
              'manifest.json',
            ),
      ),
    );

    final original = Uint8List.fromList(await valid.readAsBytes());
    final local = _findLocalZipEntry(original, 'manifest.json');
    final truncated = _removeBytesAndShiftCentralOffset(
      original,
      offset: local.descriptorOffset + 12,
      count: 4,
    );
    final truncatedFile = _destination(outputDirectory, 'descriptor-truncated');
    await truncatedFile.writeAsBytes(truncated);
    await expectLater(
      const BackupArchiveValidator().validate(truncatedFile),
      throwsA(
        isA<BackupValidationException>()
            .having(
              (error) => error.message,
              'message',
              contains('descriptor is truncated'),
            )
            .having(
              (error) => error.entryName,
              'entryName',
              'manifest.json',
            ),
      ),
    );
  });

  test('validator rejects compression, encryption, ZIP bomb and truncation',
      () async {
    final valid = _destination(outputDirectory, 'validator-limits-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');

    final deflatedArchive = await _readArchive(valid);
    for (final entry in deflatedArchive) {
      entry.compression = CompressionType.deflate;
    }
    final deflated = _destination(outputDirectory, 'unsupported-deflate');
    await deflated.writeAsBytes(ZipEncoder().encodeBytes(deflatedArchive));
    await expectLater(
      const BackupArchiveValidator().validate(deflated),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.kind,
          'kind',
          BackupValidationFailureKind.unsupported,
        ),
      ),
    );

    final encryptedBytes = Uint8List.fromList(await valid.readAsBytes());
    final encryptedHeader = _findCentralZipEntry(
      encryptedBytes,
      'manifest.json',
    );
    _writeUint16(
      encryptedBytes,
      encryptedHeader.headerOffset + 8,
      _readUint16(encryptedBytes, encryptedHeader.headerOffset + 8) | 1,
    );
    final encrypted = _destination(outputDirectory, 'encrypted-flag');
    await encrypted.writeAsBytes(encryptedBytes);
    await expectLater(
      const BackupArchiveValidator().validate(encrypted),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.kind,
          'kind',
          BackupValidationFailureKind.unsupported,
        ),
      ),
    );

    final bombBytes = Uint8List.fromList(await valid.readAsBytes());
    final bombHeader = _findCentralZipEntry(bombBytes, 'data/trips.json');
    _writeUint32(bombBytes, bombHeader.headerOffset + 24, 0x80000001);
    final bomb = _destination(outputDirectory, 'zip-bomb');
    await bomb.writeAsBytes(bombBytes);
    await expectLater(
      const BackupArchiveValidator().validate(bomb),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.kind,
          'kind',
          BackupValidationFailureKind.limit,
        ),
      ),
    );

    final jsonLimitBytes = Uint8List.fromList(await valid.readAsBytes());
    final jsonHeader = _findCentralZipEntry(
      jsonLimitBytes,
      'data/trips.json',
    );
    const overJsonLimit = BackupArchiveValidator.maxDataDocumentBytes + 1;
    _writeUint32(jsonLimitBytes, jsonHeader.headerOffset + 20, overJsonLimit);
    _writeUint32(jsonLimitBytes, jsonHeader.headerOffset + 24, overJsonLimit);
    final jsonLimit = _destination(outputDirectory, 'json-limit');
    await jsonLimit.writeAsBytes(jsonLimitBytes);
    await expectLater(
      const BackupArchiveValidator().validate(jsonLimit),
      throwsA(
        isA<BackupValidationException>()
            .having(
              (error) => error.kind,
              'kind',
              BackupValidationFailureKind.limit,
            )
            .having(
              (error) => error.entryName,
              'entryName',
              'data/trips.json',
            ),
      ),
    );

    final zip32OffsetBytes = Uint8List.fromList(await valid.readAsBytes());
    final offsetHeader = _findCentralZipEntry(
      zip32OffsetBytes,
      'data/trips.json',
    );
    _writeUint32(
      zip32OffsetBytes,
      offsetHeader.headerOffset + 42,
      0xffffffff,
    );
    final zip32Offset = _destination(outputDirectory, 'zip32-offset-limit');
    await zip32Offset.writeAsBytes(zip32OffsetBytes);
    await expectLater(
      const BackupArchiveValidator().validate(zip32Offset),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.kind,
          'kind',
          BackupValidationFailureKind.limit,
        ),
      ),
    );

    final validBytes = await valid.readAsBytes();
    final truncated = _destination(outputDirectory, 'truncated');
    await truncated.writeAsBytes(validBytes.sublist(0, validBytes.length - 12));
    await expectLater(
      const BackupArchiveValidator().validate(truncated),
      throwsA(isA<BackupValidationException>()),
    );
  });

  test('validator rejects duplicate central and local ZIP entry names',
      () async {
    final valid = _destination(outputDirectory, 'duplicate-valid');
    await service.createBackup(destination: valid, appVersion: '0.35.0+3');
    final archive = await _readArchive(valid);
    archive
      ..add(ArchiveFile.bytes('photos/alias-a.jpg', [1, 2, 3]))
      ..add(ArchiveFile.bytes('photos/alias-b.jpg', [4, 5, 6]));
    final bytes = Uint8List.fromList(_encodeStoredArchive(archive));
    _replaceZipEntryName(
      bytes,
      from: 'photos/alias-b.jpg',
      to: 'photos/alias-a.jpg',
    );
    final duplicate = _destination(outputDirectory, 'duplicate-entry');
    await duplicate.writeAsBytes(bytes);

    await expectLater(
      const BackupArchiveValidator().validate(duplicate),
      throwsA(
        isA<BackupValidationException>().having(
          (error) => error.message,
          'message',
          contains('Duplicate archive path'),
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

  test('preview reports records, private bytes, schema, and external photos',
      () async {
    await boxes[StorageKeys.boxTrips]!.put('trip', {'id': 'trip'});
    await boxes[StorageKeys.boxFootprints]!.put('footprint', {
      'id': 'footprint',
    });
    await boxes[StorageKeys.boxGuides]!.put('guide', {'id': 'guide'});
    final privateOne = await File(
      p.join(importedPhotosDirectory.path, 'one.jpg'),
    ).create(recursive: true);
    final privateTwo = await File(
      p.join(importedPhotosDirectory.path, 'nested', 'two.jpg'),
    ).create(recursive: true);
    await privateOne.writeAsBytes([1, 2, 3]);
    await privateTwo.writeAsBytes([4, 5, 6, 7, 8]);
    await boxes[StorageKeys.boxPhotos]!.putAll({
      'private': {
        'id': 'private',
        'path': privateOne.path,
        'contentHash': sha256.convert([1, 2, 3]).toString(),
      },
      'external': {
        'id': 'external',
        'path': p.join(tempDirectory.path, 'Finder', 'outside.jpg'),
      },
      'unavailable': {
        'id': 'unavailable',
        'path': null,
        'storageState': 'externalUnavailable',
      },
      'network': {
        'id': 'network',
        'path': 'https://example.test/image.jpg',
      },
    });

    final preview = await service.preview();

    expect(preview.tripCount, 1);
    expect(preview.footprintCount, 1);
    expect(preview.photoCount, 4);
    expect(preview.guideCount, 1);
    expect(preview.privatePhotoCount, 1);
    expect(preview.privatePhotoSizeBytes, 3);
    expect(preview.dataSchemaVersion, 1);
    expect(preview.externalPhotoCount, 2);
  });

  test('preview is read-only and creates no private or temporary files',
      () async {
    final before = <String, Map<dynamic, dynamic>>{
      for (final entry in boxes.entries) entry.key: entry.value.toMap(),
    };

    final preview = await service.preview();

    expect(preview.privatePhotoCount, 0);
    expect(await importedPhotosDirectory.exists(), isFalse);
    expect(outputDirectory.listSync(), isEmpty);
    for (final entry in boxes.entries) {
      expect(entry.value.toMap(), before[entry.key]);
    }
  });

  test(
    'created backup is accepted by current preview and restore execution',
    () async {
      final supportDirectory = importedPhotosDirectory.parent;
      await importedPhotosDirectory.create(recursive: true);
      final privatePhoto = File(
        p.join(importedPhotosDirectory.path, 'private.jpg'),
      );
      await privatePhoto.writeAsBytes([1, 3, 5, 7, 9]);
      final externalDirectory = await Directory(
        p.join(tempDirectory.path, 'Finder'),
      ).create();
      final externalPhoto = File(
        p.join(externalDirectory.path, 'external.jpg'),
      );
      await externalPhoto.writeAsBytes([2, 4, 6, 8]);
      final externalHashBefore =
          (await sha256.bind(externalPhoto.openRead()).first).toString();
      final externalSizeBefore = await externalPhoto.length();
      final externalModifiedBefore = await externalPhoto.lastModified();

      await boxes[StorageKeys.boxTrips]!.put('trip-1', {
        'id': 'trip-1',
        'title': 'QA Trip',
        'startDate': '2026-07-01T00:00:00.000',
        'endDate': '2026-07-02T00:00:00.000',
        'footprintIds': ['footprint-1'],
      });
      await boxes[StorageKeys.boxFootprints]!.put('footprint-1', {
        'id': 'footprint-1',
        'name': 'QA Place',
        'lat': 30.0,
        'lng': 120.0,
        'tripId': 'trip-1',
        'photoIds': ['private-photo', 'external-photo'],
      });
      await boxes[StorageKeys.boxPhotos]!.putAll({
        'private-photo': {
          'id': 'private-photo',
          'path': privatePhoto.path,
          'tripId': 'trip-1',
          'footprintId': 'footprint-1',
          'source': 'localFile',
          'contentHash': sha256.convert([1, 3, 5, 7, 9]).toString(),
        },
        'external-photo': {
          'id': 'external-photo',
          'path': externalPhoto.path,
          'sourcePath': externalPhoto.path,
          'tripId': 'trip-1',
          'footprintId': 'footprint-1',
          'source': 'gallery',
        },
      });
      await boxes[StorageKeys.boxGuides]!.put('guide-1', {
        'id': 'guide-1',
        'title': 'QA Guide',
        'content': 'content',
      });

      final coordinator = BusinessWriteCoordinator();
      final productionService = BackupService(
        tripsBox: boxes[StorageKeys.boxTrips],
        footprintsBox: boxes[StorageKeys.boxFootprints],
        photosBox: boxes[StorageKeys.boxPhotos],
        guidesBox: boxes[StorageKeys.boxGuides],
        settingsBox: boxes[StorageKeys.boxSettings],
        metadataBox: boxes[StorageKeys.boxMetadata],
        importedPhotosDirectoryResolver: () async => importedPhotosDirectory,
        businessWrites: coordinator,
      );
      final destination = _destination(outputDirectory, 'restore-compatible');

      final created = await productionService.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      );
      final restorePreview = await const RestorePreviewService().create(
        destination,
      );

      expect(created.manifest.tripCount, 1);
      expect(created.manifest.footprintCount, 1);
      expect(created.manifest.photoCount, 2);
      expect(created.privatePhotoCount, 1);
      expect(restorePreview.tripCount, 1);
      expect(restorePreview.footprintCount, 1);
      expect(restorePreview.photoCount, 2);
      expect(restorePreview.guideCount, 1);
      expect(restorePreview.privatePhotoCount, 1);

      final restore = RestoreExecutionService(
        boxes: {
          for (final name in _backupBoxNames) name: boxes[name]!,
        },
        applicationSupportDirectoryResolver: () async => supportDirectory,
        businessWrites: coordinator,
      );
      final restored = await restore.restore(destination);

      expect(restored.isSuccess, isTrue, reason: restored.errorDescription);
      final restoredPrivate = Map<String, dynamic>.from(
        boxes[StorageKeys.boxPhotos]!.get('private-photo') as Map,
      );
      final restoredExternal = Map<String, dynamic>.from(
        boxes[StorageKeys.boxPhotos]!.get('external-photo') as Map,
      );
      expect(restoredPrivate['path'], privatePhoto.path);
      expect(restoredExternal['path'], isNull);
      expect(restoredExternal['sourcePath'], isNull);
      expect(restoredExternal['storageState'], 'externalUnavailable');
      expect(await externalPhoto.length(), externalSizeBefore);
      expect(await externalPhoto.lastModified(), externalModifiedBefore);
      expect(
        (await sha256.bind(externalPhoto.openRead()).first).toString(),
        externalHashBefore,
      );
    },
  );

  group('classified failures clean partial files', () {
    final cases = <({
      String name,
      BackupServiceStage stage,
      Object error,
      BackupFailureKind kind,
    })>[
      (
        name: 'permission denied',
        stage: BackupServiceStage.temporaryWrite,
        error: const FileSystemException(
          'Permission denied',
          null,
          OSError('Permission denied', 13),
        ),
        kind: BackupFailureKind.permissionDenied,
      ),
      (
        name: 'disk full',
        stage: BackupServiceStage.temporaryWrite,
        error: const FileSystemException(
          'No space left on device',
          null,
          OSError('No space left on device', 28),
        ),
        kind: BackupFailureKind.diskFull,
      ),
      (
        name: 'private photo read',
        stage: BackupServiceStage.privatePhotoRead,
        error: StateError('simulated private photo read failure'),
        kind: BackupFailureKind.privatePhotoRead,
      ),
      (
        name: 'JSON serialization',
        stage: BackupServiceStage.serialization,
        error: StateError('simulated JSON failure'),
        kind: BackupFailureKind.serialization,
      ),
      (
        name: 'ZIP finalize',
        stage: BackupServiceStage.archiveFinalize,
        error: StateError('simulated ZIP finalize failure'),
        kind: BackupFailureKind.archiveFinalize,
      ),
      (
        name: 'checksum validation',
        stage: BackupServiceStage.checksumValidation,
        error: StateError('simulated checksum failure'),
        kind: BackupFailureKind.checksumValidation,
      ),
      (
        name: 'destination write',
        stage: BackupServiceStage.destinationCommit,
        error: StateError('simulated destination write failure'),
        kind: BackupFailureKind.destinationWrite,
      ),
    ];

    for (final item in cases) {
      test(item.name, () async {
        final destination = _destination(outputDirectory, item.name);
        final failing = _serviceWithStageHook(
          boxes: boxes,
          importedPhotosDirectory: importedPhotosDirectory,
          onStage: (stage) async {
            if (stage == item.stage) throw item.error;
          },
        );

        await expectLater(
          failing.createBackup(
            destination: destination,
            appVersion: '0.35.0+3',
          ),
          throwsA(
            isA<BackupException>().having(
              (error) => error.kind,
              'kind',
              item.kind,
            ),
          ),
        );
        expect(await destination.exists(), isFalse);
        expect(
          outputDirectory.listSync().where(
                (entity) => entity.path.endsWith('.partial'),
              ),
          isEmpty,
        );
      });
    }
  });

  test('missing referenced private photo is classified and leaves no archive',
      () async {
    await importedPhotosDirectory.create(recursive: true);
    final missing = p.join(importedPhotosDirectory.path, 'missing.jpg');
    await boxes[StorageKeys.boxPhotos]!.put('missing', {
      'id': 'missing',
      'path': missing,
    });
    final destination = _destination(outputDirectory, 'missing-private');

    await expectLater(
      service.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.privatePhotoMissing,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
  });

  test('temporary cleanup failure reports the partial path explicitly',
      () async {
    final destination = _destination(outputDirectory, 'cleanup-failure');
    final failing = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      onStage: (stage) async {
        if (stage == BackupServiceStage.temporaryWrite) {
          throw StateError('simulated write failure');
        }
        if (stage == BackupServiceStage.temporaryCleanup) {
          throw StateError('simulated cleanup failure');
        }
      },
    );

    try {
      await failing.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      );
      fail('Expected cleanup failure.');
    } on BackupException catch (error) {
      expect(error.kind, BackupFailureKind.temporaryCleanup);
      expect(error.partialPath, endsWith('.partial'));
      expect(await File(error.partialPath!).exists(), isTrue);
    }
    expect(await destination.exists(), isFalse);
  });

  test('native-save confirmation does not overwrite a changed target',
      () async {
    final destination = _destination(outputDirectory, 'confirmed-overwrite');
    final original = Uint8List.fromList([9, 9, 9]);
    await destination.writeAsBytes(original);

    await expectLater(
      service.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
        overwriteExisting: true,
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.destinationExists,
        ),
      ),
    );

    expect(await destination.readAsBytes(), original);
  });

  test(
      'validated archive stays in backup_operations and export creates no sibling',
      () async {
    final destination = _destination(outputDirectory, 'sandbox-exact-leaf');
    File? managedArchive;
    final sandboxSafe = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      onStage: (stage) async {
        if (stage != BackupServiceStage.destinationCommit) return;
        expect(
          outputDirectory
              .listSync(followLinks: false)
              .where((entry) => entry.path.endsWith('.partial')),
          isEmpty,
        );
        managedArchive = importedPhotosDirectory.parent
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .singleWhere(
              (entry) => p.basename(entry.path) == 'archive.partial',
            );
        final validated =
            await const BackupArchiveValidator().validate(managedArchive!);
        expect(validated.manifest.backupFormatVersion, 1);
      },
    );

    final result = await sandboxSafe.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );

    expect(managedArchive, isNotNull);
    expect(await destination.exists(), isTrue);
    expect(result.sizeBytes, await destination.length());
    expect(
      outputDirectory.listSync().map((entry) => p.basename(entry.path)),
      ['sandbox-exact-leaf.travelmate-backup'],
    );
    final operationsRoot = Directory(
      p.join(importedPhotosDirectory.parent.path, 'backup_operations'),
    );
    expect(operationsRoot.listSync(followLinks: false), isEmpty);
    final preview = await const RestorePreviewService().create(destination);
    expect(preview.dataSchemaVersion, 1);
  });

  test(
      'mid-export failure removes selected leaf, staging, and lease then retries',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final hooks = SecureFileSyscallTestHooks()
      ..failDestinationWriteAfterBytes = 0
      ..destinationWriteErrno = 28;
    final destination = _destination(outputDirectory, 'sandbox-mid-write');
    final failing = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
      secureFiles: SecureManagedFileAccess(testHooks: hooks),
    );

    await expectLater(
      failing.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.diskFull,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
    expect(outputDirectory.listSync(), isEmpty);
    expect(operations.snapshotActiveOperations(), isEmpty);
    final operationsRoot = Directory(
      p.join(importedPhotosDirectory.parent.path, 'backup_operations'),
    );
    expect(operationsRoot.listSync(followLinks: false), isEmpty);

    final retry = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
    );
    final result = await retry.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    expect(await result.file.exists(), isTrue);
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('cancellation during exact-leaf export removes destination and staging',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final token = BackupCancellationToken();
    final destination = _destination(outputDirectory, 'cancel-during-export');
    final cancelling = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
    );

    await expectLater(
      cancelling.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
        cancellationToken: token,
        onProgress: (progress) {
          if (progress.stage == BackupProgressStage.savingToSelectedLocation &&
              progress.processedBytes > 0) {
            token.cancel();
          }
        },
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.cancelled,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
    expect(outputDirectory.listSync(), isEmpty);
    expect(operations.snapshotActiveOperations(), isEmpty);
    final operationsRoot = Directory(
      p.join(importedPhotosDirectory.parent.path, 'backup_operations'),
    );
    expect(operationsRoot.listSync(followLinks: false), isEmpty);
  });

  test('Stage 2 lease rejects Reset before any destructive action', () async {
    final coordinator = BusinessWriteCoordinator();
    final operations = ManagedOperationLeaseRegistry();
    final stage2Entered = Completer<void>();
    final releaseStage2 = Completer<void>();
    final backup = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      businessWrites: coordinator,
      managedOperations: operations,
      onStage: (stage) async {
        if (stage == BackupServiceStage.temporaryWrite) {
          stage2Entered.complete();
          await releaseStage2.future;
        }
      },
    );
    final destination = _destination(outputDirectory, 'stage2-reset-race');
    final backupFuture = backup.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    await stage2Entered.future;

    expect(coordinator.isSuspended, isFalse);
    expect(
      operations.snapshotActiveOperations().single.type,
      ManagedOperationType.backupOperation,
    );
    final store = _RecordingResetStore(length: 1);
    final reset = DataResetService(
      stores: [store],
      fileSystem: const _NoopResetFileSystem(),
      businessWrites: coordinator,
      managedOperations: operations,
      schemaStateInitializer: () async {},
    );
    final rejected = await reset.reset(preview: await reset.preview());
    expect(rejected.isSuccess, isFalse);
    expect(
      rejected.failures.single.stage,
      DataResetFailureStage.activeOperations,
    );
    expect(store.clearCount, 0);

    releaseStage2.complete();
    await backupFuture;
    expect(await destination.exists(), isTrue);
    expect(operations.snapshotActiveOperations(), isEmpty);

    final completed = await reset.reset(preview: await reset.preview());
    expect(completed.isSuccess, isTrue);
    expect(store.clearCount, 1);
  });

  test('exclusive commit rejects a destination created in the final race',
      () async {
    for (final overwriteConfirmed in [false, true]) {
      final operations = ManagedOperationLeaseRegistry();
      final destination = _destination(
        outputDirectory,
        'destination-race-$overwriteConfirmed',
      );
      final competitor = Uint8List.fromList([8, 6, 7, 5, 3, 0, 9]);
      DateTime? competitorModified;
      final racing = _serviceWithStageHook(
        boxes: boxes,
        importedPhotosDirectory: importedPhotosDirectory,
        managedOperations: operations,
        onStage: (stage) async {
          if (stage == BackupServiceStage.destinationCommit) {
            await destination.writeAsBytes(competitor, flush: true);
            competitorModified = (await destination.stat()).modified;
          }
        },
      );

      await expectLater(
        racing.createBackup(
          destination: destination,
          appVersion: '0.35.0+3',
          overwriteExisting: overwriteConfirmed,
        ),
        throwsA(
          isA<BackupException>().having(
            (error) => error.kind,
            'kind',
            BackupFailureKind.destinationExists,
          ),
        ),
      );
      final stat = await destination.stat();
      expect(await destination.readAsBytes(), competitor);
      expect(stat.size, competitor.length);
      expect(stat.modified, competitorModified);
      expect(
        outputDirectory
            .listSync()
            .where((item) => item.path.endsWith('.partial')),
        isEmpty,
      );
      expect(operations.snapshotActiveOperations(), isEmpty);
    }
  });

  test('validated partial replacement is rejected before final commit',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final destination = _destination(outputDirectory, 'source-replacement');
    final replacementBytes = Uint8List.fromList([6, 6, 6, 0, 3, 5]);
    String? replacementHash;
    int? replacementSize;
    DateTime? replacementModified;
    final replacing = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
      onStage: (stage) async {
        if (stage != BackupServiceStage.destinationCommit) return;
        final partial = importedPhotosDirectory.parent
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .singleWhere((item) => item.path.endsWith('.partial'));
        await partial.delete();
        await partial.writeAsBytes(replacementBytes, flush: true);
        final stat = await partial.stat();
        replacementHash =
            sha256.convert(await partial.readAsBytes()).toString();
        replacementSize = stat.size;
        replacementModified = stat.modified;
      },
    );

    await expectLater(
      replacing.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.destinationWrite,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
    expect(replacementHash, sha256.convert(replacementBytes).toString());
    expect(replacementSize, replacementBytes.length);
    expect(replacementModified, isNotNull);
    expect(
      outputDirectory
          .listSync()
          .where((item) => item.path.endsWith('.partial')),
      isEmpty,
    );
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('late cancellation after point-of-no-return cannot report cancelled',
      () async {
    final token = BackupCancellationToken();
    final destination = _destination(outputDirectory, 'late-cancel');
    final result = await service.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
      cancellationToken: token,
      onProgress: (progress) {
        if (progress.stage == BackupProgressStage.completing) token.cancel();
      },
    );

    expect(token.commitStarted, isTrue);
    expect(token.isCancelled, isFalse);
    expect(result.file.path, destination.path);
    expect(await destination.exists(), isTrue);
  });

  test('cancellation immediately before commit leaves no final archive',
      () async {
    final token = BackupCancellationToken();
    final operations = ManagedOperationLeaseRegistry();
    final destination = _destination(outputDirectory, 'cancel-before-commit');
    final cancelling = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
      onStage: (stage) async {
        if (stage == BackupServiceStage.destinationCommit) token.cancel();
      },
    );

    await expectLater(
      cancelling.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
        cancellationToken: token,
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.cancelled,
        ),
      ),
    );
    expect(await destination.exists(), isFalse);
    expect(operations.snapshotActiveOperations(), isEmpty);
  });

  test('validator failure releases the active backup operation lease',
      () async {
    final operations = ManagedOperationLeaseRegistry();
    final destination = _destination(outputDirectory, 'lease-validator-fail');
    final failing = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
      validator: const _RejectingBackupValidator(),
    );

    await expectLater(
      failing.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.checksumValidation,
        ),
      ),
    );
    expect(operations.snapshotActiveOperations(), isEmpty);
    expect(await destination.exists(), isFalse);
  });

  test('staging cleanup failure still releases its operation lease', () async {
    final operations = ManagedOperationLeaseRegistry();
    final destination = _destination(outputDirectory, 'lease-cleanup-fail');
    final failing = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      managedOperations: operations,
      onStage: (stage) async {
        if (stage == BackupServiceStage.temporaryCleanup) {
          throw StateError('injected cleanup failure');
        }
      },
    );

    await expectLater(
      failing.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.temporaryCleanup,
        ),
      ),
    );
    expect(operations.snapshotActiveOperations(), isEmpty);
    expect(await destination.exists(), isFalse);
  });

  test(
    'Backup blocks Restore, Reset, duplicate Backup, and repository writes',
    () async {
      final coordinator = DatabaseService.instance.businessWrites;
      final source = _destination(outputDirectory, 'concurrency-source');
      await _serviceWithStageHook(
        boxes: boxes,
        importedPhotosDirectory: importedPhotosDirectory,
        businessWrites: coordinator,
      ).createBackup(destination: source, appVersion: '0.35.0+3');

      final entered = Completer<void>();
      final release = Completer<void>();
      final protectedService = _serviceWithStageHook(
        boxes: boxes,
        importedPhotosDirectory: importedPhotosDirectory,
        businessWrites: coordinator,
        onStage: (stage) async {
          if (stage == BackupServiceStage.privatePhotoRead) {
            if (!entered.isCompleted) entered.complete();
            await release.future;
          }
        },
      );
      final destination = _destination(outputDirectory, 'held-backup');
      final backupFuture = protectedService.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      );
      await entered.future;

      expect(coordinator.isSuspended, isTrue);
      await expectLater(
        protectedService.createBackup(
          destination: _destination(outputDirectory, 'duplicate'),
          appVersion: '0.35.0+3',
        ),
        throwsA(
          isA<BackupException>().having(
            (error) => error.kind,
            'kind',
            BackupFailureKind.concurrentOperation,
          ),
        ),
      );

      final restore = RestoreExecutionService(
        boxes: {
          for (final name in _backupBoxNames) name: boxes[name]!,
        },
        applicationSupportDirectoryResolver: () async =>
            importedPhotosDirectory.parent,
        businessWrites: coordinator,
      );
      final restoreResult = await restore.restore(source);
      expect(restoreResult.isSuccess, isFalse);
      expect(restoreResult.errorDescription, contains('already suspended'));

      final reset = DataResetService(
        stores: [
          HiveDataResetStore(
            StorageKeys.boxTrips,
            boxes[StorageKeys.boxTrips]!,
          ),
        ],
        fileSystem: const _NoopResetFileSystem(),
        businessWrites: coordinator,
        schemaStateInitializer: () async {},
      );
      final resetResult = await reset.reset(preview: await reset.preview());
      expect(resetResult.isSuccess, isFalse);
      expect(resetResult.failures.single.reason, contains('正在执行'));

      final repository = TripRepository(DatabaseService.instance);
      await expectLater(
        repository.create(
          Trip(
            id: 'blocked',
            title: 'Blocked',
            startDate: DateTime(2026, 7, 1),
            endDate: DateTime(2026, 7, 2),
          ),
        ),
        throwsA(isA<BusinessWritesSuspendedException>()),
      );

      release.complete();
      await backupFuture;
      expect(coordinator.isSuspended, isFalse);
      final after = await repository.create(
        Trip(
          id: 'after-backup',
          title: 'After Backup',
          startDate: DateTime(2026, 7, 1),
          endDate: DateTime(2026, 7, 2),
        ),
      );
      expect(after.id, 'after-backup');
      expect((await protectedService.preview()).tripCount, greaterThan(0));
    },
  );

  test('Restore or Reset suspension prevents Backup and releases cleanly',
      () async {
    final coordinator = BusinessWriteCoordinator();
    final coordinated = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      businessWrites: coordinator,
    );
    final suspension = await coordinator.suspend();

    await expectLater(
      coordinated.createBackup(
        destination: _destination(outputDirectory, 'blocked-by-restore'),
        appVersion: '0.35.0+3',
      ),
      throwsA(
        isA<BackupException>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.concurrentOperation,
        ),
      ),
    );

    suspension.release();
    final result = await coordinated.createBackup(
      destination: _destination(outputDirectory, 'after-release'),
      appVersion: '0.35.0+3',
    );
    expect(await result.file.exists(), isTrue);
    expect(coordinator.isSuspended, isFalse);
  });

  test('failed Backup releases coordination state for subsequent work',
      () async {
    final coordinator = BusinessWriteCoordinator();
    var failOnce = true;
    final coordinated = _serviceWithStageHook(
      boxes: boxes,
      importedPhotosDirectory: importedPhotosDirectory,
      businessWrites: coordinator,
      onStage: (stage) async {
        if (failOnce && stage == BackupServiceStage.temporaryWrite) {
          failOnce = false;
          throw StateError('simulated first write failure');
        }
      },
    );

    await expectLater(
      coordinated.createBackup(
        destination: _destination(outputDirectory, 'release-after-failure'),
        appVersion: '0.35.0+3',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(coordinator.isSuspended, isFalse);

    final result = await coordinated.createBackup(
      destination: _destination(outputDirectory, 'retry-after-failure'),
      appVersion: '0.35.0+3',
    );
    expect(await result.file.exists(), isTrue);
    expect(coordinator.isSuspended, isFalse);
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

List<int> _encodeStoredArchive(Archive archive) {
  for (final entry in archive) {
    entry.compression = CompressionType.none;
  }
  return ZipEncoder().encodeBytes(archive);
}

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

BackupService _serviceWithStageHook({
  required Map<String, Box<dynamic>> boxes,
  required Directory importedPhotosDirectory,
  BusinessWriteCoordinator? businessWrites,
  BackupServiceStageHook? onStage,
  ManagedOperationLeaseRegistry? managedOperations,
  BackupArchiveValidator validator = const BackupArchiveValidator(),
  SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
}) {
  return BackupService(
    tripsBox: boxes[StorageKeys.boxTrips],
    footprintsBox: boxes[StorageKeys.boxFootprints],
    photosBox: boxes[StorageKeys.boxPhotos],
    guidesBox: boxes[StorageKeys.boxGuides],
    settingsBox: boxes[StorageKeys.boxSettings],
    metadataBox: boxes[StorageKeys.boxMetadata],
    importedPhotosDirectoryResolver: () async => importedPhotosDirectory,
    businessWrites: businessWrites ?? BusinessWriteCoordinator(),
    managedOperations: managedOperations,
    validator: validator,
    secureFiles: secureFiles,
    onStage: onStage,
  );
}

class _RejectingBackupValidator extends BackupArchiveValidator {
  const _RejectingBackupValidator();

  @override
  Future<BackupValidationResult> validate(
    File file, {
    BackupValidationCancellationToken? cancellationToken,
    BackupValidationProgressCallback? onProgress,
  }) {
    return Future<BackupValidationResult>.error(
      const BackupValidationException(
        'injected validator failure',
        kind: BackupValidationFailureKind.crc,
      ),
    );
  }
}

class _RecordingResetStore implements DataResetStore {
  _RecordingResetStore({required this.length});

  @override
  final String name = StorageKeys.boxTrips;

  @override
  int length;
  int clearCount = 0;

  @override
  Future<int> clear() async {
    clearCount++;
    final removed = length;
    length = 0;
    return removed;
  }
}

class _NoopResetFileSystem implements DataResetFileSystemAdapter {
  const _NoopResetFileSystem();

  @override
  Future<DataResetFileSystemPreview> preview() async =>
      DataResetFileSystemPreview.empty;

  @override
  Future<DataResetFileSystemResult> clearManagedFiles() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreOperations() async =>
      DataResetFileSystemResult.empty;

  @override
  Future<DataResetFileSystemResult> clearRestoreSnapshots() async =>
      DataResetFileSystemResult.empty;
}

class _ZipEntryOffset {
  const _ZipEntryOffset({
    required this.headerOffset,
    required this.dataOffset,
    required this.compressedSize,
  });

  final int headerOffset;
  final int dataOffset;
  final int compressedSize;

  int get descriptorOffset => dataOffset + compressedSize;
}

_ZipEntryOffset _findLocalZipEntry(Uint8List bytes, String expectedName) {
  final central = _findCentralZipEntry(bytes, expectedName);
  final offset = _readUint32(bytes, central.headerOffset + 42);
  if (offset + 30 <= bytes.length && _readUint32(bytes, offset) == 0x04034b50) {
    final nameLength = _readUint16(bytes, offset + 26);
    final extraLength = _readUint16(bytes, offset + 28);
    final name =
        utf8.decode(bytes.sublist(offset + 30, offset + 30 + nameLength));
    if (name == expectedName) {
      return _ZipEntryOffset(
        headerOffset: offset,
        dataOffset: offset + 30 + nameLength + extraLength,
        compressedSize: _readUint32(bytes, central.headerOffset + 20),
      );
    }
  }
  throw StateError('Missing local ZIP entry $expectedName');
}

_ZipEntryOffset _findCentralZipEntry(Uint8List bytes, String expectedName) {
  for (var offset = 0; offset + 46 <= bytes.length; offset++) {
    if (_readUint32(bytes, offset) != 0x02014b50) continue;
    final nameLength = _readUint16(bytes, offset + 28);
    final extraLength = _readUint16(bytes, offset + 30);
    final commentLength = _readUint16(bytes, offset + 32);
    if (offset + 46 + nameLength + extraLength + commentLength > bytes.length) {
      break;
    }
    final name =
        utf8.decode(bytes.sublist(offset + 46, offset + 46 + nameLength));
    if (name == expectedName) {
      return _ZipEntryOffset(
        headerOffset: offset,
        dataOffset: -1,
        compressedSize: _readUint32(bytes, offset + 20),
      );
    }
    offset += 45 + nameLength + extraLength + commentLength;
  }
  throw StateError('Missing central ZIP entry $expectedName');
}

int _readUint16(Uint8List bytes, int offset) =>
    bytes[offset] | bytes[offset + 1] << 8;

int _readUint32(Uint8List bytes, int offset) =>
    bytes[offset] |
    bytes[offset + 1] << 8 |
    bytes[offset + 2] << 16 |
    bytes[offset + 3] << 24;

void _writeUint16(Uint8List bytes, int offset, int value) {
  bytes[offset] = value & 0xff;
  bytes[offset + 1] = value >> 8 & 0xff;
}

void _writeUint32(Uint8List bytes, int offset, int value) {
  bytes[offset] = value & 0xff;
  bytes[offset + 1] = value >> 8 & 0xff;
  bytes[offset + 2] = value >> 16 & 0xff;
  bytes[offset + 3] = value >> 24 & 0xff;
}

Uint8List _removeBytesAndShiftCentralOffset(
  Uint8List source, {
  required int offset,
  required int count,
}) {
  final result = Uint8List.fromList([
    ...source.sublist(0, offset),
    ...source.sublist(offset + count),
  ]);
  var eocd = result.length - 22;
  while (eocd >= 0 && _readUint32(result, eocd) != 0x06054b50) {
    eocd--;
  }
  if (eocd < 0) throw StateError('Missing EOCD');
  final centralOffset = _readUint32(result, eocd + 16);
  _writeUint32(result, eocd + 16, centralOffset - count);
  return result;
}

void _replaceZipEntryName(
  Uint8List bytes, {
  required String from,
  required String to,
}) {
  final fromBytes = utf8.encode(from);
  final toBytes = utf8.encode(to);
  if (fromBytes.length != toBytes.length) {
    throw ArgumentError('ZIP test names must have equal encoded lengths.');
  }
  final local = _findLocalZipEntry(bytes, from);
  bytes.setRange(
    local.headerOffset + 30,
    local.headerOffset + 30 + toBytes.length,
    toBytes,
  );
  final central = _findCentralZipEntry(bytes, from);
  bytes.setRange(
    central.headerOffset + 46,
    central.headerOffset + 46 + toBytes.length,
    toBytes,
  );
}
