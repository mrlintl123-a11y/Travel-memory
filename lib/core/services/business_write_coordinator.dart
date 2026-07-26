import 'dart:async';
import 'dart:collection';

class BusinessWritesSuspendedException implements Exception {
  const BusinessWritesSuspendedException();

  @override
  String toString() =>
      'BusinessWritesSuspendedException: destructive data work is active.';
}

class BusinessWriteDestructiveOperationException implements Exception {
  const BusinessWriteDestructiveOperationException();

  @override
  String toString() => 'BusinessWriteDestructiveOperationException: cannot '
      'start Backup, Restore, or Reset inside an active business write.';
}

/// An unforgeable, revocable capability stored only in this library's Zone.
class _BusinessWriteScopeToken {
  _BusinessWriteScopeToken(this.coordinator, this.generation);

  final BusinessWriteCoordinator coordinator;
  final int generation;
  bool active = true;

  bool belongsTo(BusinessWriteCoordinator candidate) =>
      active && identical(coordinator, candidate);

  void revoke() => active = false;
}

class _QueuedCompositeWrite<T> {
  _QueuedCompositeWrite(this.operation);

  final Future<T> Function() operation;
  final Completer<T> completer = Completer<T>();
}

/// Coordinates business mutations with destructive Backup/Restore/Reset work.
///
/// Ordinary top-level writes may run concurrently. Relationship-changing
/// composite writes are admitted into a FIFO single-writer queue. Nested calls
/// reuse only a currently-active, coordinator-owned Zone capability.
class BusinessWriteCoordinator {
  static final Object _scopeTokenZoneKey = Object();

  final Queue<_QueuedCompositeWrite<dynamic>> _compositeQueue = Queue();
  int _nextGeneration = 0;
  int _activeWrites = 0;
  bool _compositeRunning = false;
  bool _suspended = false;
  Completer<void>? _drained;

  bool get isSuspended => _suspended;
  bool get hasActiveWrite => _activeWrites > 0;
  bool get hasQueuedCompositeWrite => _compositeQueue.isNotEmpty;

  bool get isInActiveWriteScope => _currentToken?.belongsTo(this) ?? false;

  _BusinessWriteScopeToken? get _currentToken {
    final value = Zone.current[_scopeTokenZoneKey];
    return value is _BusinessWriteScopeToken ? value : null;
  }

  Future<T> run<T>(Future<T> Function() operation) async {
    final token = _currentToken;
    if (token != null && token.belongsTo(this)) return operation();
    if (_suspended) throw const BusinessWritesSuspendedException();
    return _runWithNewToken(operation);
  }

  Future<T> runComposite<T>(Future<T> Function() operation) {
    final token = _currentToken;
    if (token != null && token.belongsTo(this)) return operation();
    if (_suspended) {
      return Future<T>.error(const BusinessWritesSuspendedException());
    }

    final queued = _QueuedCompositeWrite<T>(operation);
    _compositeQueue.add(queued);
    _startNextComposite();
    return queued.completer.future;
  }

  Future<T> _runWithNewToken<T>(Future<T> Function() operation) async {
    final token = _BusinessWriteScopeToken(this, ++_nextGeneration);
    _activeWrites++;
    try {
      return await runZoned(
        operation,
        zoneValues: {_scopeTokenZoneKey: token},
      );
    } finally {
      token.revoke();
      _activeWrites--;
      _notifyDrainedIfReady();
    }
  }

  void _startNextComposite() {
    if (_compositeRunning || _compositeQueue.isEmpty) return;
    _compositeRunning = true;
    final queued = _compositeQueue.removeFirst();
    unawaited(_executeComposite(queued));
  }

  Future<void> _executeComposite<T>(_QueuedCompositeWrite<T> queued) async {
    try {
      queued.completer.complete(await _runWithNewToken(queued.operation));
    } catch (error, stackTrace) {
      queued.completer.completeError(error, stackTrace);
    } finally {
      _compositeRunning = false;
      if (_compositeQueue.isNotEmpty) {
        _startNextComposite();
      } else {
        _notifyDrainedIfReady();
      }
    }
  }

  Future<BusinessWriteSuspension> suspend() async {
    final token = _currentToken;
    if (token != null && token.belongsTo(this)) {
      throw const BusinessWriteDestructiveOperationException();
    }
    if (_suspended) {
      throw StateError('Business writes are already suspended.');
    }
    _suspended = true;
    if (!_isDrained) {
      _drained ??= Completer<void>();
      await _drained!.future;
    }
    return BusinessWriteSuspension._(this);
  }

  bool get _isDrained =>
      _activeWrites == 0 && !_compositeRunning && _compositeQueue.isEmpty;

  void _notifyDrainedIfReady() {
    if (!_isDrained) return;
    final drained = _drained;
    _drained = null;
    if (drained != null && !drained.isCompleted) drained.complete();
  }

  void _resume() {
    if (!_suspended) return;
    _suspended = false;
  }
}

class BusinessWriteSuspension {
  BusinessWriteSuspension._(this._coordinator);

  final BusinessWriteCoordinator _coordinator;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _coordinator._resume();
  }
}
