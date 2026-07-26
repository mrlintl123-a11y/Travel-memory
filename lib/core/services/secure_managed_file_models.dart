import 'dart:io';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

typedef SecureFileCopyProgress = void Function(int copiedBytes);
typedef SecureFileCopyStarted = void Function(int totalBytes);
typedef SecureFileCopyCancellationCheck = void Function();
typedef SecureDestinationMutationTestHook = void Function(File destination);

enum SecureLocalFileCapability { macOsDescriptorSafe, unsupported }

enum SecureFileFailureKind {
  unsupported,
  destinationExists,
  permissionDenied,
  io,
  crossDevice,
  invalidArgument,
  badFileDescriptor,
  pathSafety,
  destinationCleanup,
  unknown,
}

/// Deterministic native-call seam used only by focused storage safety tests.
class SecureFileSyscallTestHooks {
  int? failOpenCall;
  int openErrno = 13;
  int? failFstatCall;
  int fstatErrno = 5;
  int? failCloseCall;
  int closeErrno = 5;
  int? cloneErrno;
  int? renameErrno;
  int? failNativeStringAllocationCall;
  int? failDestinationWriteAfterBytes;
  int destinationWriteErrno = 5;
  int? fsyncErrno;
  int? unlinkErrno;
  SecureDestinationMutationTestHook? beforeDestinationVerification;
  final Map<String, int> deniedOpenPaths = {};

  int openCallCount = 0;
  int fstatCallCount = 0;
  int closeCallCount = 0;
  int closeFailureCount = 0;
  int nativeStringAllocationCallCount = 0;
  int activeNativeStringAllocations = 0;
  final Set<int> openDescriptors = {};
  final List<String> openedPaths = [];
}

class SecureManagedFileException implements Exception {
  const SecureManagedFileException(
    this.message, {
    this.path,
    this.cause,
    this.kind = SecureFileFailureKind.unknown,
    this.errno,
  });

  final String message;
  final String? path;
  final Object? cause;
  final SecureFileFailureKind kind;
  final int? errno;

  @override
  String toString() => path == null
      ? 'SecureManagedFileException: $message'
      : 'SecureManagedFileException: $message ($path)';
}

class ManagedFileIdentity {
  const ManagedFileIdentity({
    required this.canonicalPath,
    required this.device,
    required this.inode,
    required this.linkCount,
    required this.sizeBytes,
    required this.modifiedNanoseconds,
    this.changedNanoseconds = 0,
    this.generation = 0,
    required this.sha256Value,
  });

  final String canonicalPath;
  final int device;
  final int inode;
  final int linkCount;
  final int sizeBytes;
  final int modifiedNanoseconds;
  final int changedNanoseconds;
  final int generation;
  final String sha256Value;

  String get stableKey => '$device:$inode';

  bool samePhysicalFile(ManagedFileIdentity other) =>
      device == other.device && inode == other.inode;

  bool sameVersion(ManagedFileIdentity other) =>
      samePhysicalFile(other) &&
      sizeBytes == other.sizeBytes &&
      modifiedNanoseconds == other.modifiedNanoseconds &&
      changedNanoseconds == other.changedNanoseconds &&
      generation == other.generation;

  static String archiveCollisionKey(String archivePath) =>
      unorm.nfc(archivePath).toLowerCase();
}

class ValidatedManagedFileIdentity {
  const ValidatedManagedFileIdentity({
    required this.file,
    required this.canonicalParentPath,
    required this.parentDevice,
    required this.parentInode,
    required this.leafName,
  });

  final ManagedFileIdentity file;
  final String canonicalParentPath;
  final int parentDevice;
  final int parentInode;
  final String leafName;
}

class SecureFileCopyResult {
  const SecureFileCopyResult({
    required this.sourceIdentity,
    required this.destination,
    required this.usedClone,
    required this.peakBufferBytes,
    this.destinationIdentity,
  });

  final ManagedFileIdentity sourceIdentity;
  final File destination;
  final bool usedClone;
  final int peakBufferBytes;
  final ManagedFileIdentity? destinationIdentity;
}

class SecureDestinationExportResult {
  const SecureDestinationExportResult({
    required this.destination,
    required this.identity,
    required this.writtenBytes,
    required this.peakBufferBytes,
  });

  final File destination;
  final ManagedFileIdentity identity;
  final int writtenBytes;
  final int peakBufferBytes;
}
