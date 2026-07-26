import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/services/data_reset_file_system.dart';

void main() {
  test('Data Reset previews and clears backup staging and photo quarantine',
      () async {
    final root = await Directory.systemTemp.createTemp('backup-reset-');
    try {
      final support = await Directory(p.join(root.path, 'support')).create();
      final backupOperations = await Directory(
        p.join(support.path, 'backup_operations', 'operation-1'),
      ).create(recursive: true);
      final quarantine = await Directory(
        p.join(support.path, 'photo_delete_quarantine', 'operation-2'),
      ).create(recursive: true);
      await File(p.join(backupOperations.path, 'snapshot.jpg'))
          .writeAsBytes([1, 2, 3, 4]);
      await File(p.join(quarantine.path, 'deleted.jpg'))
          .writeAsBytes([5, 6, 7]);
      final temporary = await Directory(p.join(root.path, 'tmp')).create();
      final cache = await Directory(p.join(root.path, 'cache')).create();
      final fileSystem = DefaultDataResetFileSystem(
        applicationSupportDirectoryResolver: () async => support,
        backupOperationsDirectoryResolver: () async => backupOperations.parent,
        photoDeleteQuarantineDirectoryResolver: () async => quarantine.parent,
        temporaryDirectoryResolver: () async => temporary,
        cacheDirectoryResolver: () async => cache,
      );

      final preview = await fileSystem.preview();
      expect(preview.backupOperationArtifactCount, 1);
      expect(preview.backupOperationArtifactSizeBytes, 4);
      expect(preview.quarantineFileCount, 1);
      expect(preview.quarantineSizeBytes, 3);

      final result = await fileSystem.clearManagedFiles();
      expect(result.failures, isEmpty);
      expect(result.clearedBackupOperationArtifactCount, 1);
      expect(result.clearedQuarantineFileCount, 1);
      expect(await backupOperations.parent.list().isEmpty, isTrue);
      expect(await quarantine.parent.list().isEmpty, isTrue);
    } finally {
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}
