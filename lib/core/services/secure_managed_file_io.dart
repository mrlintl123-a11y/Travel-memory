import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'managed_path_safety.dart';
import 'secure_managed_file_models.dart';

final class _DarwinStat extends Struct {
  @Int32()
  external int device;

  @Uint16()
  external int mode;

  @Uint16()
  external int linkCount;

  @Uint64()
  external int inode;

  @Uint32()
  external int userId;

  @Uint32()
  external int groupId;

  @Int32()
  external int specialDevice;

  @Int64()
  external int accessedSeconds;

  @Int64()
  external int accessedNanoseconds;

  @Int64()
  external int modifiedSeconds;

  @Int64()
  external int modifiedSubseconds;

  @Int64()
  external int changedSeconds;

  @Int64()
  external int changedNanoseconds;

  @Int64()
  external int createdSeconds;

  @Int64()
  external int createdNanoseconds;

  @Int64()
  external int sizeBytes;

  @Int64()
  external int blocks;

  @Int32()
  external int blockSize;

  @Uint32()
  external int flags;

  @Uint32()
  external int generation;

  @Int32()
  external int reserved;

  @Array(2)
  external Array<Int64> reservedLarge;
}

typedef _OpenNative = Int32 Function(Pointer<Utf8>, Int32, Int32);
typedef _OpenDart = int Function(Pointer<Utf8>, int, int);
typedef _OpenAtNative = Int32 Function(Int32, Pointer<Utf8>, Int32, Int32);
typedef _OpenAtDart = int Function(int, Pointer<Utf8>, int, int);
typedef _CloseNative = Int32 Function(Int32);
typedef _CloseDart = int Function(int);
typedef _ReadNative = IntPtr Function(Int32, Pointer<Uint8>, IntPtr);
typedef _ReadDart = int Function(int, Pointer<Uint8>, int);
typedef _WriteNative = IntPtr Function(Int32, Pointer<Uint8>, IntPtr);
typedef _WriteDart = int Function(int, Pointer<Uint8>, int);
typedef _FsyncNative = Int32 Function(Int32);
typedef _FsyncDart = int Function(int);
typedef _UnlinkNative = Int32 Function(Pointer<Utf8>);
typedef _UnlinkDart = int Function(Pointer<Utf8>);
typedef _FstatNative = Int32 Function(Int32, Pointer<_DarwinStat>);
typedef _FstatDart = int Function(int, Pointer<_DarwinStat>);
typedef _FcntlPathNative = Int32 Function(Int32, Int32, Pointer<Void>);
typedef _FcntlPathDart = int Function(int, int, Pointer<Void>);
typedef _FcloneFileAtNative = Int32 Function(
  Int32,
  Int32,
  Pointer<Utf8>,
  Uint32,
);
typedef _FcloneFileAtDart = int Function(int, int, Pointer<Utf8>, int);
typedef _RenameAtXNative = Int32 Function(
  Int32,
  Pointer<Utf8>,
  Int32,
  Pointer<Utf8>,
  Uint32,
);
typedef _RenameAtXDart = int Function(
  int,
  Pointer<Utf8>,
  int,
  Pointer<Utf8>,
  int,
);
typedef _ErrorNative = Pointer<Int32> Function();
typedef _ErrorDart = Pointer<Int32> Function();

class _StatSnapshot {
  const _StatSnapshot({
    required this.device,
    required this.mode,
    required this.linkCount,
    required this.inode,
    required this.sizeBytes,
    required this.modifiedSeconds,
    required this.modifiedSubseconds,
    required this.changedSeconds,
    required this.changedNanoseconds,
    required this.generation,
  });

  final int device;
  final int mode;
  final int linkCount;
  final int inode;
  final int sizeBytes;
  final int modifiedSeconds;
  final int modifiedSubseconds;
  final int changedSeconds;
  final int changedNanoseconds;
  final int generation;
}

class SecureManagedFileAccess {
  const SecureManagedFileAccess({SecureFileSyscallTestHooks? testHooks})
      : _testHooks = testHooks;

  final SecureFileSyscallTestHooks? _testHooks;

  SecureLocalFileCapability get capability => Platform.isMacOS
      ? SecureLocalFileCapability.macOsDescriptorSafe
      : SecureLocalFileCapability.unsupported;

