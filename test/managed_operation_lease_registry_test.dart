import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/services/managed_operation_lease_registry.dart';

void main() {
  late Directory sandbox;
  late String backupRoot;
  late String quarantineRoot;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('managed_operation_lease_');
    backupRoot = p.join(sandbox.path, 'backup_operations');
    quarantineRoot = p.join(sandbox.path, 'photo_delete_quarantine');
  });

  tearDown(() async {
    if (await sandbox.exists()) await sandbox.delete(recursive: true);
  });

  test('lease binds type, root, path and stale release cannot affect reuse',
      () {
    final registry = ManagedOperationLeaseRegistry();
    final path = p.join(backupRoot, 'same-id');
    final first = registry.acquire(
      type: ManagedOperationType.backupOperation,
      operationId: 'same-id',
      managedRoot: backupRoot,
      managedPath: path,
    );
    expect(first.isActive, isTrue);
    expect(first.managedRoot, backupRoot);
    expect(first.managedPath, path);
    expect(first.release(), isTrue);
    expect(first.release(), isFalse);

    final replacement = registry.acquire(
      type: ManagedOperationType.backupOperation,
      operationId: 'same-id',
      managedRoot: backupRoot,
      managedPath: path,
    );
    expect(first.release(), isFalse);
    expect(replacement.isActive, isTrue);
    expect(registry.snapshotActiveOperations(), hasLength(1));
    expect(replacement.release(), isTrue);
    expect(registry.snapshotActiveOperations(), isEmpty);
  });

  test('unsafe operation IDs are rejected before any directory is created',
      () async {
    final registry = ManagedOperationLeaseRegistry();
    final sentinel = File(p.join(sandbox.path, 'outside-sentinel'))
      ..writeAsStringSync('do-not-touch');
    for (final id in <String>[
      '',
      '   ',
      '.',
      '..',
      '../outside',
      '/absolute',
      'a/b',
      r'a\b',
      '%2F',
      '操作',
    ]) {
      expect(
        () => registry.acquire(
          type: ManagedOperationType.backupOperation,
          operationId: id,
          managedRoot: backupRoot,
          managedPath: p.join(backupRoot, id),
        ),
        throwsArgumentError,
        reason: id,
      );
    }
    expect(await Directory(backupRoot).exists(), isFalse);
    expect(await sentinel.readAsString(), 'do-not-touch');
  });

  test('wrong type, root, and operation path are rejected', () {
    final registry = ManagedOperationLeaseRegistry();
    expect(
      () => registry.acquire(
        type: ManagedOperationType.photoDeleteQuarantine,
        operationId: 'operation',
        managedRoot: backupRoot,
        managedPath: p.join(backupRoot, 'operation'),
      ),
      throwsArgumentError,
    );
    expect(
      () => registry.acquire(
        type: ManagedOperationType.backupOperation,
        operationId: 'operation',
        managedRoot: backupRoot,
        managedPath: p.join(quarantineRoot, 'operation'),
      ),
      throwsArgumentError,
    );
    expect(
      () => registry.acquire(
        type: ManagedOperationType.backupOperation,
        operationId: 'operation',
        managedRoot: backupRoot,
        managedPath: p.join(backupRoot, 'nested', 'operation'),
      ),
      throwsArgumentError,
    );
  });
}
