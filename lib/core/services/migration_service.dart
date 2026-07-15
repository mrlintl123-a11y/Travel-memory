import 'package:hive/hive.dart';

import '../constants/storage_keys.dart';

typedef MigrationAction = Future<void> Function();

enum MigrationStatus {
  notStarted('notStarted'),
  inProgress('inProgress'),
  completed('completed'),
  failed('failed');

  const MigrationStatus(this.storedValue);

  final String storedValue;
}

/// A single, forward-only schema transition.
///
/// Actions must be idempotent because the app can stop after an action has
/// completed but before its target version has been persisted.
class SchemaMigration {
  const SchemaMigration({
    required this.id,
    required this.fromVersion,
    required this.toVersion,
    required this.action,
  }) : assert(toVersion > fromVersion);

  final String id;
  final int fromVersion;
  final int toVersion;
  final MigrationAction action;
}

class MigrationResult {
  const MigrationResult._({
    required this.isSuccess,
    required this.fromVersion,
    required this.schemaVersion,
    required this.didMigrate,
    this.errorDescription,
    this.failureStatusPersisted = true,
  });

  factory MigrationResult.success({
    required int fromVersion,
    required int schemaVersion,
    required bool didMigrate,
  }) {
    return MigrationResult._(
      isSuccess: true,
      fromVersion: fromVersion,
      schemaVersion: schemaVersion,
      didMigrate: didMigrate,
    );
  }

  factory MigrationResult.failure({
    required int? fromVersion,
    required int? schemaVersion,
    required Object error,
    bool failureStatusPersisted = true,
  }) {
    return MigrationResult._(
      isSuccess: false,
      fromVersion: fromVersion,
      schemaVersion: schemaVersion,
      didMigrate: false,
      errorDescription: error.toString(),
      failureStatusPersisted: failureStatusPersisted,
    );
  }

  final bool isSuccess;
  final int? fromVersion;
  final int? schemaVersion;
  final bool didMigrate;
  final String? errorDescription;

  /// False only when the metadata box itself could not record the failure.
  final bool failureStatusPersisted;
}

class DataSchemaVersionException implements Exception {
  const DataSchemaVersionException(this.message);

  final String message;

  @override
  String toString() => 'DataSchemaVersionException: $message';
}

/// Owns ordered, resumable upgrades of Travel Mate's local Hive data.
class MigrationService {
  MigrationService({
    required Box<dynamic> metadataBox,
    List<SchemaMigration>? migrations,
    DateTime Function()? clock,
  })  : _metadataBox = metadataBox,
        _migrations = List<SchemaMigration>.unmodifiable(
          migrations ?? _defaultMigrations,
        ),
        _clock = clock ?? DateTime.now;

  static const int currentDataSchemaVersion = 1;
  static const int currentBackupFormatVersion = 1;

  static final List<SchemaMigration> _defaultMigrations = [
    const SchemaMigration(
      id: 'schema-0-to-1',
      fromVersion: 0,
      toVersion: 1,
      action: _establishSchemaFoundation,
    ),
  ];

  final Box<dynamic> _metadataBox;
  final List<SchemaMigration> _migrations;
  final DateTime Function() _clock;

  Future<MigrationResult> migrate() async {
    final startedAt = _clock().toUtc();
    int? initialVersion;
    int? lastCompletedVersion;
    Object? rawVersion;

    try {
      rawVersion = _metadataBox.get(StorageKeys.metadataDataSchemaVersion);
      initialVersion = _readSchemaVersion(rawVersion);
      lastCompletedVersion = initialVersion;

      if (initialVersion == currentDataSchemaVersion) {
        await _completeInterruptedMetadataIfNeeded(
          schemaVersion: initialVersion,
          completedAt: startedAt,
        );
        return MigrationResult.success(
          fromVersion: initialVersion,
          schemaVersion: initialVersion,
          didMigrate: false,
        );
      }

      final orderedMigrations = _orderedMigrations();
      final migrationStartValues = <String, dynamic>{
        StorageKeys.metadataDataSchemaVersion: initialVersion,
        StorageKeys.metadataMigrationStatus:
            MigrationStatus.inProgress.storedValue,
        StorageKeys.metadataLastMigration: _migrationRecord(
          fromVersion: initialVersion,
          lastCompletedVersion: initialVersion,
          status: MigrationStatus.inProgress,
          startedAt: startedAt,
        ),
      };
      if (!_metadataBox.containsKey(
        StorageKeys.metadataBackupFormatVersion,
      )) {
        migrationStartValues[StorageKeys.metadataBackupFormatVersion] =
            currentBackupFormatVersion;
      }
      await _metadataBox.putAll(migrationStartValues);

      while (lastCompletedVersion! < currentDataSchemaVersion) {
        final migration = _migrationFrom(
          lastCompletedVersion,
          orderedMigrations,
        );
        await migration.action();

        // Persist the new version only after the step itself has succeeded.
        await _metadataBox.put(
          StorageKeys.metadataDataSchemaVersion,
          migration.toVersion,
        );
        lastCompletedVersion = migration.toVersion;
      }

      final completedAt = _clock().toUtc();
      final completionValues = <String, dynamic>{
        StorageKeys.metadataMigrationStatus:
            MigrationStatus.completed.storedValue,
        StorageKeys.metadataLastMigration: _migrationRecord(
          fromVersion: initialVersion,
          lastCompletedVersion: lastCompletedVersion,
          status: MigrationStatus.completed,
          startedAt: startedAt,
          completedAt: completedAt,
        ),
      };
      if (!_metadataBox.containsKey(StorageKeys.metadataBackupFormatVersion)) {
        completionValues[StorageKeys.metadataBackupFormatVersion] =
            currentBackupFormatVersion;
      }
      await _metadataBox.putAll(completionValues);

      return MigrationResult.success(
        fromVersion: initialVersion,
        schemaVersion: lastCompletedVersion,
        didMigrate: true,
      );
    } catch (error) {
      final failurePersisted = await _recordFailure(
        fromVersion: initialVersion,
        lastCompletedVersion: lastCompletedVersion,
        rawVersion: rawVersion,
        startedAt: startedAt,
        error: error,
      );
      return MigrationResult.failure(
        fromVersion: initialVersion,
        schemaVersion: lastCompletedVersion,
        error: error,
        failureStatusPersisted: failurePersisted,
      );
    }
  }

