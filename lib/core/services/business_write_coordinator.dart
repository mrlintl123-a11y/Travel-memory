import 'dart:async';

class BusinessWritesSuspendedException implements Exception {
  const BusinessWritesSuspendedException();

  @override
  String toString() =>
      'BusinessWritesSuspendedException: restore is replacing local data.';
}

/// Lets restore wait for repository writes already in flight and prevents new
/// business mutations from entering the restore transaction window.
class BusinessWriteCoordinator {
  int _activeWrites = 0;
  bool _suspended = false;
  Completer<void>? _drained;

  bool get isSuspended => _suspended;

  Future<T> run<T>(Future<T> Function() operation) async {
    if (_suspended) throw const BusinessWritesSuspendedException();
    _activeWrites++;
    try {
      return await operation();
    } finally {
      _activeWrites--;
      if (_activeWrites == 0) {
        _drained?.complete();
        _drained = null;
      }
    }
  }

  Future<BusinessWriteSuspension> suspend() async {
    if (_suspended) {
      throw StateError('Business writes are already suspended.');
    }
    _suspended = true;
    if (_activeWrites > 0) {
      _drained ??= Completer<void>();
      await _drained!.future;
    }
    return BusinessWriteSuspension._(this);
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
