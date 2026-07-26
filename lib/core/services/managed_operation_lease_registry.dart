import 'package:path/path.dart' as p;

enum ManagedOperationType {
  backupOperation,
  photoDeleteQuarantine,
  restoreOperation,
}

class ManagedOperationLeaseSnapshot {
  const ManagedOperationLeaseSnapshot({
    required this.type,
    required this.operationId,
    required this.managedRoot,
    required this.managedPath,
  });

  final ManagedOperationType type;
  final String operationId;
  final String managedRoot;
  final String managedPath;
}

class ManagedOperationLease {
  ManagedOperationLease._(
    this._registry,
    this._generation,
    this.type,
    this.operationId,
    this.managedRoot,
    this.managedPath,
  );

  final ManagedOperationLeaseRegistry _registry;
  final int _generation;
  final ManagedOperationType type;
  final String operationId;
  final String managedRoot;
  final String managedPath;
  bool _active = true;

  bool get isActive => _active && _registry._owns(this);

  bool release() => _registry._release(this);
}

/// Process-wide ownership registry for app-managed filesystem operations.
class ManagedOperationLeaseRegistry {
  ManagedOperationLeaseRegistry();

  static final ManagedOperationLeaseRegistry process =
      ManagedOperationLeaseRegistry();

  final Map<int, ManagedOperationLease> _active = {};
  int _nextGeneration = 0;

  ManagedOperationLease acquire({
    required ManagedOperationType type,
    required String operationId,
    required String managedRoot,
    required String managedPath,
  }) {
    final id = validateOperationId(operationId);
    final normalizedRoot = _validateManagedRoot(type, managedRoot);
    final normalizedPath = _validateOperationPath(
      operationId: id,
      managedRoot: normalizedRoot,
      managedPath: managedPath,
    );
    if (_active.values.any(
      (lease) =>
          lease._active &&
          (lease.managedPath == normalizedPath ||
              lease.type == type && lease.operationId == id),
    )) {
      throw StateError('Managed operation is already active: $normalizedPath');
    }
    final lease = ManagedOperationLease._(
      this,
      ++_nextGeneration,
      type,
      id,
      normalizedRoot,
      normalizedPath,
    );
    _active[lease._generation] = lease;
    return lease;
  }

  bool isActive({
    required ManagedOperationType type,
    String? operationId,
    String? managedRoot,
    String? managedPath,
  }) {
    final normalizedRoot =
        managedRoot == null ? null : p.normalize(managedRoot);
    final normalizedPath =
        managedPath == null ? null : p.normalize(managedPath);
    return _active.values.any(
      (lease) =>
          lease._active &&
          lease.type == type &&
          (operationId == null || lease.operationId == operationId) &&
          (normalizedRoot == null || lease.managedRoot == normalizedRoot) &&
          (normalizedPath == null || lease.managedPath == normalizedPath),
    );
  }

  List<ManagedOperationLeaseSnapshot> snapshotActiveOperations() =>
      List.unmodifiable(
        _active.values.where((lease) => lease._active).map(
              (lease) => ManagedOperationLeaseSnapshot(
                type: lease.type,
                operationId: lease.operationId,
                managedRoot: lease.managedRoot,
                managedPath: lease.managedPath,
              ),
            ),
      );

  bool _owns(ManagedOperationLease lease) =>
      identical(lease._registry, this) &&
      identical(_active[lease._generation], lease);

  bool _release(ManagedOperationLease lease) {
    if (!lease._active || !_owns(lease)) return false;
    lease._active = false;
    _active.remove(lease._generation);
    return true;
  }

  static String validateOperationId(String operationId) {
    if (operationId != operationId.trim() ||
        operationId.isEmpty ||
        operationId == '.' ||
        operationId == '..' ||
        operationId.contains('/') ||
        operationId.contains(r'\') ||
        p.isAbsolute(operationId) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(operationId)) {
      throw ArgumentError.value(
        operationId,
        'operationId',
        'must be a safe single-level ASCII operation basename',
      );
    }
    return operationId;
  }

  static String _validateManagedRoot(
    ManagedOperationType type,
    String managedRoot,
  ) {
    if (managedRoot != managedRoot.trim() || managedRoot.isEmpty) {
      throw ArgumentError.value(
        managedRoot,
        'managedRoot',
        'must be a non-empty absolute managed root',
      );
    }
    final normalized = p.normalize(managedRoot);
    if (!p.isAbsolute(normalized) ||
        p.basename(normalized) != type.managedRootBaseName) {
      throw ArgumentError.value(
        managedRoot,
        'managedRoot',
        'does not match ${type.managedRootBaseName}',
      );
    }
    return normalized;
  }

  static String _validateOperationPath({
    required String operationId,
    required String managedRoot,
    required String managedPath,
  }) {
    if (managedPath != managedPath.trim() || managedPath.isEmpty) {
      throw ArgumentError.value(
        managedPath,
        'managedPath',
        'must be a non-empty absolute operation path',
      );
    }
    final normalized = p.normalize(managedPath);
    final expected = p.join(managedRoot, operationId);
    if (!p.isAbsolute(normalized) ||
        normalized != expected ||
        p.dirname(normalized) != managedRoot ||
        p.basename(normalized) != operationId) {
      throw ArgumentError.value(
        managedPath,
        'managedPath',
        'must be the operation ID directly below the managed root',
      );
    }
    return normalized;
  }
}

extension on ManagedOperationType {
  String get managedRootBaseName => switch (this) {
        ManagedOperationType.backupOperation => 'backup_operations',
        ManagedOperationType.photoDeleteQuarantine => 'photo_delete_quarantine',
        ManagedOperationType.restoreOperation => 'restore_operations',
      };
}