  int _readSchemaVersion(Object? value) {
    if (value == null) return 0;
    if (value is! int) {
      throw DataSchemaVersionException(
        'Expected an integer schema version, got ${value.runtimeType}.',
      );
    }
    if (value < 0) {
      throw DataSchemaVersionException(
        'Schema version cannot be negative: $value.',
      );
    }
    if (value > currentDataSchemaVersion) {
      throw DataSchemaVersionException(
        'Schema version $value is newer than supported version '
        '$currentDataSchemaVersion.',
      );
    }
    return value;
  }

  List<SchemaMigration> _orderedMigrations() {
    final ordered = [..._migrations]
      ..sort((a, b) => a.fromVersion.compareTo(b.fromVersion));
    final seenVersions = <int>{};
    for (final migration in ordered) {
      if (migration.toVersion <= migration.fromVersion) {
        throw DataSchemaVersionException(
          'Migration ${migration.id} is not forward-only.',
        );
      }
      if (!seenVersions.add(migration.fromVersion)) {
        throw DataSchemaVersionException(
          'Multiple migrations start at schema ${migration.fromVersion}.',
        );
      }
    }
    return ordered;
  }

  SchemaMigration _migrationFrom(
    int version,
    List<SchemaMigration> migrations,
  ) {
    for (final migration in migrations) {
      if (migration.fromVersion == version &&
          migration.toVersion <= currentDataSchemaVersion) {
        return migration;
      }
    }
    throw DataSchemaVersionException(
      'No migration path from schema $version to '
      '$currentDataSchemaVersion.',
    );
  }

  Future<void> _completeInterruptedMetadataIfNeeded({
    required int schemaVersion,
    required DateTime completedAt,
  }) async {
    final updates = <String, dynamic>{};
    if (!_metadataBox.containsKey(StorageKeys.metadataBackupFormatVersion)) {
      updates[StorageKeys.metadataBackupFormatVersion] =
          currentBackupFormatVersion;
    }

    final storedStatus = _metadataBox.get(StorageKeys.metadataMigrationStatus);
    final hasLastMigration = _metadataBox.containsKey(
      StorageKeys.metadataLastMigration,
    );
    if (storedStatus != MigrationStatus.completed.storedValue ||
        !hasLastMigration) {
      updates[StorageKeys.metadataMigrationStatus] =
          MigrationStatus.completed.storedValue;
      updates[StorageKeys.metadataLastMigration] = _migrationRecord(
        fromVersion: schemaVersion,
        lastCompletedVersion: schemaVersion,
        status: MigrationStatus.completed,
        startedAt: completedAt,
        completedAt: completedAt,
        recoveredInterruptedMetadata: true,
      );
    }

    if (updates.isNotEmpty) await _metadataBox.putAll(updates);
  }

  Future<bool> _recordFailure({
    required int? fromVersion,
    required int? lastCompletedVersion,
    required Object? rawVersion,
    required DateTime startedAt,
    required Object error,
  }) async {
    try {
      await _metadataBox.putAll({
        StorageKeys.metadataMigrationStatus: MigrationStatus.failed.storedValue,
        StorageKeys.metadataLastMigration: _migrationRecord(
          fromVersion: fromVersion,
          lastCompletedVersion: lastCompletedVersion,
          status: MigrationStatus.failed,
          startedAt: startedAt,
          completedAt: _clock().toUtc(),
          error: error.toString(),
          rawVersion: fromVersion == null ? rawVersion?.toString() : null,
        ),
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _migrationRecord({
    required int? fromVersion,
    required int? lastCompletedVersion,
    required MigrationStatus status,
    required DateTime startedAt,
    DateTime? completedAt,
    String? error,
    String? rawVersion,
    bool recoveredInterruptedMetadata = false,
  }) {
    return {
      'fromVersion': fromVersion,
      'targetVersion': currentDataSchemaVersion,
      'lastCompletedVersion': lastCompletedVersion,
      'status': status.storedValue,
      'startedAt': startedAt.toIso8601String(),
      'completedAt': completedAt?.toIso8601String(),
      if (error != null) 'error': error,
      if (rawVersion != null) 'rawVersion': rawVersion,
      if (recoveredInterruptedMetadata) 'recoveredInterruptedMetadata': true,
    };
  }

  /// Schema 0 is the unversioned v0.3 layout. Its business records already
  /// match Schema 1, so the transition intentionally changes metadata only.
  static Future<void> _establishSchemaFoundation() async {}
}
