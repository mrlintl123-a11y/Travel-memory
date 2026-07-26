import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/backup_reader.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/business_write_coordinator.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/restore_execution_service.dart';
import 'package:travel_mate/core/services/restore_preview.dart';
import 'package:travel_mate/core/services/secure_managed_file.dart';

void main() {
  late Directory root;
  late Directory support;
  late Directory importedPhotos;
  late Directory output;
  late Map<String, Box<dynamic>> boxes;
  late BackupService Function({Directory? imported}) service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('backup_inventory_safety_');
    support = await Directory(p.join(root.path, 'support')).create();
    importedPhotos = Directory(p.join(support.path, 'imported_photos'));
    output = await Directory(p.join(root.path, 'output')).create();
    Hive.init(p.join(root.path, 'hive'));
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
    service = ({Directory? imported}) => BackupService(
          tripsBox: boxes[StorageKeys.boxTrips],
          footprintsBox: boxes[StorageKeys.boxFootprints],
          photosBox: boxes[StorageKeys.boxPhotos],
          guidesBox: boxes[StorageKeys.boxGuides],
          settingsBox: boxes[StorageKeys.boxSettings],
          metadataBox: boxes[StorageKeys.boxMetadata],
          applicationSupportDirectoryResolver: () async => support,
          importedPhotosDirectoryResolver: () async =>
              imported ?? importedPhotos,
        );
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
      'record-derived inventory deduplicates one file, ignores orphan, and protects external file',
      () async {
    await importedPhotos.create();
    final referenced = File(p.join(importedPhotos.path, 'referenced.jpg'));
    final orphan = File(p.join(importedPhotos.path, 'orphan.jpg'));
    await referenced.writeAsBytes([1, 2, 3, 4, 5]);
    await orphan.writeAsBytes([9, 9, 9]);
    final external = File(p.join(root.path, 'Finder', 'external.jpg'));
    await external.create(recursive: true);
    await external.writeAsBytes([7, 6, 5, 4]);
    final externalBefore = await _fingerprint(external);

    await boxes[StorageKeys.boxPhotos]!.putAll({
      'private-1': {
        'id': 'private-1',
        'path': referenced.path,
        'contentHash': sha256.convert([1, 2, 3, 4, 5]).toString(),
      },
      'private-2': {
        'id': 'private-2',
        'path': referenced.path,
        'contentHash': sha256.convert([1, 2, 3, 4, 5]).toString(),
      },
      'external': {
        'id': 'external',
        'path': external.path,
        'sourcePath': external.path,
        'source': 'localFile',
      },
    });

    final backup = service();
    final preview = await backup.preview();
    expect(preview.photoCount, 3);
    expect(preview.privatePhotoCount, 1);
    expect(preview.privatePhotoSizeBytes, 5);
    expect(preview.externalPhotoCount, 1);

    final destination = _destination(output, 'record-inventory');
    final created = await backup.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    final read = await const BackupReader().read(destination);
    expect(created.privatePhotoCount, 1);
    expect(read.data.photos, hasLength(3));
    expect(read.privatePhotos, hasLength(1));
    expect(read.privatePhotos.single.sizeBytes, 5);
    expect(read.privatePhotos.single.path, 'photos/referenced.jpg');
    expect(
      read.privatePhotos.any((photo) => photo.path.contains('orphan')),
      isFalse,
    );

    final privateOne = _record(read.data.photos, 'private-1');
    final privateTwo = _record(read.data.photos, 'private-2');
    final externalRecord = _record(read.data.photos, 'external');
    expect(privateOne['path'], 'photos/referenced.jpg');
    expect(privateTwo['path'], 'photos/referenced.jpg');
    expect(externalRecord['path'], isNull);
    expect(externalRecord['sourcePath'], isNull);
    expect(await _fingerprint(external), externalBefore);
  });

  test('missing referenced private photo fails Preview and Export cleanly',
      () async {
    await importedPhotos.create();
    await boxes[StorageKeys.boxPhotos]!.put('missing', {
      'id': 'missing',
      'path': p.join(importedPhotos.path, 'missing.jpg'),
    });
    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'missing'),
      BackupFailureKind.privatePhotoMissing,
    );
  });

  test('directory and traversal Photo paths are rejected', () async {
    await importedPhotos.create();
    final directory = await Directory(
      p.join(importedPhotos.path, 'not-a-photo'),
    ).create();
    await boxes[StorageKeys.boxPhotos]!.put('directory', {
      'id': 'directory',
      'path': directory.path,
    });
    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'directory'),
      BackupFailureKind.privatePhotoRead,
    );

    await boxes[StorageKeys.boxPhotos]!.clear();
    final target = File(p.join(importedPhotos.path, 'target.jpg'));
    await target.writeAsBytes([1]);
    await boxes[StorageKeys.boxPhotos]!.put('traversal', {
      'id': 'traversal',
      'path': '${importedPhotos.path}/nested/../target.jpg',
    });
    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'traversal'),
      BackupFailureKind.privatePhotoRead,
    );
  });

  test('imported_photos root symlink cannot expose a Finder directory',
      () async {
    final finderRoot = await Directory(
      p.join(root.path, 'Finder', 'private-source'),
    ).create(recursive: true);
    final sentinel = File(p.join(finderRoot.path, 'sentinel.jpg'));
    await sentinel.writeAsBytes([10, 20, 30, 40]);
    final before = await _fingerprint(sentinel);
    await Link(importedPhotos.path).create(finderRoot.path);
    await boxes[StorageKeys.boxPhotos]!.put('sentinel', {
      'id': 'sentinel',
      'path': p.join(importedPhotos.path, 'sentinel.jpg'),
    });

    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'root-symlink'),
      BackupFailureKind.privatePhotoRead,
    );
    expect(await _fingerprint(sentinel), before);
  });

  test('nested symlink is rejected before the external target is read',
      () async {
    await importedPhotos.create();
    final sentinel = File(p.join(root.path, 'Finder', 'sentinel.jpg'));
    await sentinel.create(recursive: true);
    await sentinel.writeAsBytes([4, 3, 2, 1]);
    final before = await _fingerprint(sentinel);
    final linked = Link(p.join(importedPhotos.path, 'linked.jpg'));
    await linked.create(sentinel.path);
    await boxes[StorageKeys.boxPhotos]!.put('linked', {
      'id': 'linked',
      'path': linked.path,
    });

    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'nested-symlink'),
      BackupFailureKind.privatePhotoRead,
    );
    expect(await _fingerprint(sentinel), before);
  });

  test('a managed hard link is rejected without changing its external inode',
      () async {
    await importedPhotos.create();
    final sentinel = File(p.join(root.path, 'Finder', 'hard-link-source.jpg'));
    await sentinel.create(recursive: true);
    await sentinel.writeAsBytes([6, 7, 8, 9]);
    final before = await _fingerprint(sentinel);
    final linked = p.join(importedPhotos.path, 'hard-link.jpg');
    final linkResult = await Process.run('ln', [sentinel.path, linked]);
    expect(linkResult.exitCode, 0);
    await boxes[StorageKeys.boxPhotos]!.put('hard-link', {
      'id': 'hard-link',
      'path': linked,
      'contentHash': sha256.convert([6, 7, 8, 9]).toString(),
    });

    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'hard-link'),
      BackupFailureKind.privatePhotoRead,
    );
    expect(await _fingerprint(sentinel), before);
  });

  test('contentHash mismatch fails Preview and Export without residue',
      () async {
    await importedPhotos.create();
    final photo = File(p.join(importedPhotos.path, 'digest.jpg'));
    await photo.writeAsBytes([1, 2, 3]);
    await boxes[StorageKeys.boxPhotos]!.putAll({
      'mismatch': {
        'id': 'mismatch',
        'path': photo.path,
        'contentHash': sha256.convert([9, 9, 9]).toString(),
      },
      'second-reference': {
        'id': 'second-reference',
        'path': photo.path,
        'contentHash': sha256.convert([1, 2, 3]).toString(),
      },
    });

    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'digest-mismatch'),
      BackupFailureKind.privatePhotoRead,
    );
  });

  test('file replacement after inventory is detected before archive commit',
      () async {
    await importedPhotos.create();
    final photo = File(p.join(importedPhotos.path, 'replace.jpg'));
    await photo.writeAsBytes([1, 2, 3, 4]);
    await boxes[StorageKeys.boxPhotos]!.put('replace', {
      'id': 'replace',
      'path': photo.path,
      'contentHash': sha256.convert([1, 2, 3, 4]).toString(),
    });
    var replaced = false;
    final hardened = BackupService(
      tripsBox: boxes[StorageKeys.boxTrips],
      footprintsBox: boxes[StorageKeys.boxFootprints],
      photosBox: boxes[StorageKeys.boxPhotos],
      guidesBox: boxes[StorageKeys.boxGuides],
      settingsBox: boxes[StorageKeys.boxSettings],
      metadataBox: boxes[StorageKeys.boxMetadata],
      applicationSupportDirectoryResolver: () async => support,
      importedPhotosDirectoryResolver: () async => importedPhotos,
      onStage: (stage) async {
        if (!replaced && stage == BackupServiceStage.serialization) {
          replaced = true;
          await photo.delete();
          await photo.writeAsBytes([1, 2, 3, 4]);
        }
      },
    );

    final destination = _destination(output, 'inode-replacement');
    await expectLater(
      hardened.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(await destination.exists(), isFalse);
    expect(
      output.listSync().where((entity) => entity.path.endsWith('.partial')),
      isEmpty,
    );
  });

  test('root replacement after inventory cannot expose an external directory',
      () async {
    await importedPhotos.create();
    final photo = File(p.join(importedPhotos.path, 'managed.jpg'));
    await photo.writeAsBytes([1, 3, 5, 7]);
    await boxes[StorageKeys.boxPhotos]!.put('managed', {
      'id': 'managed',
      'path': photo.path,
      'contentHash': sha256.convert([1, 3, 5, 7]).toString(),
    });
    final finderRoot = await Directory(
      p.join(root.path, 'Finder', 'replacement'),
    ).create(recursive: true);
    final sentinel = File(p.join(finderRoot.path, 'managed.jpg'));
    await sentinel.writeAsBytes([9, 8, 7, 6]);
    final before = await _fingerprint(sentinel);
    final originalRoot = Directory('${importedPhotos.path}.original');
    var replaced = false;
    final hardened = BackupService(
      tripsBox: boxes[StorageKeys.boxTrips],
      footprintsBox: boxes[StorageKeys.boxFootprints],
      photosBox: boxes[StorageKeys.boxPhotos],
      guidesBox: boxes[StorageKeys.boxGuides],
      settingsBox: boxes[StorageKeys.boxSettings],
      metadataBox: boxes[StorageKeys.boxMetadata],
      applicationSupportDirectoryResolver: () async => support,
      importedPhotosDirectoryResolver: () async => importedPhotos,
      onStage: (stage) async {
        if (!replaced && stage == BackupServiceStage.serialization) {
          replaced = true;
          await importedPhotos.rename(originalRoot.path);
          await Link(importedPhotos.path).create(finderRoot.path);
        }
      },
    );

    final destination = _destination(output, 'root-runtime-replacement');
    await expectLater(
      hardened.createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(await destination.exists(), isFalse);
    expect(
      output.listSync().where((entity) => entity.path.endsWith('.partial')),
      isEmpty,
    );
    expect(await _fingerprint(sentinel), before);
  });

  test('archive collision identity folds case and Unicode NFC', () {
    expect(
      ManagedFileIdentity.archiveCollisionKey('photos/A/Photo.JPG'),
      ManagedFileIdentity.archiveCollisionKey('photos/a/photo.jpg'),
    );
    expect(
      ManagedFileIdentity.archiveCollisionKey('photos/caf\u00e9.jpg'),
      ManagedFileIdentity.archiveCollisionKey('photos/cafe\u0301.jpg'),
    );
  });

  test(
    'case and Unicode aliases of one inode reuse the first archive path',
    () async {
      await importedPhotos.create();
      final firstPath = p.join(importedPhotos.path, 'Caf\u00e9.JPG');
      final aliasPath = p.join(importedPhotos.path, 'cafe\u0301.jpg');
      final bytes = [3, 1, 4, 1, 5, 9];
      await File(firstPath).writeAsBytes(bytes);
      expect(
        await File(aliasPath).exists(),
        isTrue,
        reason: 'The macOS managed-volume fixture must expose the alias.',
      );
      final hash = sha256.convert(bytes).toString();
      await boxes[StorageKeys.boxPhotos]!.putAll({
        'nfc-photo': {
          'id': 'nfc-photo',
          'path': firstPath,
          'contentHash': hash,
        },
        'nfd-photo': {
          'id': 'nfd-photo',
          'path': aliasPath,
          'contentHash': hash,
        },
      });

      final destination = _destination(output, 'physical-alias');
      await service().createBackup(
        destination: destination,
        appVersion: '0.35.0+3',
      );
      final read = await const BackupReader().read(destination);
      expect(read.privatePhotos, hasLength(1));
      final firstRecord = _record(read.data.photos, 'nfc-photo');
      final aliasRecord = _record(read.data.photos, 'nfd-photo');
      expect(firstRecord['path'], read.privatePhotos.single.path);
      expect(aliasRecord['path'], read.privatePhotos.single.path);

      final preview = await const RestorePreviewService().create(destination);
      expect(preview.privatePhotoCount, 1);
      final restored = await RestoreExecutionService(
        boxes: boxes,
        applicationSupportDirectoryResolver: () async => support,
        businessWrites: BusinessWriteCoordinator(),
      ).restore(destination);
      expect(restored.isSuccess, isTrue, reason: restored.errorDescription);
    },
    skip: !Platform.isMacOS,
  );

  test('outside absolute Photo path is metadata-only and never copied',
      () async {
    final sentinel = File(p.join(root.path, 'Finder', 'outside.jpg'));
    await sentinel.create(recursive: true);
    await sentinel.writeAsBytes([8, 7, 6, 5, 4]);
    final before = await _fingerprint(sentinel);
    await boxes[StorageKeys.boxPhotos]!.put('outside', {
      'id': 'outside',
      'path': sentinel.path,
      'sourcePath': sentinel.path,
    });

    final preview = await service().preview();
    expect(preview.privatePhotoCount, 0);
    expect(preview.externalPhotoCount, 1);
    final destination = _destination(output, 'outside');
    await service().createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    );
    final read = await const BackupReader().read(destination);
    expect(read.privatePhotos, isEmpty);
    final record = _record(read.data.photos, 'outside');
    expect(record['path'], isNull);
    expect(record['sourcePath'], isNull);
    expect(await _fingerprint(sentinel), before);
  });

  test('unreadable referenced file fails without archive or partial residue',
      () async {
    await importedPhotos.create();
    final unreadable = File(p.join(importedPhotos.path, 'unreadable.jpg'));
    await unreadable.writeAsBytes([1, 1, 2, 3, 5, 8]);
    await boxes[StorageKeys.boxPhotos]!.put('unreadable', {
      'id': 'unreadable',
      'path': unreadable.path,
    });
    await Process.run('/bin/chmod', ['000', unreadable.path]);
    try {
      await _expectPreviewAndExportFailure(
        service(),
        _destination(output, 'unreadable'),
        BackupFailureKind.permissionDenied,
      );
    } finally {
      await Process.run('/bin/chmod', ['600', unreadable.path]);
    }
  });

  test('managed root must be the fixed direct imported_photos child', () async {
    final nested = Directory(
      p.join(support.path, 'unexpected', 'imported_photos'),
    );
    await _expectPreviewAndExportFailure(
      service(imported: nested),
      _destination(output, 'nested-root'),
      BackupFailureKind.privatePhotoRead,
    );

    final wrongName = Directory(p.join(support.path, 'private_photos'));
    await _expectPreviewAndExportFailure(
      service(imported: wrongName),
      _destination(output, 'wrong-name'),
      BackupFailureKind.privatePhotoRead,
    );

    final outside = Directory(
      p.join(root.path, 'Finder', 'imported_photos'),
    );
    await _expectPreviewAndExportFailure(
      service(imported: outside),
      _destination(output, 'outside-root'),
      BackupFailureKind.privatePhotoRead,
    );
  });

  test('blank, relative, traversal, and filesystem-root managed paths fail',
      () async {
    final invalidRoots = <Directory>[
      Directory(''),
      Directory('relative/imported_photos'),
      Directory('${support.path}/../support/imported_photos'),
      Directory('/'),
    ];
    for (var index = 0; index < invalidRoots.length; index++) {
      await _expectPreviewAndExportFailure(
        service(imported: invalidRoots[index]),
        _destination(output, 'invalid-root-$index'),
        BackupFailureKind.privatePhotoRead,
      );
    }
  });

  test('portable payload integrity rejects one-way and invalid-key records',
      () async {
    await boxes[StorageKeys.boxTrips]!.put('trip-1', {
      'id': 'trip-1',
      'footprintIds': ['footprint-1'],
    });
    await boxes[StorageKeys.boxFootprints]!.put('footprint-1', {
      'id': 'footprint-1',
      'tripId': null,
    });
    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'one-way'),
      BackupFailureKind.integrity,
    );

    await boxes[StorageKeys.boxTrips]!.clear();
    await boxes[StorageKeys.boxFootprints]!.clear();
    await boxes[StorageKeys.boxPhotos]!.put('wrong-key', {
      'id': 'actual-id',
      'path': 'https://example.test/photo.jpg',
    });
    await _expectPreviewAndExportFailure(
      service(),
      _destination(output, 'key-mismatch'),
      BackupFailureKind.integrity,
    );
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

File _destination(Directory output, String name) => File(
      p.join(output.path, '$name${BackupService.fileExtension}'),
    );

Map<Object?, Object?> _record(List<BackupEntry> entries, String id) =>
    Map<Object?, Object?>.from(
      entries.singleWhere((entry) => entry.key == id).value! as Map,
    );

Future<void> _expectPreviewAndExportFailure(
  BackupService service,
  File destination,
  BackupFailureKind expectedKind,
) async {
  await expectLater(
    service.preview(),
    throwsA(
      isA<BackupException>().having(
        (error) => error.kind,
        'kind',
        expectedKind,
      ),
    ),
  );
  await expectLater(
    service.createBackup(
      destination: destination,
      appVersion: '0.35.0+3',
    ),
    throwsA(
      isA<BackupException>().having(
        (error) => error.kind,
        'kind',
        expectedKind,
      ),
    ),
  );
  expect(await destination.exists(), isFalse);
  expect(
    destination.parent.listSync().where(
          (entity) => entity.path.endsWith('.partial'),
        ),
    isEmpty,
  );
}

Future<_FileFingerprint> _fingerprint(File file) async {
  final stat = await file.stat();
  final inodeResult =
      await Process.run('/usr/bin/stat', ['-f', '%i', file.path]);
  if (inodeResult.exitCode != 0) {
    throw StateError('Unable to read inode for ${file.path}');
  }
  return _FileFingerprint(
    inode: (inodeResult.stdout as String).trim(),
    size: stat.size,
    modified: stat.modified,
    sha256Value: (await sha256.bind(file.openRead()).first).toString(),
  );
}

class _FileFingerprint {
  const _FileFingerprint({
    required this.inode,
    required this.size,
    required this.modified,
    required this.sha256Value,
  });

  final String inode;
  final int size;
  final DateTime modified;
  final String sha256Value;

  @override
  bool operator ==(Object other) =>
      other is _FileFingerprint &&
      inode == other.inode &&
      size == other.size &&
      modified == other.modified &&
      sha256Value == other.sha256Value;

  @override
  int get hashCode => Object.hash(inode, size, modified, sha256Value);

  @override
  String toString() =>
      'inode=$inode size=$size modified=$modified sha256=$sha256Value';
}
