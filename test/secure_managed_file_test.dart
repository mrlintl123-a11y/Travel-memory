import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/services/secure_managed_file.dart';

void main() {
  group('SecureManagedFileAccess', () {
    late Directory sandbox;
    late Directory root;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('secure-file-test-');
      root = await Directory(p.join(sandbox.path, 'imported_photos')).create();
    });

    tearDown(() async {
      if (await sandbox.exists()) await sandbox.delete(recursive: true);
    });

    test('securely hashes a regular managed file', () async {
      final file = File(p.join(root.path, 'photo.jpg'));
      await file.writeAsString('travel-mate');

      final identity = await const SecureManagedFileAccess().inspectManaged(
        root: root,
        file: file,
      );

      expect(identity.sizeBytes, 11);
      expect(identity.sha256Value, hasLength(64));
      expect(identity.linkCount, 1);
    });

    test(
      'rejects a managed hard link',
      () async {
        final external = File(p.join(sandbox.path, 'external.jpg'));
        await external.writeAsString('sentinel');
        final linked = p.join(root.path, 'linked.jpg');
        final result = await Process.run('ln', [external.path, linked]);
        expect(result.exitCode, 0);

        await expectLater(
          const SecureManagedFileAccess().inspectManaged(
            root: root,
            file: File(linked),
          ),
          throwsA(isA<SecureManagedFileException>()),
        );
        expect(await external.readAsString(), 'sentinel');
      },
      skip: !Platform.isMacOS,
    );

    test(
      'rejects a managed symbolic link without reading its target',
      () async {
        final external = File(p.join(sandbox.path, 'external.jpg'));
        await external.writeAsString('sentinel');
        final linked = Link(p.join(root.path, 'linked.jpg'));
        await linked.create(external.path);

        await expectLater(
          const SecureManagedFileAccess().inspectManaged(
            root: root,
            file: File(linked.path),
          ),
          throwsA(isA<Object>()),
        );
        expect(await external.readAsString(), 'sentinel');
      },
    );

    test('moves a managed file atomically without replacement', () async {
      final quarantine =
          await Directory(p.join(sandbox.path, 'quarantine')).create();
      final source = File(p.join(root.path, 'photo.jpg'));
      final destination = File(p.join(quarantine.path, 'photo.jpg'));
      await source.writeAsString('travel-mate');

      final moved = await const SecureManagedFileAccess().atomicMoveManaged(
        sourceRoot: root,
        source: source,
        destinationRoot: quarantine,
        destination: destination,
      );

      expect(await source.exists(), isFalse);
      expect(await destination.readAsString(), 'travel-mate');
      expect(moved.sha256Value, hasLength(64));
    });

    test(
      'second and third descriptor-open failures close all earlier FDs',
      () async {
        final nested = await Directory(p.join(root.path, 'nested')).create();
        final file = File(p.join(nested.path, 'photo.jpg'));
        await file.writeAsString('descriptor-test');

        for (final failingCall in [2, 3]) {
          final hooks = SecureFileSyscallTestHooks()
            ..failOpenCall = failingCall
            ..openErrno = 13;
          await expectLater(
            SecureManagedFileAccess(testHooks: hooks).inspectManaged(
              root: root,
              file: file,
            ),
            throwsA(
              isA<SecureManagedFileException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    SecureFileFailureKind.permissionDenied,
                  )
                  .having((error) => error.errno, 'errno', 13),
            ),
          );
          expect(hooks.openDescriptors, isEmpty);
        }
      },
      skip: !Platform.isMacOS,
    );

    test(
      'fstat and close failures do not leak or mask the primary result',
      () async {
        final file = File(p.join(root.path, 'photo.jpg'));
        await file.writeAsString('descriptor-test');
        final fstatHooks = SecureFileSyscallTestHooks()
          ..failFstatCall = 1
          ..fstatErrno = 5;
        await expectLater(
          SecureManagedFileAccess(testHooks: fstatHooks).inspectManaged(
            root: root,
            file: file,
          ),
          throwsA(
            isA<SecureManagedFileException>()
                .having(
                  (error) => error.kind,
                  'kind',
                  SecureFileFailureKind.io,
                )
                .having((error) => error.errno, 'errno', 5),
          ),
        );
        expect(fstatHooks.openDescriptors, isEmpty);

        final closeHooks = SecureFileSyscallTestHooks()..failCloseCall = 1;
        final identity = await SecureManagedFileAccess(
          testHooks: closeHooks,
        ).inspectManaged(root: root, file: file);
        expect(identity.sha256Value, hasLength(64));
        expect(closeHooks.closeFailureCount, 1);
        expect(closeHooks.openDescriptors, isEmpty);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'clone falls back only for capability errno and closes all FDs',
      () async {
        final source = File(p.join(root.path, 'clone-source.jpg'));
        await source.writeAsString('clone-source');
        final expected = await const SecureManagedFileAccess().inspectManaged(
          root: root,
          file: source,
        );
        final destinationDirectory =
            await Directory(p.join(sandbox.path, 'staging')).create();

        final fallbackHooks = SecureFileSyscallTestHooks()..cloneErrno = 45;
        final fallbackDestination = File(
          p.join(destinationDirectory.path, 'fallback.jpg'),
        );
        final copied = await SecureManagedFileAccess(
          testHooks: fallbackHooks,
        ).copyManagedToImmutableSnapshot(
          root: root,
          source: source,
          expectedIdentity: expected,
          destination: fallbackDestination,
        );
        expect(copied.usedClone, isFalse);
        expect(await fallbackDestination.readAsString(), 'clone-source');
        expect(fallbackHooks.openDescriptors, isEmpty);

        for (final errorCase in <(int, SecureFileFailureKind)>[
          (13, SecureFileFailureKind.permissionDenied),
          (5, SecureFileFailureKind.io),
          (9, SecureFileFailureKind.badFileDescriptor),
          (22, SecureFileFailureKind.invalidArgument),
        ]) {
          final hooks = SecureFileSyscallTestHooks()..cloneErrno = errorCase.$1;
          final destination = File(
            p.join(destinationDirectory.path, 'blocked-${errorCase.$1}.jpg'),
          );
          await expectLater(
            SecureManagedFileAccess(
              testHooks: hooks,
            ).copyManagedToImmutableSnapshot(
              root: root,
              source: source,
              expectedIdentity: expected,
              destination: destination,
            ),
            throwsA(
              isA<SecureManagedFileException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    errorCase.$2,
                  )
                  .having(
                    (error) => error.errno,
                    'errno',
                    errorCase.$1,
                  ),
            ),
          );
          expect(await destination.exists(), isFalse);
          expect(hooks.openDescriptors, isEmpty);
        }
      },
      skip: !Platform.isMacOS,
    );

    test(
      'APFS clone path creates an immutable snapshot without a copy buffer',
      () async {
        final source = File(p.join(root.path, 'apfs-source.jpg'));
        await source.writeAsString('apfs-clone-source');
        const access = SecureManagedFileAccess();
        final expected = await access.inspectManaged(root: root, file: source);
        final staging =
            await Directory(p.join(sandbox.path, 'apfs-staging')).create();
        final result = await access.copyManagedToImmutableSnapshot(
          root: root,
          source: source,
          expectedIdentity: expected,
          destination: File(p.join(staging.path, 'snapshot.jpg')),
        );

        expect(result.usedClone, isTrue);
        expect(result.peakBufferBytes, 0);
        await source.writeAsString('changed-live-source');
        expect(await result.destination.readAsString(), 'apfs-clone-source');
      },
      skip: !Platform.isMacOS,
    );

    test(
      'exclusive rename maps collision and preserves the competing file',
      () async {
        final source = File(p.join(sandbox.path, 'source.partial'));
        final destination =
            File(p.join(sandbox.path, 'backup.travelmate-backup'));
        await source.writeAsBytes([1, 2, 3]);
        await destination.writeAsBytes([9, 8, 7, 6]);
        final before = await destination.stat();
        const access = SecureManagedFileAccess();
        final validated = await access.identifyFileForCommit(source);

        await expectLater(
          access.commitFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(
            isA<SecureManagedFileException>().having(
              (error) => error.kind,
              'kind',
              SecureFileFailureKind.destinationExists,
            ),
          ),
        );
        final after = await destination.stat();
        expect(await destination.readAsBytes(), [9, 8, 7, 6]);
        expect(after.size, before.size);
        expect(after.modified, before.modified);
        expect(await source.exists(), isTrue);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'injected exclusive rename errno is typed and all FDs close',
      () async {
        final source = File(p.join(sandbox.path, 'source.partial'));
        final destination =
            File(p.join(sandbox.path, 'backup.travelmate-backup'));
        await source.writeAsBytes([1, 2, 3]);
        final validated =
            await const SecureManagedFileAccess().identifyFileForCommit(source);
        final hooks = SecureFileSyscallTestHooks()..renameErrno = 5;
        await expectLater(
          SecureManagedFileAccess(testHooks: hooks).commitFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(
            isA<SecureManagedFileException>()
                .having(
                  (error) => error.kind,
                  'kind',
                  SecureFileFailureKind.io,
                )
                .having((error) => error.errno, 'errno', 5),
          ),
        );
        expect(hooks.openDescriptors, isEmpty);
        expect(await source.exists(), isTrue);
        expect(await destination.exists(), isFalse);
      },
      skip: !Platform.isMacOS,
    );

    for (final mutation in ['replace', 'modify', 'append', 'truncate']) {
      test(
        'exclusive commit rejects source $mutation after validation',
        () async {
          final source = File(p.join(sandbox.path, '$mutation.partial'));
          final destination = File(
            p.join(sandbox.path, '$mutation.travelmate-backup'),
          );
          final originalBytes = List<int>.generate(64, (index) => index);
          await source.writeAsBytes(originalBytes, flush: true);
          const access = SecureManagedFileAccess();
          final validated = await access.identifyFileForCommit(source);
          final originalStat = await source.stat();
          final originalHash = sha256.convert(originalBytes).toString();

          switch (mutation) {
            case 'replace':
              await source.delete();
              await source.writeAsBytes(originalBytes, flush: true);
            case 'modify':
              await source.writeAsBytes(
                List<int>.filled(originalBytes.length, 7),
                flush: true,
              );
            case 'append':
              await source.writeAsBytes(
                [8, 9],
                mode: FileMode.append,
                flush: true,
              );
            case 'truncate':
              await source.writeAsBytes(
                originalBytes.take(8).toList(),
                flush: true,
              );
          }

          await expectLater(
            access.commitFileExclusive(
              source: source,
              destination: destination,
              validatedSource: validated,
            ),
            throwsA(
              isA<SecureManagedFileException>().having(
                (error) => error.kind,
                'kind',
                SecureFileFailureKind.pathSafety,
              ),
            ),
          );
          final after = await source.stat();
          expect(await destination.exists(), isFalse);
          expect(
            sha256.convert(await source.readAsBytes()).toString() ==
                    originalHash &&
                after.size == originalStat.size &&
                after.modified == originalStat.modified &&
                mutation != 'replace',
            isFalse,
          );
        },
        skip: !Platform.isMacOS,
      );
    }

    test(
      'exclusive commit rejects a source replaced by symlink',
      () async {
        final source = File(p.join(sandbox.path, 'symlink.partial'));
        final destination =
            File(p.join(sandbox.path, 'symlink.travelmate-backup'));
        final sentinel = File(p.join(sandbox.path, 'external-sentinel'))
          ..writeAsStringSync('external-do-not-touch');
        await source.writeAsString('validated-source');
        const access = SecureManagedFileAccess();
        final validated = await access.identifyFileForCommit(source);
        final sentinelBefore = await sentinel.stat();
        final sentinelHash =
            sha256.convert(await sentinel.readAsBytes()).toString();
        await source.delete();
        await Link(source.path).create(sentinel.path);

        await expectLater(
          access.commitFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(isA<SecureManagedFileException>()),
        );
        final sentinelAfter = await sentinel.stat();
        expect(await destination.exists(), isFalse);
        expect(
          sha256.convert(await sentinel.readAsBytes()).toString(),
          sentinelHash,
        );
        expect(sentinelAfter.size, sentinelBefore.size);
        expect(sentinelAfter.modified, sentinelBefore.modified);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'second native string allocation failure frees the first allocation',
      () async {
        final source = File(p.join(sandbox.path, 'allocation.partial'));
        final destination =
            File(p.join(sandbox.path, 'allocation.travelmate-backup'));
        await source.writeAsString('validated-source');
        final validated =
            await const SecureManagedFileAccess().identifyFileForCommit(source);
        final hooks = SecureFileSyscallTestHooks()
          ..failNativeStringAllocationCall = 5;

        await expectLater(
          SecureManagedFileAccess(testHooks: hooks).commitFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(isA<StateError>()),
        );
        expect(hooks.nativeStringAllocationCallCount, 5);
        expect(hooks.activeNativeStringAllocations, 0);
        expect(hooks.openDescriptors, isEmpty);
        expect(await source.exists(), isTrue);
        expect(await destination.exists(), isFalse);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'selected leaf import succeeds when its parent and sibling are EPERM',
      () async {
        final externalDirectory =
            await Directory(p.join(sandbox.path, 'Desktop')).create();
        final source = File(
          p.join(externalDirectory.path, 'Selected.travelmate-backup'),
        );
        final sibling = p.join(externalDirectory.path, 'sibling.keep');
        final bytes = List<int>.generate(
          SecureManagedFileAccess.bufferSize + 73,
          (index) => index % 239,
        );
        await source.writeAsBytes(bytes, flush: true);
        final destination = File(
          p.join(root.path, 'selected_backup.travelmate-backup'),
        );
        final hooks = SecureFileSyscallTestHooks()
          ..deniedOpenPaths[externalDirectory.path] = 1
          ..deniedOpenPaths[sibling] = 1;
        final progress = <int>[];

        final result = await SecureManagedFileAccess(
          testHooks: hooks,
        ).copySelectedLeafToManagedFile(
          source: source,
          destination: destination,
          onProgress: progress.add,
        );

        expect(
          result.sourceIdentity.sha256Value,
          sha256.convert(bytes).toString(),
        );
        expect(
          result.destinationIdentity?.sha256Value,
          result.sourceIdentity.sha256Value,
        );
        expect(await destination.readAsBytes(), bytes);
        expect(hooks.openedPaths, contains(source.path));
        expect(hooks.openedPaths, isNot(contains(externalDirectory.path)));
        expect(hooks.openedPaths, isNot(contains(sibling)));
        expect(progress.last, bytes.length);
        expect(hooks.openDescriptors, isEmpty);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'Documents selected leaf import also avoids parent access',
      () async {
        final documents =
            await Directory(p.join(sandbox.path, 'Documents')).create();
        final source = File(
          p.join(documents.path, 'DocumentsBackup.travelmate-backup'),
        );
        await source.writeAsString('documents-selected-leaf', flush: true);
        final destination = File(
          p.join(root.path, 'documents-selected.travelmate-backup'),
        );
        final hooks = SecureFileSyscallTestHooks()
          ..deniedOpenPaths[documents.path] = 1;

        final result = await SecureManagedFileAccess(
          testHooks: hooks,
        ).copySelectedLeafToManagedFile(
          source: source,
          destination: destination,
        );

        expect(
          result.destinationIdentity?.sha256Value,
          result.sourceIdentity.sha256Value,
        );
        expect(await destination.readAsString(), 'documents-selected-leaf');
        expect(hooks.openedPaths, contains(source.path));
        expect(hooks.openedPaths, isNot(contains(documents.path)));
        expect(hooks.openDescriptors, isEmpty);
      },
      skip: !Platform.isMacOS,
    );

    test(
      'selected leaf open failure does not create a managed copy',
      () async {
        final source = File(
          p.join(sandbox.path, 'denied.travelmate-backup'),
        );
        await source.writeAsString('denied-source', flush: true);
        final destination = File(
          p.join(root.path, 'denied-managed.travelmate-backup'),
        );
        final hooks = SecureFileSyscallTestHooks()
          ..deniedOpenPaths[source.path] = 1;

        await expectLater(
          SecureManagedFileAccess(
            testHooks: hooks,
          ).copySelectedLeafToManagedFile(
            source: source,
            destination: destination,
          ),
          throwsA(
            isA<SecureManagedFileException>().having(
              (error) => error.kind,
              'kind',
              SecureFileFailureKind.permissionDenied,
            ),
          ),
        );

        expect(await destination.exists(), isFalse);
        expect(await source.readAsString(), 'denied-source');
        expect(hooks.openDescriptors, isEmpty);
      },
      skip: !Platform.isMacOS,
    );

    for (final failure in [
      'cancel-before-copy',
      'cancel-mid-copy',
      'source-append',
      'source-truncate',
      'source-replacement',
      'destination-write',
      'fsync',
      'digest',
    ]) {
      test(
        'selected leaf $failure failure removes the managed partial',
        () async {
          final source = File(
            p.join(sandbox.path, '$failure.travelmate-backup'),
          );
          final bytes = List<int>.generate(
            SecureManagedFileAccess.bufferSize * 2 + 31,
            (index) => index % 233,
          );
          await source.writeAsBytes(bytes, flush: true);
          final destination = File(
            p.join(root.path, '$failure-managed.travelmate-backup'),
          );
          final hooks = SecureFileSyscallTestHooks();
          var cancel = failure == 'cancel-before-copy';
          var sourceMutated = false;
          switch (failure) {
            case 'destination-write':
              hooks.failDestinationWriteAfterBytes =
                  SecureManagedFileAccess.bufferSize;
              break;
            case 'fsync':
              hooks.fsyncErrno = 5;
              break;
            case 'digest':
              hooks.beforeDestinationVerification = (file) {
                file.writeAsBytesSync(
                  List<int>.filled(bytes.length, 9),
                  flush: true,
                );
              };
              break;
          }

          await expectLater(
            SecureManagedFileAccess(
              testHooks: hooks,
            ).copySelectedLeafToManagedFile(
              source: source,
              destination: destination,
              onProgress: (processed) {
                if (failure == 'cancel-mid-copy') cancel = true;
                if (failure == 'source-append' && !sourceMutated) {
                  sourceMutated = true;
                  source.writeAsBytesSync([1], mode: FileMode.append);
                }
                if (failure == 'source-truncate' && !sourceMutated) {
                  sourceMutated = true;
                  source.writeAsBytesSync(bytes.take(17).toList());
                }
                if (failure == 'source-replacement' && !sourceMutated) {
                  sourceMutated = true;
                  source.renameSync('${source.path}.replaced');
                  File(source.path).writeAsBytesSync(bytes, flush: true);
                }
              },
              cancellationCheck: () {
                if (cancel) throw StateError('cancelled');
              },
            ),
            throwsA(isA<Object>()),
          );

          expect(await destination.exists(), isFalse);
          expect(hooks.openDescriptors, isEmpty);
        },
        skip: !Platform.isMacOS,
      );
    }

    test(
      'selected leaf import rejects a symlink without reading its target',
      () async {
        final target = File(p.join(sandbox.path, 'target.travelmate-backup'));
        await target.writeAsString('external-sentinel', flush: true);
        final selected = Link(
          p.join(sandbox.path, 'selected-link.travelmate-backup'),
        );
        await selected.create(target.path);
        final destination = File(
          p.join(root.path, 'symlink-managed.travelmate-backup'),
        );

        await expectLater(
          const SecureManagedFileAccess().copySelectedLeafToManagedFile(
            source: File(selected.path),
            destination: destination,
          ),
          throwsA(isA<SecureManagedFileException>()),
        );

        expect(await destination.exists(), isFalse);
        expect(await target.readAsString(), 'external-sentinel');
      },
      skip: !Platform.isMacOS,
    );

    test(
      'sandbox export creates only the exact selected leaf and verifies bytes',
      () async {
        final source = File(p.join(sandbox.path, 'validated.archive'));
        final bytes = List<int>.generate(
          SecureManagedFileAccess.bufferSize + 137,
          (index) => index % 251,
        );
        await source.writeAsBytes(bytes, flush: true);
        final destinationDirectory =
            await Directory(p.join(sandbox.path, 'Documents')).create();
        final destination = File(
          p.join(destinationDirectory.path, 'MyBackup.travelmate-backup'),
        );
        const access = SecureManagedFileAccess();
        final validated = await access.identifyFileForCommit(source);
        final progress = <int>[];

        final result = await access.exportValidatedFileExclusive(
          source: source,
          destination: destination,
          validatedSource: validated,
          onProgress: progress.add,
        );

        expect(result.destination.path, destination.path);
        expect(result.writtenBytes, bytes.length);
        expect(result.identity.sha256Value, sha256.convert(bytes).toString());
        expect(await destination.readAsBytes(), bytes);
        expect(
          destinationDirectory
              .listSync()
              .map((entry) => p.basename(entry.path)),
          ['MyBackup.travelmate-backup'],
        );
        expect(progress, isNotEmpty);
        expect(progress.last, bytes.length);
        for (var index = 1; index < progress.length; index++) {
          expect(progress[index], greaterThanOrEqualTo(progress[index - 1]));
          expect(progress[index], lessThanOrEqualTo(bytes.length));
        }
      },
      skip: !Platform.isMacOS,
    );

    test(
      'sandbox export O_EXCL preserves an existing selected file',
      () async {
        final source = File(p.join(sandbox.path, 'validated.archive'));
        await source.writeAsString('new-backup', flush: true);
        final destination = File(
          p.join(sandbox.path, 'existing.travelmate-backup'),
        );
        await destination.writeAsString('user-existing', flush: true);
        final before = await destination.stat();
        final beforeHash =
            sha256.convert(await destination.readAsBytes()).toString();
        const access = SecureManagedFileAccess();
        final validated = await access.identifyFileForCommit(source);

        await expectLater(
          access.exportValidatedFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(
            isA<SecureManagedFileException>().having(
              (error) => error.kind,
              'kind',
              SecureFileFailureKind.destinationExists,
            ),
          ),
        );

        final after = await destination.stat();
        expect(after.size, before.size);
        expect(after.modified, before.modified);
        expect(
          sha256.convert(await destination.readAsBytes()).toString(),
          beforeHash,
        );
      },
      skip: !Platform.isMacOS,
    );

    for (final failure in ['write', 'fsync', 'digest', 'size', 'cancel']) {
      test(
        'sandbox export $failure failure removes only its exact new leaf',
        () async {
          final source = File(p.join(sandbox.path, '$failure.archive'));
          final bytes = List<int>.generate(
            SecureManagedFileAccess.bufferSize + 31,
            (index) => index % 241,
          );
          await source.writeAsBytes(bytes, flush: true);
          final destinationDirectory =
              await Directory(p.join(sandbox.path, '$failure-output')).create();
          final sentinel =
              File(p.join(destinationDirectory.path, 'sentinel.keep'))
                ..writeAsStringSync('do-not-touch', flush: true);
          final destination = File(
            p.join(destinationDirectory.path, '$failure.travelmate-backup'),
          );
          final hooks = SecureFileSyscallTestHooks();
          var cancel = false;
          switch (failure) {
            case 'write':
              hooks.failDestinationWriteAfterBytes =
                  SecureManagedFileAccess.bufferSize;
              break;
            case 'fsync':
              hooks.fsyncErrno = 5;
              break;
            case 'digest':
              hooks.beforeDestinationVerification = (file) {
                file.writeAsBytesSync(
                  List<int>.filled(bytes.length, 7),
                  flush: true,
                );
              };
              break;
            case 'size':
              hooks.beforeDestinationVerification = (file) {
                file.writeAsBytesSync(bytes.take(17).toList(), flush: true);
              };
              break;
            case 'cancel':
              break;
          }
          final access = SecureManagedFileAccess(testHooks: hooks);
          final validated = await access.identifyFileForCommit(source);

          await expectLater(
            access.exportValidatedFileExclusive(
              source: source,
              destination: destination,
              validatedSource: validated,
              onProgress: (_) {
                if (failure == 'cancel') cancel = true;
              },
              cancellationCheck: () {
                if (cancel) throw StateError('cancelled at a safe point');
              },
            ),
            throwsA(isA<Object>()),
          );

          expect(await destination.exists(), isFalse);
          expect(await sentinel.readAsString(), 'do-not-touch');
          expect(
            destinationDirectory
                .listSync()
                .map((entry) => p.basename(entry.path)),
            ['sentinel.keep'],
          );
          expect(hooks.openDescriptors, isEmpty);
        },
        skip: !Platform.isMacOS,
      );
    }

    test(
      'sandbox export never deletes a replacement symlink or its target',
      () async {
        final source = File(p.join(sandbox.path, 'symlink-export.archive'));
        await source.writeAsString('validated-backup', flush: true);
        final sentinel = File(p.join(sandbox.path, 'external.keep'))
          ..writeAsStringSync('external-unchanged', flush: true);
        final destination = File(
          p.join(sandbox.path, 'symlink-export.travelmate-backup'),
        );
        final hooks = SecureFileSyscallTestHooks()
          ..beforeDestinationVerification = (file) {
            file.deleteSync();
            Link(file.path).createSync(sentinel.path);
          };
        final access = SecureManagedFileAccess(testHooks: hooks);
        final validated = await access.identifyFileForCommit(source);

        await expectLater(
          access.exportValidatedFileExclusive(
            source: source,
            destination: destination,
            validatedSource: validated,
          ),
          throwsA(
            isA<SecureManagedFileException>().having(
              (error) => error.kind,
              'kind',
              SecureFileFailureKind.destinationCleanup,
            ),
          ),
        );

        expect(
          await FileSystemEntity.type(destination.path, followLinks: false),
          FileSystemEntityType.link,
        );
        expect(await sentinel.readAsString(), 'external-unchanged');
        expect(hooks.openDescriptors, isEmpty);
      },
      skip: !Platform.isMacOS,
    );
  });
}
