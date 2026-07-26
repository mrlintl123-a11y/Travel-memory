import 'dart:typed_data';

import 'package:hive_flutter/hive_flutter.dart';

import '../constants/storage_keys.dart';
import 'backup_reader.dart';
import 'business_write_coordinator.dart';
import 'managed_operation_lease_registry.dart';
import 'restore_integrity_checker.dart';

class CompositeBusinessWriteCriticalException implements Exception {
  const CompositeBusinessWriteCriticalException({
    required this.operationError,
    required this.compensationErrors,
    this.integrityError,
  });

  final Object operationError;
  final List<Object> compensationErrors;
  final Object? integrityError;

  @override
  String toString() => 'CRITICAL composite consistency failure. '
      'Operation: $operationError; compensation: $compensationErrors; '
      'integrity: $integrityError';
}

/// 本地数据库服务 - 基于 Hive
/// 统一管理所有 Box 的打开/关闭
class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  bool _initialized = false;
  final BusinessWriteCoordinator businessWrites = BusinessWriteCoordinator();
  final ManagedOperationLeaseRegistry managedOperations =
      ManagedOperationLeaseRegistry.process;

  Future<T> runBusinessWrite<T>(Future<T> Function() operation) =>
      businessWrites.run(operation);

  /// Runs a relationship-changing business operation in one coordinator
  /// scope. Hive has no multi-box transaction, so a deep snapshot of the
  /// three relationship boxes is restored if any later step fails.
  Future<T> runCompositeBusinessWrite<T>(
    Future<T> Function() operation, {
    Future<void> Function()? beforeHiveCompensation,
    Future<void> Function()? compensationFailureInjectorForTesting,
  }) {
    return businessWrites.runComposite(() async {
      final snapshot = _captureRelationshipSnapshot();
      try {
        return await operation();
      } catch (error, stackTrace) {
        final resourceCompensationErrors = <Object>[];
        try {
          await beforeHiveCompensation?.call();
        } catch (compensationError) {
          resourceCompensationErrors.add(compensationError);
        }
        final compensationErrors = await _restoreRelationshipSnapshot(
          snapshot,
        );
        compensationErrors.insertAll(0, resourceCompensationErrors);
        try {
          await compensationFailureInjectorForTesting?.call();
        } catch (compensationError) {
          compensationErrors.add(compensationError);
        }
        Object? integrityError;
        try {
          _validateCompensatedRelationships();
        } catch (validationError) {
          integrityError = validationError;
        }
        if (compensationErrors.isNotEmpty || integrityError != null) {
          Error.throwWithStackTrace(
            CompositeBusinessWriteCriticalException(
              operationError: error,
              compensationErrors: List.unmodifiable(compensationErrors),
              integrityError: integrityError,
            ),
            stackTrace,
          );
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
    });
  }

  Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
      Hive.openBox<dynamic>(StorageKeys.boxGuides),
      Hive.openBox<dynamic>(StorageKeys.boxSettings),
      Hive.openBox<dynamic>(StorageKeys.boxAuth),
      Hive.openBox<dynamic>(StorageKeys.boxAdmin),
      Hive.openBox<dynamic>(StorageKeys.boxMetadata),
    ]);
    _initialized = true;
  }

  Box<dynamic> get trips => Hive.box<dynamic>(StorageKeys.boxTrips);
  Box<dynamic> get footprints => Hive.box<dynamic>(StorageKeys.boxFootprints);
  Box<dynamic> get photos => Hive.box<dynamic>(StorageKeys.boxPhotos);
  Box<dynamic> get guides => Hive.box<dynamic>(StorageKeys.boxGuides);
  Box<dynamic> get settings => Hive.box<dynamic>(StorageKeys.boxSettings);
  Box<dynamic> get auth => Hive.box<dynamic>(StorageKeys.boxAuth);
  Box<dynamic> get admin => Hive.box<dynamic>(StorageKeys.boxAdmin);
  Box<dynamic> get metadata => Hive.box<dynamic>(StorageKeys.boxMetadata);

  Map<Box<dynamic>, Map<dynamic, dynamic>> _captureRelationshipSnapshot() {
    return {
      for (final box in [trips, footprints, photos])
        box: {
          for (final key in box.keys)
            _cloneHiveValue(key): _cloneHiveValue(box.get(key)),
        },
    };
  }

  Future<List<Object>> _restoreRelationshipSnapshot(
    Map<Box<dynamic>, Map<dynamic, dynamic>> snapshot,
  ) async {
    final errors = <Object>[];
    for (final entry in snapshot.entries) {
      try {
        await entry.key.clear();
        await entry.key.putAll({
          for (final item in entry.value.entries)
            _cloneHiveValue(item.key): _cloneHiveValue(item.value),
        });
      } catch (error) {
        errors.add(error);
      }
    }
    return errors;
  }

  void _validateCompensatedRelationships() {
    const RestoreIntegrityChecker().validatePayload({
      StorageKeys.boxTrips: _entriesFor(trips),
      StorageKeys.boxFootprints: _entriesFor(footprints),
      StorageKeys.boxPhotos: _entriesFor(photos),
      StorageKeys.boxGuides: Hive.isBoxOpen(StorageKeys.boxGuides)
          ? _entriesFor(guides)
          : const [],
      StorageKeys.boxSettings: Hive.isBoxOpen(StorageKeys.boxSettings)
          ? _entriesFor(settings)
          : const [],
      StorageKeys.boxMetadata: Hive.isBoxOpen(StorageKeys.boxMetadata)
          ? _entriesFor(metadata)
          : const [],
    });
  }

  List<BackupEntry> _entriesFor(Box<dynamic> box) => [
        for (final key in box.keys)
          BackupEntry(
            key: _cloneHiveValue(key),
            value: _cloneHiveValue(box.get(key)),
          ),
      ];

  dynamic _cloneHiveValue(dynamic value) {
    if (value is Uint8List) return Uint8List.fromList(value);
    if (value is List) return value.map(_cloneHiveValue).toList();
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(
          _cloneHiveValue(key),
          _cloneHiveValue(item),
        ),
      );
    }
    return value;
  }

  Future<void> close() async {
    await Hive.close();
    _initialized = false;
  }
}
