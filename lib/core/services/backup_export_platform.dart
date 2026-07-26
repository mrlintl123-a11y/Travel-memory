import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'backup_service.dart';
import 'secure_managed_file.dart';

class BackupSaveSelection {
  const BackupSaveSelection({
    required this.path,
    required this.overwriteConfirmed,
  });

  final String path;

  /// True only when the native save panel returned an already existing path.
  final bool overwriteConfirmed;
}

abstract interface class BackupExportPlatform {
  bool get isSupported;

  bool get canRevealInFileManager;

  Future<BackupSaveSelection?> chooseDestination({
    required String suggestedName,
  });

  Future<bool> revealInFileManager(String filePath);
}

class DefaultBackupExportPlatform implements BackupExportPlatform {
  const DefaultBackupExportPlatform({
    SecureManagedFileAccess secureFiles = const SecureManagedFileAccess(),
  }) : _secureFiles = secureFiles;

  final SecureManagedFileAccess _secureFiles;

  @override
  bool get isSupported =>
      _secureFiles.capability == SecureLocalFileCapability.macOsDescriptorSafe;

  @override
  bool get canRevealInFileManager => isSupported;

  @override
  Future<BackupSaveSelection?> chooseDestination({
    required String suggestedName,
  }) async {
    if (!isSupported) return null;
    final location = await getSaveLocation(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Travel Mate Backup',
          extensions: ['travelmate-backup'],
        ),
      ],
      suggestedName: suggestedName,
      confirmButtonText: '创建备份',
      canCreateDirectories: true,
    );
    if (location == null) return null;

    final selectedPath = p.normalize(location.path);
    // NSSavePanel owns extension completion through allowedContentTypes.
    // Appending a different leaf after the panel returns would discard the
    // Sandbox authorization for the exact URL selected by the user.
    if (!selectedPath.endsWith(BackupService.fileExtension)) {
      throw const FormatException(
        'NSSavePanel returned a destination without the backup extension.',
      );
    }
    final overwriteConfirmed = await File(selectedPath).exists();
    return BackupSaveSelection(
      path: selectedPath,
      overwriteConfirmed: overwriteConfirmed,
    );
  }

  @override
  Future<bool> revealInFileManager(String filePath) async {
    if (!canRevealInFileManager) return false;
    try {
      return await launchUrl(Uri.directory(p.dirname(filePath)));
    } catch (_) {
      return false;
    }
  }
}