  Future<ValidatedManagedFileIdentity> identifyFileForCommit(File file) async {
    if (capability != SecureLocalFileCapability.macOsDescriptorSafe) {
      throw const SecureManagedFileException(
        'Validated local-file identity is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final canonicalParent = p.normalize(
      await file.parent.resolveSymbolicLinks(),
    );
    final leaf = p.basename(file.path);
    if (leaf.isEmpty ||
        leaf == '.' ||
        leaf == '..' ||
        p.basename(leaf) != leaf) {
      throw SecureManagedFileException(
        'Validated source leaf is unsafe.',
        path: file.path,
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    final parentFd = _openDirectoryPath(canonicalParent);
    try {
      final parentStat = _statFd(parentFd, canonicalParent);
      final sourceFd = _openRelative(
        parentFd,
        leaf,
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      try {
        final identity = _hashOpenFile(
          sourceFd,
          p.join(canonicalParent, leaf),
          rejectHardLinks: true,
        );
        return ValidatedManagedFileIdentity(
          file: identity,
          canonicalParentPath: canonicalParent,
          parentDevice: parentStat.device,
          parentInode: parentStat.inode,
          leafName: leaf,
        );
      } finally {
        _closeFd(sourceFd);
      }
    } finally {
      _closeFd(parentFd);
    }
  }

  static const int bufferSize = 1024 * 1024;
  static const int _oReadOnly = 0x0000;
  static const int _oWriteOnly = 0x0001;
  static const int _oCreate = 0x00000200;
  static const int _oExclusive = 0x00000800;
  static const int _oNoFollow = 0x00000100;
  static const int _oDirectory = 0x00100000;
  static const int _oCloseOnExec = 0x01000000;
  static const int _oNoFollowAny = 0x20000000;
  static const int _regularFileMode = 0x8000;
  static const int _fileTypeMask = 0xf000;
  static const int _cloneNoFollowAny = 0x0008;
  static const int _renameExclusive = 0x0004;
  static const int _renameNoFollowAny = 0x0010;
  static const int _fcntlGetPath = 50;
  static const int _maxPathBytes = 1024;

  static final DynamicLibrary _libc = DynamicLibrary.process();
  static final _OpenDart _open =
      _libc.lookupFunction<_OpenNative, _OpenDart>('open');
  static final _OpenAtDart _openAt =
      _libc.lookupFunction<_OpenAtNative, _OpenAtDart>('openat');
  static final _CloseDart _closeNative =
      _libc.lookupFunction<_CloseNative, _CloseDart>('close');
  static final _ReadDart _read =
      _libc.lookupFunction<_ReadNative, _ReadDart>('read');
  static final _WriteDart _write =
      _libc.lookupFunction<_WriteNative, _WriteDart>('write');
  static final _FsyncDart _fsync =
      _libc.lookupFunction<_FsyncNative, _FsyncDart>('fsync');
  static final _UnlinkDart _unlink =
      _libc.lookupFunction<_UnlinkNative, _UnlinkDart>('unlink');
  static final _FstatDart _fstat =
      _libc.lookupFunction<_FstatNative, _FstatDart>('fstat\$INODE64');
  static final _FcntlPathDart _fcntlPath =
      _libc.lookupFunction<_FcntlPathNative, _FcntlPathDart>('fcntl');
  static final _FcloneFileAtDart? _fcloneFileAt = _lookupClone();
  static final _RenameAtXDart? _renameAtX = _lookupRenameAtX();
  static final _ErrorDart _errorPointer =
      _libc.lookupFunction<_ErrorNative, _ErrorDart>('__error');

  Future<ManagedFileIdentity> inspectManaged({
    required Directory root,
    required File file,
    bool rejectHardLinks = true,
  }) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Descriptor-safe managed-file access is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final validatedRoot = await ManagedPathSafety.validateRealDirectory(root);
    final lexicalRootPath = p.normalize(validatedRoot.absolute.path);
    final rootPath = p.normalize(await validatedRoot.resolveSymbolicLinks());
    final suppliedCandidatePath = p.normalize(file.absolute.path);
    final relative = p.isWithin(lexicalRootPath, suppliedCandidatePath)
        ? p.relative(suppliedCandidatePath, from: lexicalRootPath)
        : p.isWithin(rootPath, suppliedCandidatePath)
            ? p.relative(suppliedCandidatePath, from: rootPath)
            : throw SecureManagedFileException(
                'Managed candidate escaped its validated root.',
                path: suppliedCandidatePath,
              );
    if (p.isAbsolute(relative) ||
        p.split(relative).any((part) => part == '.' || part == '..')) {
      throw SecureManagedFileException(
        'Managed relative path is unsafe.',
        path: suppliedCandidatePath,
      );
    }
    // Resolve only the already-validated directory itself. Child lookup remains
    // descriptor-relative and O_NOFOLLOW_ANY, so no child symlink is followed.
    final candidatePath = p.normalize(p.join(rootPath, relative));

    final rootFd = _openPath(
      rootPath,
      _oReadOnly | _oDirectory | _oCloseOnExec | _oNoFollowAny,
    );
    try {
      final rootBefore = _statFd(rootFd, rootPath);
      final fileFd = _openManagedFile(rootFd, relative);
      try {
        final result = _hashOpenFile(
          fileFd,
          candidatePath,
          rejectHardLinks: rejectHardLinks,
        );
        final rootAfter = _statFd(rootFd, rootPath);
        if (!_sameNode(rootBefore, rootAfter)) {
          throw SecureManagedFileException(
            'Managed root changed during secure read.',
            path: rootPath,
          );
        }
        _verifyNamedRootAndLeaf(
          rootPath: rootPath,
          expectedRoot: rootBefore,
          rootFd: rootFd,
          relative: relative,
          expectedFile: result,
          rejectHardLinks: rejectHardLinks,
        );
        return result;
      } finally {
        _closeFd(fileFd);
      }
    } finally {
      _closeFd(rootFd);
    }
  }

  Future<ManagedFileIdentity> inspectExternal(File file) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Descriptor-safe external-file access is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final path = await _canonicalExternalPath(file);
    final parentFd = _openDirectoryPath(p.dirname(path));
    try {
      final fd = _openRelative(
        parentFd,
        p.basename(path),
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      try {
        return _hashOpenFile(fd, path, rejectHardLinks: false);
      } finally {
        _closeFd(fd);
      }
    } finally {
      _closeFd(parentFd);
    }
  }

  Future<SecureFileCopyResult> copyExternalToNewFile({
    required File source,
    required File destination,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Descriptor-safe file copy is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final sourcePath = await _canonicalExternalPath(source);
    final destinationFile = await destination.create(exclusive: true);
    try {
      final sourceParentFd = _openDirectoryPath(p.dirname(sourcePath));
      try {
        final sourceFd = _openRelative(
          sourceParentFd,
          p.basename(sourcePath),
          _oReadOnly | _oCloseOnExec | _oNoFollow,
        );
        try {
          final before = _statFd(sourceFd, sourcePath);
          _ensureRegular(before, sourcePath, rejectHardLinks: false);
          final output = await destinationFile.open(mode: FileMode.writeOnly);
          Digest? digest;
          final hashSink = sha256.startChunkedConversion(
            ChunkedConversionSink<Digest>.withCallback(
              (values) => digest = values.single,
            ),
          );
          var written = 0;
          try {
            written = await _copyFd(
              sourceFd,
              output,
              hashSink,
              onProgress: onProgress,
              cancellationCheck: cancellationCheck,
            );
            await output.flush();
          } finally {
            hashSink.close();
            await output.close();
          }
          final after = _statFd(sourceFd, sourcePath);
          if (!_sameVersion(before, after) || written != before.sizeBytes) {
            throw SecureManagedFileException(
              'Source changed during secure copy.',
              path: sourcePath,
            );
          }
          return SecureFileCopyResult(
            sourceIdentity: _identity(
              sourcePath,
              after,
              digest!.toString(),
            ),
            destination: destinationFile,
            usedClone: false,
            peakBufferBytes: bufferSize,
          );
        } finally {
          _closeFd(sourceFd);
        }
      } finally {
        _closeFd(sourceParentFd);
      }
    } catch (_) {
      if (await destinationFile.exists()) await destinationFile.delete();
      rethrow;
    }
  }

  /// Opens only the exact absolute leaf returned by NSOpenPanel.
  ///
  /// This intentionally never opens, resolves, enumerates, or canonicalizes
  /// the selected file's parent directory.
  Future<SecureFileCopyResult> copySelectedLeafToManagedFile({
    required File source,
    required File destination,
    int maximumBytes = 0xffffffff,
    SecureFileCopyStarted? onStarted,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Sandbox-safe selected-file import is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    cancellationCheck?.call();
    final sourcePath = _validatedSelectedLeaf(source);
    final destinationPath = _validatedSelectedLeaf(destination);
    ManagedFileIdentity? createdIdentity;
    var destinationCreated = false;
    try {
      final sourceFd = _openPath(
        sourcePath,
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      try {
        final sourceBefore = _statFd(sourceFd, sourcePath);
        final descriptorPathBefore = _pathForOpenFile(sourceFd, sourcePath);
        _ensureRegular(sourceBefore, sourcePath, rejectHardLinks: false);
        if (sourceBefore.sizeBytes <= 0 ||
            sourceBefore.sizeBytes > maximumBytes) {
          throw SecureManagedFileException(
            'Selected file size is outside the supported limit.',
            path: sourcePath,
            kind: SecureFileFailureKind.pathSafety,
          );
        }
        onStarted?.call(sourceBefore.sizeBytes);
        cancellationCheck?.call();

        final destinationFd = _openPathWithMode(
          destinationPath,
          _oWriteOnly | _oCreate | _oExclusive | _oCloseOnExec | _oNoFollow,
          0x180, // 0600
        );
        destinationCreated = true;
        try {
          final destinationBefore = _statFd(destinationFd, destinationPath);
          _ensureRegular(
            destinationBefore,
            destinationPath,
            rejectHardLinks: true,
          );
          createdIdentity = _identity(destinationPath, destinationBefore, '');

          Digest? copiedDigest;
          final hashSink = sha256.startChunkedConversion(
            ChunkedConversionSink<Digest>.withCallback(
              (values) => copiedDigest = values.single,
            ),
          );
          final buffer = calloc<Uint8>(bufferSize);
          var written = 0;
          try {
            while (true) {
              cancellationCheck?.call();
              final count = _read(sourceFd, buffer, bufferSize);
              if (count < 0) {
                final errno = _errorPointer().value;
                throw _nativeFailure('read', sourcePath, errno);
              }
              if (count == 0) break;
              var offset = 0;
              while (offset < count) {
                final failAfter = _testHooks?.failDestinationWriteAfterBytes;
                if (failAfter != null && written >= failAfter) {
                  throw _nativeFailure(
                    'write',
                    destinationPath,
                    _testHooks!.destinationWriteErrno,
                  );
                }
                final writeCount = _write(
                  destinationFd,
                  buffer + offset,
                  count - offset,
                );
                if (writeCount < 0) {
                  final errno = _errorPointer().value;
                  throw _nativeFailure('write', destinationPath, errno);
                }
                if (writeCount == 0) {
                  throw SecureManagedFileException(
                    'write returned zero before the selected file was complete.',
                    path: destinationPath,
                    kind: SecureFileFailureKind.io,
                  );
                }
                hashSink.add(
                  Uint8List.fromList(
                    buffer.asTypedList(count).sublist(
                          offset,
                          offset + writeCount,
                        ),
                  ),
                );
                offset += writeCount;
                written += writeCount;
                onProgress?.call(written);
              }
              cancellationCheck?.call();
              await Future<void>.delayed(Duration.zero);
            }
          } finally {
            calloc.free(buffer);
            hashSink.close();
          }

          final injectedFsync = _testHooks?.fsyncErrno;
          final fsyncResult =
              injectedFsync == null ? _fsync(destinationFd) : -1;
          if (fsyncResult != 0) {
            final errno = injectedFsync ?? _errorPointer().value;
            throw _nativeFailure('fsync', destinationPath, errno);
          }
          cancellationCheck?.call();
          final sourceAfter = _statFd(sourceFd, sourcePath);
          final descriptorPathAfter = _pathForOpenFile(sourceFd, sourcePath);
          final destinationAfter = _statFd(destinationFd, destinationPath);
          if (!_sameVersion(sourceBefore, sourceAfter) ||
              sourceBefore.linkCount != sourceAfter.linkCount ||
              descriptorPathBefore != descriptorPathAfter ||
              written != sourceBefore.sizeBytes) {
            throw SecureManagedFileException(
              'Selected source changed during secure import.',
              path: sourcePath,
              kind: SecureFileFailureKind.pathSafety,
            );
          }
          if (!_sameNode(destinationBefore, destinationAfter) ||
              destinationAfter.sizeBytes != written) {
            throw SecureManagedFileException(
              'Managed copy identity or size changed during secure import.',
              path: destinationPath,
              kind: SecureFileFailureKind.pathSafety,
            );
          }
          createdIdentity = _identity(
            destinationPath,
            destinationAfter,
            copiedDigest!.toString(),
          );
        } finally {
          _closeFd(destinationFd);
        }

        _testHooks?.beforeDestinationVerification?.call(destination);
        final verificationFd = _openPath(
          destinationPath,
          _oReadOnly | _oCloseOnExec | _oNoFollow,
        );
        late final ManagedFileIdentity destinationIdentity;
        try {
          destinationIdentity = _hashOpenFile(
            verificationFd,
            destinationPath,
            rejectHardLinks: true,
          );
        } finally {
          _closeFd(verificationFd);
        }
        final sourceIdentity = _identity(
          sourcePath,
          sourceBefore,
          createdIdentity.sha256Value,
        );
        if (!destinationIdentity.samePhysicalFile(createdIdentity) ||
            destinationIdentity.sizeBytes != sourceIdentity.sizeBytes ||
            destinationIdentity.sha256Value != sourceIdentity.sha256Value) {
          throw SecureManagedFileException(
            'Managed copy failed size/SHA-256 verification.',
            path: destinationPath,
            kind: SecureFileFailureKind.pathSafety,
          );
        }
        return SecureFileCopyResult(
          sourceIdentity: sourceIdentity,
          destination: destination,
          destinationIdentity: destinationIdentity,
          usedClone: false,
          peakBufferBytes: bufferSize,
        );
      } finally {
        _closeFd(sourceFd);
      }
    } catch (error, stackTrace) {
      if (destinationCreated && createdIdentity != null) {
        try {
          await deleteExportedFileIfIdentityMatches(
            destination: destination,
            expectedIdentity: createdIdentity,
          );
        } catch (cleanupError) {
          Error.throwWithStackTrace(
            SecureManagedFileException(
              'Selected-file import failed and its managed partial copy '
              'could not be removed. Original: $error. Cleanup: $cleanupError',
              path: destinationPath,
              cause: error,
              kind: SecureFileFailureKind.destinationCleanup,
            ),
            stackTrace,
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<SecureFileCopyResult> copyManagedToImmutableSnapshot({
    required Directory root,
    required File source,
    required ManagedFileIdentity expectedIdentity,
    required File destination,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Descriptor-safe immutable staging is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    cancellationCheck?.call();
    final current = await inspectManaged(root: root, file: source);
    if (!current.sameVersion(expectedIdentity) ||
        current.sha256Value != expectedIdentity.sha256Value) {
      throw SecureManagedFileException(
        'Managed source changed before immutable staging.',
        path: source.path,
      );
    }
    await destination.parent.create(recursive: true);
    if (await destination.exists()) {
      throw SecureManagedFileException(
        'Immutable staging destination already exists.',
        path: destination.path,
      );
    }

    if (await _tryClone(source, destination, expectedIdentity: current)) {
      cancellationCheck?.call();
      final staged = await destination.stat();
      if (staged.type != FileSystemEntityType.file ||
          staged.size != current.sizeBytes) {
        throw SecureManagedFileException(
          'Cloned immutable snapshot failed size/type validation.',
          path: destination.path,
        );
      }
      onProgress?.call(current.sizeBytes);
      await ManagedPathSafety.validateRealDirectory(root);
      return SecureFileCopyResult(
        sourceIdentity: current,
        destination: destination,
        usedClone: true,
        peakBufferBytes: 0,
      );
    }

    final copied = await copyExternalToNewFile(
      source: File(current.canonicalPath),
      destination: destination,
      onProgress: onProgress,
      cancellationCheck: cancellationCheck,
    );
    if (copied.sourceIdentity.sha256Value != current.sha256Value ||
        copied.sourceIdentity.sizeBytes != current.sizeBytes ||
        !copied.sourceIdentity.sameVersion(current) ||
        copied.sourceIdentity.linkCount != current.linkCount ||
        copied.sourceIdentity.linkCount > 1) {
      if (await destination.exists()) await destination.delete();
      throw SecureManagedFileException(
        'Streamed immutable snapshot source changed.',
        path: source.path,
      );
    }
    await ManagedPathSafety.validateRealDirectory(root);
    return copied;
  }

  /// Atomically moves one already-managed regular file without replacing an
  /// existing destination. Both directory trees are descriptor-walked with
  /// O_NOFOLLOW before the rename.
  Future<ManagedFileIdentity> atomicMoveManaged({
    required Directory sourceRoot,
    required File source,
    required Directory destinationRoot,
    required File destination,
  }) async {
    final expected = await inspectManaged(root: sourceRoot, file: source);
    await destination.parent.create(recursive: true);
    if (await destination.exists()) {
      throw SecureManagedFileException(
        'Atomic managed destination already exists.',
        path: destination.path,
      );
    }
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Descriptor-safe atomic move is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }

    final rename = _renameAtX;
    if (rename == null) {
      throw const SecureManagedFileException(
        'Exclusive atomic rename is unavailable.',
      );
    }
    final sourceLocation = await _managedLocation(sourceRoot, source);
    final destinationLocation = await _managedLocation(
      destinationRoot,
      destination,
      allowMissingLeaf: true,
    );
    final sourceFd = _openDirectoryPath(sourceLocation.rootPath);
    final sourceParents = <int>[];
    final destinationParents = <int>[];
    try {
      final destinationFd = _openDirectoryPath(destinationLocation.rootPath);
      try {
        final sourceParentFd = _openParentDirectories(
          sourceFd,
          sourceLocation.parentParts,
          sourceParents,
        );
        final destinationParentFd = _openParentDirectories(
          destinationFd,
          destinationLocation.parentParts,
          destinationParents,
        );
        final sourceName = _allocateNativeString(sourceLocation.leaf);
        try {
          final destinationName =
              _allocateNativeString(destinationLocation.leaf);
          try {
            final injected = _testHooks?.renameErrno;
            final result = injected == null
                ? rename(
                    sourceParentFd,
                    sourceName,
                    destinationParentFd,
                    destinationName,
                    _renameExclusive | _renameNoFollowAny,
                  )
                : -1;
            if (result != 0) {
              final errno = injected ?? _errorPointer().value;
              throw _nativeFailure(
                'renameatx_np',
                '${source.path} -> ${destination.path}',
                errno,
              );
            }
          } finally {
            _freeNativeString(destinationName);
          }
        } finally {
          _freeNativeString(sourceName);
        }
      } finally {
        for (final fd in destinationParents.reversed) {
          _closeFd(fd);
        }
        _closeFd(destinationFd);
      }
    } finally {
      for (final fd in sourceParents.reversed) {
        _closeFd(fd);
      }
      _closeFd(sourceFd);
    }
    final moved = await inspectManaged(
      root: destinationRoot,
      file: destination,
    );
    if (moved.sha256Value != expected.sha256Value ||
        moved.sizeBytes != expected.sizeBytes ||
        !moved.samePhysicalFile(expected)) {
      throw SecureManagedFileException(
        'Atomic managed move changed file content.',
        path: destination.path,
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    return moved;
  }

  /// Commits a user-selected backup destination without ever replacing a
  /// competing path. Source and destination must share one canonical parent.
  Future<void> commitFileExclusive({
    required File source,
    required File destination,
    required ValidatedManagedFileIdentity validatedSource,
  }) async {
    if (!Platform.isMacOS) {
      throw const SecureManagedFileException(
        'Exclusive local-file commit is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final rename = _renameAtX;
    if (rename == null) {
      throw const SecureManagedFileException(
        'Exclusive atomic rename is unavailable.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final sourceParent =
        p.normalize(await source.parent.resolveSymbolicLinks());
    final destinationParent =
        p.normalize(await destination.parent.resolveSymbolicLinks());
    final sourceLeaf = p.basename(source.path);
    if (!p.equals(sourceParent, destinationParent) ||
        !p.equals(sourceParent, validatedSource.canonicalParentPath) ||
        sourceLeaf != validatedSource.leafName) {
      throw SecureManagedFileException(
        'Exclusive commit source location does not match validation.',
        path: '${source.path} -> ${destination.path}',
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    final parentFd = _openDirectoryPath(sourceParent);
    try {
      final parentStat = _statFd(parentFd, sourceParent);
      if (parentStat.device != validatedSource.parentDevice ||
          parentStat.inode != validatedSource.parentInode) {
        throw SecureManagedFileException(
          'Validated source parent identity changed before commit.',
          path: sourceParent,
          kind: SecureFileFailureKind.pathSafety,
        );
      }
      final sourceFd = _openRelative(
        parentFd,
        sourceLeaf,
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      try {
        final current = _hashOpenFile(
          sourceFd,
          p.join(sourceParent, sourceLeaf),
          rejectHardLinks: true,
        );
        if (!_matchesValidatedFile(current, validatedSource.file)) {
          throw SecureManagedFileException(
            'Validated source content or identity changed before commit.',
            path: source.path,
            kind: SecureFileFailureKind.pathSafety,
          );
        }
        final namedSourceFd = _openRelative(
          parentFd,
          sourceLeaf,
          _oReadOnly | _oCloseOnExec | _oNoFollow,
        );
        try {
          final namedStat = _statFd(namedSourceFd, source.path);
          if (!_statMatchesIdentity(namedStat, current)) {
            throw SecureManagedFileException(
              'Named source leaf no longer identifies the validated file.',
              path: source.path,
              kind: SecureFileFailureKind.pathSafety,
            );
          }
          final sourceName = _allocateNativeString(sourceLeaf);
          try {
            final destinationName =
                _allocateNativeString(p.basename(destination.path));
            try {
              final injected = _testHooks?.renameErrno;
              final result = injected == null
                  ? rename(
                      parentFd,
                      sourceName,
                      parentFd,
                      destinationName,
                      _renameExclusive | _renameNoFollowAny,
                    )
                  : -1;
              if (result != 0) {
                final errno = injected ?? _errorPointer().value;
                throw _nativeFailure(
                  'renameatx_np',
                  destination.path,
                  errno,
                );
              }
            } finally {
              _freeNativeString(destinationName);
            }
          } finally {
            _freeNativeString(sourceName);
          }
        } finally {
          _closeFd(namedSourceFd);
        }
      } finally {
        _closeFd(sourceFd);
      }
    } finally {
      _closeFd(parentFd);
    }
  }

  /// Streams one already validated, App-managed file into exactly the leaf
  /// returned by NSSavePanel. No file or directory is created beside that
  /// selected leaf.
  Future<SecureDestinationExportResult> exportValidatedFileExclusive({
    required File source,
    required File destination,
    required ValidatedManagedFileIdentity validatedSource,
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) async {
    if (capability != SecureLocalFileCapability.macOsDescriptorSafe) {
      throw const SecureManagedFileException(
        'Sandbox-safe local-file export is unsupported on this platform.',
        kind: SecureFileFailureKind.unsupported,
      );
    }
    final destinationPath = _validatedSelectedDestination(destination);
    cancellationCheck?.call();

    ManagedFileIdentity? createdIdentity;
    var destinationCreatedByThisOperation = false;
    try {
      final sourceParent =
          p.normalize(await source.parent.resolveSymbolicLinks());
      final sourceLeaf = p.basename(source.path);
      if (!p.equals(sourceParent, validatedSource.canonicalParentPath) ||
          sourceLeaf != validatedSource.leafName) {
        throw SecureManagedFileException(
          'Export source location does not match its validated identity.',
          path: source.path,
          kind: SecureFileFailureKind.pathSafety,
        );
      }
      final sourceParentFd = _openDirectoryPath(sourceParent);
      try {
        final parentStat = _statFd(sourceParentFd, sourceParent);
        if (parentStat.device != validatedSource.parentDevice ||
            parentStat.inode != validatedSource.parentInode) {
          throw SecureManagedFileException(
            'Validated export source parent changed.',
            path: sourceParent,
            kind: SecureFileFailureKind.pathSafety,
          );
        }
        final sourceFd = _openRelative(
          sourceParentFd,
          sourceLeaf,
          _oReadOnly | _oCloseOnExec | _oNoFollow,
        );
        try {
          final sourceBefore = _statFd(sourceFd, source.path);
          _ensureRegular(sourceBefore, source.path, rejectHardLinks: true);
          if (!_statMatchesIdentity(sourceBefore, validatedSource.file)) {
            throw SecureManagedFileException(
              'Validated export source changed before copying.',
              path: source.path,
              kind: SecureFileFailureKind.pathSafety,
            );
          }

          final destinationFd = _openPathWithMode(
            destinationPath,
            _oWriteOnly | _oCreate | _oExclusive | _oCloseOnExec | _oNoFollow,
            0x180, // 0600
          );
          destinationCreatedByThisOperation = true;
          try {
            final destinationBefore = _statFd(
              destinationFd,
              destinationPath,
            );
            _ensureRegular(
              destinationBefore,
              destinationPath,
              rejectHardLinks: true,
            );
            createdIdentity = _identity(
              destinationPath,
              destinationBefore,
              '',
            );

            Digest? copiedDigest;
            final hashSink = sha256.startChunkedConversion(
              ChunkedConversionSink<Digest>.withCallback(
                (values) => copiedDigest = values.single,
              ),
            );
            final buffer = calloc<Uint8>(bufferSize);
            var written = 0;
            try {
              while (true) {
                cancellationCheck?.call();
                final count = _read(sourceFd, buffer, bufferSize);
                if (count < 0) {
                  final errno = _errorPointer().value;
                  throw _nativeFailure('read', source.path, errno);
                }
                if (count == 0) break;
                var offset = 0;
                while (offset < count) {
                  final failAfter = _testHooks?.failDestinationWriteAfterBytes;
                  if (failAfter != null && written >= failAfter) {
                    throw _nativeFailure(
                      'write',
                      destinationPath,
                      _testHooks!.destinationWriteErrno,
                    );
                  }
                  final writeCount = _write(
                    destinationFd,
                    buffer + offset,
                    count - offset,
                  );
                  if (writeCount < 0) {
                    final errno = _errorPointer().value;
                    throw _nativeFailure('write', destinationPath, errno);
                  }
                  if (writeCount == 0) {
                    throw SecureManagedFileException(
                      'write returned zero before the archive was complete.',
                      path: destinationPath,
                      kind: SecureFileFailureKind.io,
                    );
                  }
                  hashSink.add(
                    Uint8List.fromList(
                      buffer.asTypedList(count).sublist(
                            offset,
                            offset + writeCount,
                          ),
                    ),
                  );
                  offset += writeCount;
                  written += writeCount;
                  onProgress?.call(written);
                }
                cancellationCheck?.call();
                await Future<void>.delayed(Duration.zero);
              }
            } finally {
              calloc.free(buffer);
              hashSink.close();
            }

            final injectedFsync = _testHooks?.fsyncErrno;
            final fsyncResult =
                injectedFsync == null ? _fsync(destinationFd) : -1;
            if (fsyncResult != 0) {
              final errno = injectedFsync ?? _errorPointer().value;
              throw _nativeFailure('fsync', destinationPath, errno);
            }
            final sourceAfter = _statFd(sourceFd, source.path);
            final destinationAfter = _statFd(
              destinationFd,
              destinationPath,
            );
            if (!_sameVersion(sourceBefore, sourceAfter) ||
                !_statMatchesIdentity(sourceAfter, validatedSource.file) ||
                copiedDigest.toString() != validatedSource.file.sha256Value ||
                written != validatedSource.file.sizeBytes) {
              throw SecureManagedFileException(
                'Validated archive source changed during export.',
                path: source.path,
                kind: SecureFileFailureKind.pathSafety,
              );
            }
            if (!_sameNode(destinationBefore, destinationAfter) ||
                destinationAfter.sizeBytes != written) {
              throw SecureManagedFileException(
                'Selected destination identity or size changed during export.',
                path: destinationPath,
                kind: SecureFileFailureKind.pathSafety,
              );
            }
          } finally {
            _closeFd(destinationFd);
          }
        } finally {
          _closeFd(sourceFd);
        }
      } finally {
        _closeFd(sourceParentFd);
      }

      _testHooks?.beforeDestinationVerification?.call(destination);
      final verificationFd = _openPath(
        destinationPath,
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      late final ManagedFileIdentity verified;
      try {
        verified = _hashOpenFile(
          verificationFd,
          destinationPath,
          rejectHardLinks: true,
        );
      } finally {
        _closeFd(verificationFd);
      }
      if (!verified.samePhysicalFile(createdIdentity) ||
          verified.sizeBytes != validatedSource.file.sizeBytes ||
          verified.sha256Value != validatedSource.file.sha256Value) {
        throw SecureManagedFileException(
          'Selected destination failed post-write size/SHA-256 validation.',
          path: destinationPath,
          kind: SecureFileFailureKind.pathSafety,
        );
      }
      return SecureDestinationExportResult(
        destination: destination,
        identity: verified,
        writtenBytes: verified.sizeBytes,
        peakBufferBytes: bufferSize,
      );
    } catch (error, stackTrace) {
      if (destinationCreatedByThisOperation && createdIdentity != null) {
        try {
          await deleteExportedFileIfIdentityMatches(
            destination: destination,
            expectedIdentity: createdIdentity,
          );
        } catch (cleanupError) {
          Error.throwWithStackTrace(
            SecureManagedFileException(
              'Export failed and the exact destination created by this '
              'operation could not be removed. Original: $error. '
              'Cleanup: $cleanupError',
              path: destinationPath,
              cause: error,
              kind: SecureFileFailureKind.destinationCleanup,
            ),
            stackTrace,
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> deleteExportedFileIfIdentityMatches({
    required File destination,
    required ManagedFileIdentity expectedIdentity,
  }) async {
    final destinationPath = _validatedSelectedDestination(destination);
    final fd = _openPath(
      destinationPath,
      _oReadOnly | _oCloseOnExec | _oNoFollow,
    );
    try {
      final current = _statFd(fd, destinationPath);
      _ensureRegular(current, destinationPath, rejectHardLinks: true);
      if (current.device != expectedIdentity.device ||
          current.inode != expectedIdentity.inode) {
        throw SecureManagedFileException(
          'Refusing to delete a destination no longer owned by this export.',
          path: destinationPath,
          kind: SecureFileFailureKind.pathSafety,
        );
      }
    } finally {
      _closeFd(fd);
    }
    final native = _allocateNativeString(destinationPath);
    try {
      final injected = _testHooks?.unlinkErrno;
      final result = injected == null ? _unlink(native) : -1;
      if (result != 0) {
        final errno = injected ?? _errorPointer().value;
        throw _nativeFailure('unlink', destinationPath, errno);
      }
    } finally {
      _freeNativeString(native);
    }
  }

  Future<bool> _tryClone(
    File source,
    File destination, {
    required ManagedFileIdentity expectedIdentity,
  }) async {
    final clone = _fcloneFileAt;
    if (clone == null) return false;
    final sourceParentPath = await source.parent.resolveSymbolicLinks();
    final destinationParentPath =
        await destination.parent.resolveSymbolicLinks();
    final sourceParentFd = _openDirectoryPath(sourceParentPath);
    try {
      final sourceFd = _openRelative(
        sourceParentFd,
        p.basename(source.path),
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
      try {
        final destinationRootFd = _openDirectoryPath(destinationParentPath);
        try {
          final before = _statFd(sourceFd, source.path);
          if (before.device != expectedIdentity.device ||
              before.inode != expectedIdentity.inode ||
              before.linkCount != expectedIdentity.linkCount ||
              before.linkCount > 1 ||
              before.sizeBytes != expectedIdentity.sizeBytes ||
              before.modifiedSeconds * 1000000000 + before.modifiedSubseconds !=
                  expectedIdentity.modifiedNanoseconds) {
            throw SecureManagedFileException(
              'Managed source identity changed before clone.',
              path: source.path,
              kind: SecureFileFailureKind.pathSafety,
            );
          }
          final name = _allocateNativeString(p.basename(destination.path));
          int result;
          int? errno;
          try {
            final injected = _testHooks?.cloneErrno;
            if (injected != null) {
              result = -1;
              errno = injected;
            } else {
              result = clone(
                sourceFd,
                destinationRootFd,
                name,
                _cloneNoFollowAny,
              );
              if (result != 0) errno = _errorPointer().value;
            }
          } finally {
            _freeNativeString(name);
          }
          if (result != 0) {
            if (_isCloneFallbackErrno(errno!)) return false;
            throw _nativeFailure('fclonefileat', destination.path, errno);
          }
          final after = _statFd(sourceFd, source.path);
          if (!_sameVersion(before, after) ||
              after.linkCount != before.linkCount) {
            throw SecureManagedFileException(
              'Managed source identity changed during clone.',
              path: source.path,
              kind: SecureFileFailureKind.pathSafety,
            );
          }
          return true;
        } finally {
          _closeFd(destinationRootFd);
        }
      } finally {
        _closeFd(sourceFd);
      }
    } finally {
      _closeFd(sourceParentFd);
    }
  }

  ManagedFileIdentity _hashOpenFile(
    int fd,
    String path, {
    required bool rejectHardLinks,
  }) {
    final before = _statFd(fd, path);
    _ensureRegular(before, path, rejectHardLinks: rejectHardLinks);
    Digest? digest;
    final hashSink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (values) => digest = values.single,
      ),
    );
    final buffer = calloc<Uint8>(bufferSize);
    var total = 0;
    try {
      while (true) {
        final count = _read(fd, buffer, bufferSize);
        if (count < 0) {
          final errno = _errorPointer().value;
          throw _nativeFailure('read', path, errno);
        }
        if (count == 0) break;
        final chunk = Uint8List.fromList(buffer.asTypedList(count));
        hashSink.add(chunk);
        total += count;
      }
    } finally {
      calloc.free(buffer);
      hashSink.close();
    }
    final after = _statFd(fd, path);
    if (!_sameVersion(before, after) || total != before.sizeBytes) {
      throw SecureManagedFileException(
        'File identity changed during secure read.',
        path: path,
      );
    }
    return _identity(path, after, digest!.toString());
  }

  void _verifyNamedRootAndLeaf({
    required String rootPath,
    required _StatSnapshot expectedRoot,
    required int rootFd,
    required String relative,
    required ManagedFileIdentity expectedFile,
    required bool rejectHardLinks,
  }) {
    final namedRootFd = _openDirectoryPath(rootPath);
    try {
      final namedRoot = _statFd(namedRootFd, rootPath);
      if (!_sameNode(expectedRoot, namedRoot)) {
        throw SecureManagedFileException(
          'Managed root path was replaced during secure read.',
          path: rootPath,
        );
      }
    } finally {
      _closeFd(namedRootFd);
    }

    final namedFileFd = _openManagedFile(rootFd, relative);
    try {
      final namedFile = _statFd(namedFileFd, relative);
      _ensureRegular(
        namedFile,
        relative,
        rejectHardLinks: rejectHardLinks,
      );
      final modifiedNanoseconds =
          namedFile.modifiedSeconds * 1000000000 + namedFile.modifiedSubseconds;
      if (namedFile.device != expectedFile.device ||
          namedFile.inode != expectedFile.inode ||
          namedFile.linkCount != expectedFile.linkCount ||
          namedFile.sizeBytes != expectedFile.sizeBytes ||
          modifiedNanoseconds != expectedFile.modifiedNanoseconds) {
        throw SecureManagedFileException(
          'Managed file path was replaced during secure read.',
          path: expectedFile.canonicalPath,
        );
      }
    } finally {
      _closeFd(namedFileFd);
    }
  }

  Future<int> _copyFd(
    int sourceFd,
    RandomAccessFile output,
    ByteConversionSink hashSink, {
    SecureFileCopyProgress? onProgress,
    SecureFileCopyCancellationCheck? cancellationCheck,
  }) async {
    final buffer = calloc<Uint8>(bufferSize);
    var total = 0;
    try {
      while (true) {
        cancellationCheck?.call();
        final count = _read(sourceFd, buffer, bufferSize);
        if (count < 0) {
          final errno = _errorPointer().value;
          throw _nativeFailure('read', 'fd:$sourceFd', errno);
        }
        if (count == 0) break;
        final chunk = Uint8List.fromList(buffer.asTypedList(count));
        await output.writeFrom(chunk);
        hashSink.add(chunk);
        total += count;
        onProgress?.call(total);
        // Yield between fixed-size chunks so UI cancellation and progress
        // rendering remain responsive on the non-clone fallback path.
        await Future<void>.delayed(Duration.zero);
      }
      return total;
    } finally {
      calloc.free(buffer);
    }
  }

  int _openPath(String path, int flags) => _openPathWithMode(path, flags, 0);

  int _openPathWithMode(String path, int flags, int mode) {
    final native = _allocateNativeString(path);
    try {
      final hooks = _testHooks;
      if (hooks != null) {
        hooks.openCallCount++;
        hooks.openedPaths.add(path);
        final deniedErrno = hooks.deniedOpenPaths[path];
        if (deniedErrno != null) {
          throw _nativeFailure('open', path, deniedErrno);
        }
        if (hooks.failOpenCall == hooks.openCallCount) {
          throw _nativeFailure('open', path, hooks.openErrno);
        }
      }
      final fd = _open(native, flags, mode);
      if (fd < 0) {
        final errno = _errorPointer().value;
        throw _nativeFailure('open', path, errno);
      }
      hooks?.openDescriptors.add(fd);
      return fd;
    } finally {
      _freeNativeString(native);
    }
  }

  String _validatedSelectedDestination(File destination) {
    final supplied = destination.path;
    final normalized = p.normalize(destination.absolute.path);
    final leaf = p.basename(normalized);
    if (supplied.trim() != supplied ||
        !p.isAbsolute(supplied) ||
        p.normalize(supplied) != supplied ||
        leaf.isEmpty ||
        leaf == '.' ||
        leaf == '..' ||
        leaf.contains('/') ||
        leaf.contains('\\') ||
        p.basename(leaf) != leaf) {
      throw SecureManagedFileException(
        'NSSavePanel destination must be one normalized absolute file leaf.',
        path: supplied,
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    return normalized;
  }

  String _validatedSelectedLeaf(File file) {
    final supplied = file.path;
    final normalized = p.normalize(file.absolute.path);
    final leaf = p.basename(normalized);
    if (supplied.trim() != supplied ||
        !p.isAbsolute(supplied) ||
        p.normalize(supplied) != supplied ||
        leaf.isEmpty ||
        leaf == '.' ||
        leaf == '..' ||
        leaf.contains('/') ||
        leaf.contains('\\') ||
        p.basename(leaf) != leaf) {
      throw SecureManagedFileException(
        'Selected path must be one normalized absolute file leaf.',
        path: supplied,
        kind: SecureFileFailureKind.pathSafety,
      );
    }
    return normalized;
  }

  int _openRelative(int rootFd, String relative, int flags) {
    final native = _allocateNativeString(relative);
    try {
      final hooks = _testHooks;
      if (hooks != null) {
        hooks.openCallCount++;
        hooks.openedPaths.add(relative);
        final deniedErrno = hooks.deniedOpenPaths[relative];
        if (deniedErrno != null) {
          throw _nativeFailure('openat', relative, deniedErrno);
        }
        if (hooks.failOpenCall == hooks.openCallCount) {
          throw _nativeFailure('openat', relative, hooks.openErrno);
        }
      }
      final fd = _openAt(rootFd, native, flags, 0);
      if (fd < 0) {
        final errno = _errorPointer().value;
        throw _nativeFailure('openat', relative, errno);
      }
      hooks?.openDescriptors.add(fd);
      return fd;
    } finally {
      _freeNativeString(native);
    }
  }

  int _openManagedFile(int rootFd, String relative) {
    final parts = p.split(relative);
    if (parts.isEmpty) {
      throw SecureManagedFileException(
        'Managed relative file path is empty.',
        path: relative,
      );
    }
    var parentFd = rootFd;
    final intermediateFds = <int>[];
    try {
      for (final directoryName in parts.take(parts.length - 1)) {
        final directoryFd = _openRelative(
          parentFd,
          directoryName,
          _oReadOnly | _oDirectory | _oCloseOnExec | _oNoFollow,
        );
        intermediateFds.add(directoryFd);
        parentFd = directoryFd;
      }
      return _openRelative(
        parentFd,
        parts.last,
        _oReadOnly | _oCloseOnExec | _oNoFollow,
      );
    } finally {
      for (final fd in intermediateFds.reversed) {
        _closeFd(fd);
      }
    }
  }

  int _openDirectoryPath(String path) => _openPath(
        path,
        _oReadOnly | _oDirectory | _oCloseOnExec | _oNoFollowAny,
      );

  int _openParentDirectories(
    int rootFd,
    List<String> parts,
    List<int> opened,
  ) {
    var current = rootFd;
    for (final part in parts) {
      final next = _openRelative(
        current,
        part,
        _oReadOnly | _oDirectory | _oCloseOnExec | _oNoFollow,
      );
      opened.add(next);
      current = next;
    }
    return current;
  }

  Future<_ManagedLocation> _managedLocation(
    Directory root,
    File file, {
    bool allowMissingLeaf = false,
  }) async {
    final validatedRoot = await ManagedPathSafety.validateRealDirectory(root);
    final lexicalRoot = p.normalize(validatedRoot.absolute.path);
    final canonicalRoot = p.normalize(
      await validatedRoot.resolveSymbolicLinks(),
    );
    final lexicalFile = p.normalize(file.absolute.path);
    final relative = p.isWithin(lexicalRoot, lexicalFile)
        ? p.relative(lexicalFile, from: lexicalRoot)
        : p.isWithin(canonicalRoot, lexicalFile)
            ? p.relative(lexicalFile, from: canonicalRoot)
            : throw SecureManagedFileException(
                'Managed move escaped its validated root.',
                path: lexicalFile,
              );
    final parts = p.split(relative);
    if (parts.isEmpty ||
        p.isAbsolute(relative) ||
        parts.any((part) => part == '.' || part == '..')) {
      throw SecureManagedFileException(
        'Managed move path is unsafe.',
        path: lexicalFile,
      );
    }
    if (!allowMissingLeaf && !await file.exists()) {
      throw SecureManagedFileException(
        'Managed move source does not exist.',
        path: lexicalFile,
      );
    }
    return _ManagedLocation(
      rootPath: canonicalRoot,
      parentParts: parts.take(parts.length - 1).toList(),
      leaf: parts.last,
    );
  }

  Future<String> _canonicalExternalPath(File file) async {
    final lexical = p.normalize(file.absolute.path);
    final type = await FileSystemEntity.type(lexical, followLinks: false);
    if (type != FileSystemEntityType.file) {
      throw SecureManagedFileException(
        'External import source must be a regular non-symlink file.',
        path: lexical,
      );
    }
    final canonicalParent = await file.parent.resolveSymbolicLinks();
    return p.normalize(p.join(canonicalParent, p.basename(lexical)));
  }

  _StatSnapshot _statFd(int fd, String path) {
    final stat = calloc<_DarwinStat>();
    try {
      final hooks = _testHooks;
      if (hooks != null) {
        hooks.fstatCallCount++;
        if (hooks.failFstatCall == hooks.fstatCallCount) {
          throw _nativeFailure('fstat', path, hooks.fstatErrno);
        }
      }
      if (_fstat(fd, stat) != 0) {
        final errno = _errorPointer().value;
        throw _nativeFailure('fstat', path, errno);
      }
      return _StatSnapshot(
        device: stat.ref.device,
        mode: stat.ref.mode,
        linkCount: stat.ref.linkCount,
        inode: stat.ref.inode,
        sizeBytes: stat.ref.sizeBytes,
        modifiedSeconds: stat.ref.modifiedSeconds,
        modifiedSubseconds: stat.ref.modifiedSubseconds,
        changedSeconds: stat.ref.changedSeconds,
        changedNanoseconds: stat.ref.changedNanoseconds,
        generation: stat.ref.generation,
      );
    } finally {
      calloc.free(stat);
    }
  }

  String _pathForOpenFile(int fd, String selectedPath) {
    final buffer = calloc<Uint8>(_maxPathBytes);
    try {
      final result = _fcntlPath(fd, _fcntlGetPath, buffer.cast<Void>());
      if (result != 0) {
        final errno = _errorPointer().value;
        throw _nativeFailure('fcntl(F_GETPATH)', selectedPath, errno);
      }
      return buffer.cast<Utf8>().toDartString();
    } finally {
      calloc.free(buffer);
    }
  }

  void _closeFd(int fd) {
    final hooks = _testHooks;
    var injectedFailure = false;
    if (hooks != null) {
      hooks.closeCallCount++;
      injectedFailure = hooks.failCloseCall == hooks.closeCallCount;
    }
    final result = _closeNative(fd);
    if (result != 0) {
      // errno must be captured before any later native call. Close errors are
      // secondary and intentionally never replace the primary operation error.
      _errorPointer().value;
    }
    hooks?.openDescriptors.remove(fd);
    if (hooks != null && (injectedFailure || result != 0)) {
      hooks.closeFailureCount++;
    }
  }

  SecureManagedFileException _nativeFailure(
    String operation,
    String path,
    int errno,
  ) {
    final kind = switch (errno) {
      1 || 13 => SecureFileFailureKind.permissionDenied,
      5 => SecureFileFailureKind.io,
      9 => SecureFileFailureKind.badFileDescriptor,
      17 => SecureFileFailureKind.destinationExists,
      18 => SecureFileFailureKind.crossDevice,
      22 => SecureFileFailureKind.invalidArgument,
      _ => SecureFileFailureKind.unknown,
    };
    return SecureManagedFileException(
      '$operation failed (errno $errno).',
      path: path,
      cause: OSError('$operation failed', errno),
      kind: kind,
      errno: errno,
    );
  }

  bool _isCloneFallbackErrno(int errno) =>
      errno == 18 || errno == 45 || errno == 78 || errno == 102;

  void _ensureRegular(
    _StatSnapshot stat,
    String path, {
    required bool rejectHardLinks,
  }) {
    if (stat.mode & _fileTypeMask != _regularFileMode) {
      throw SecureManagedFileException(
        'Descriptor is not a regular file.',
        path: path,
      );
    }
    if (rejectHardLinks && stat.linkCount > 1) {
      throw SecureManagedFileException(
        'Managed private photos cannot be hard links.',
        path: path,
      );
    }
  }

  ManagedFileIdentity _identity(
    String path,
    _StatSnapshot stat,
    String digest,
  ) =>
      ManagedFileIdentity(
        canonicalPath: p.normalize(File(path).absolute.path),
        device: stat.device,
        inode: stat.inode,
        linkCount: stat.linkCount,
        sizeBytes: stat.sizeBytes,
        modifiedNanoseconds:
            stat.modifiedSeconds * 1000000000 + stat.modifiedSubseconds,
        changedNanoseconds:
            stat.changedSeconds * 1000000000 + stat.changedNanoseconds,
        generation: stat.generation,
        sha256Value: digest,
      );

  bool _sameNode(_StatSnapshot a, _StatSnapshot b) =>
      a.device == b.device && a.inode == b.inode;

  bool _sameVersion(_StatSnapshot a, _StatSnapshot b) =>
      _sameNode(a, b) &&
      a.sizeBytes == b.sizeBytes &&
      a.modifiedSeconds == b.modifiedSeconds &&
      a.modifiedSubseconds == b.modifiedSubseconds &&
      a.changedSeconds == b.changedSeconds &&
      a.changedNanoseconds == b.changedNanoseconds &&
      a.generation == b.generation;

  bool _matchesValidatedFile(
    ManagedFileIdentity current,
    ManagedFileIdentity validated,
  ) =>
      current.sameVersion(validated) &&
      current.linkCount == validated.linkCount &&
      current.sha256Value == validated.sha256Value;

  bool _statMatchesIdentity(
    _StatSnapshot current,
    ManagedFileIdentity identity,
  ) =>
      current.device == identity.device &&
      current.inode == identity.inode &&
      current.linkCount == identity.linkCount &&
      current.sizeBytes == identity.sizeBytes &&
      current.modifiedSeconds * 1000000000 + current.modifiedSubseconds ==
          identity.modifiedNanoseconds &&
      current.changedSeconds * 1000000000 + current.changedNanoseconds ==
          identity.changedNanoseconds &&
      current.generation == identity.generation;

  Pointer<Utf8> _allocateNativeString(String value) {
    final hooks = _testHooks;
    if (hooks != null) {
      hooks.nativeStringAllocationCallCount++;
      if (hooks.failNativeStringAllocationCall ==
          hooks.nativeStringAllocationCallCount) {
        throw StateError('Injected native string allocation failure.');
      }
    }
    final pointer = value.toNativeUtf8();
    if (hooks != null) hooks.activeNativeStringAllocations++;
    return pointer;
  }

  void _freeNativeString(Pointer<Utf8> pointer) {
    calloc.free(pointer);
    final hooks = _testHooks;
    if (hooks != null) hooks.activeNativeStringAllocations--;
  }

  static _FcloneFileAtDart? _lookupClone() {
    try {
      return _libc.lookupFunction<_FcloneFileAtNative, _FcloneFileAtDart>(
        'fclonefileat',
      );
    } catch (_) {
      return null;
    }
  }

  static _RenameAtXDart? _lookupRenameAtX() {
    try {
      return _libc.lookupFunction<_RenameAtXNative, _RenameAtXDart>(
        'renameatx_np',
      );
    } catch (_) {
      return null;
    }
  }
}

class _ManagedLocation {
  const _ManagedLocation({
    required this.rootPath,
    required this.parentParts,
    required this.leaf,
  });

  final String rootPath;
  final List<String> parentParts;
  final String leaf;
}
