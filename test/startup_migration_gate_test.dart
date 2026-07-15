import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/app/migration_failure_app.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/core/services/startup_migration_gate.dart';

void main() {
  test(
    'metadata initialization failure keeps the startup gate closed',
    () async {
      final result = await StartupMigrationGate(
        openMetadataBox: () async => throw StateError('metadata unavailable'),
      ).ensureReady();

      expect(result.isSuccess, isFalse);
      expect(result.failureStatusPersisted, isFalse);
      expect(result.errorDescription, contains('metadata unavailable'));
    },
  );

  testWidgets('migration failure page explains that normal flow is paused', (
    tester,
  ) async {
    final result = MigrationResult.failure(
      fromVersion: 0,
      schemaVersion: 0,
      error: StateError('injected migration failure'),
    );

    await tester.pumpWidget(MigrationFailureApp(result: result));

    expect(find.text('数据升级未完成'), findsOneWidget);
    expect(find.textContaining('应用已暂停进入正常功能'), findsOneWidget);
    expect(find.textContaining('injected migration failure'), findsOneWidget);
    expect(find.byIcon(Icons.storage_rounded), findsOneWidget);
  });
}
