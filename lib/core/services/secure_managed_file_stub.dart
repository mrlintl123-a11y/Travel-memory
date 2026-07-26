import 'dart:io';

import 'secure_managed_file_models.dart';

class SecureManagedFileAccess {
  const SecureManagedFileAccess({SecureFileSyscallTestHooks? testHooks});

  static const int bufferSize = 1024 * 1024;

  SecureLocalFileCapability get capability =>
      SecureLocalFileCapability.unsupported;

  Future<ValidatedManagedFileIdentity> identifyFileForCommit(File file) =>
      throw const SecureManagedFileException(
        'Validated local-file identity is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<ManagedFileIdentity> inspectManaged({
    required Directory root,
    required File file,
    bool rejectHardLinks = true,
  }) =>
      throw const SecureManagedFileException(
        'Secure managed-file access is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<ManagedFileIdentity> inspectExternal(File file) =>
      throw const SecureManagedFileException(
        'Secure external-file access is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<SecureFileCopyResult> copyExternalToNewFile({
    required File source,
    required File destination,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) =>
      throw const SecureManagedFileException(
        'Secure file copy is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<SecureFileCopyResult> copySelectedLeafToManagedFile({
    required File source,
    required File destination,
    int maximumBytes = 0xffffffff,
    SecureFileCopyStarted? onStarted,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) =>
      throw const SecureManagedFileException(
        'Sandbox-safe selected-file import is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<SecureFileCopyResult> copyManagedToImmutableSnapshot({
    required Directory root,
    required File source,
    required ManagedFileIdentity expectedIdentity,
    required File destination,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) =>
      throw const SecureManagedFileException(
        'Immutable file staging is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<ManagedFileIdentity> atomicMoveManaged({
    required Directory sourceRoot,
    required File source,
    required Directory destinationRoot,
    required File destination,
  }) =>
      throw const SecureManagedFileException(
        'Atomic managed-file moves are unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<void> commitFileExclusive({
    required File source,
    required File destination,
    required ValidatedManagedFileIdentity validatedSource,
  }) =>
      throw const SecureManagedFileException(
        'Exclusive local-file commit is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<SecureDestinationExportResult> exportValidatedFileExclusive({
    required File source,
    required File destination,
    required ValidatedManagedFileIdentity validatedSource,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) =>
      throw const SecureManagedFileException(
        'Sandbox-safe local-file export is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );

  Future<void> deleteExportedFileIfIdentityMatches({
    required File destination,
    required ManagedFileIdentity expectedIdentity,
  }) =>
      throw const SecureManagedFileException(
        'Sandbox-safe exported-file cleanup is unavailable on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
}
