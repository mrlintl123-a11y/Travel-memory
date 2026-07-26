import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/local_image_import_service.dart';
import 'package:travel_mate/core/services/private_photo_import_service.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/features/photo/presentation/pages/photo_metadata_review_page.dart';

void main() {
  late Directory root;
  late List<LocalImageImportCandidate> candidates;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('critical-import-ui-');
    candidates = [];
    for (var index = 0; index < 2; index++) {
      final file = File(p.join(root.path, 'photo-$index.jpg'));
      await file.writeAsBytes([index + 1]);
      candidates.add(
        LocalImageImportCandidate(
          path: file.path,
          fileName: p.basename(file.path),
          source: PhotoSource.localFile,
          status: PhotoMetadataStatus.missingGps,
          reason: '缺少 GPS',
        ),
      );
    }
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('critical Hive compensation failure stops the batch and shows UI',
      (tester) async {
    final critical = PrivatePhotoImportException(
      'critical',
      businessError: StateError('business failed'),
      hiveCompensationError: CompositeBusinessWriteCriticalException(
        operationError: StateError('business failed'),
        compensationErrors: [StateError('Hive restore failed')],
      ),
      residualPath: p.join(root.path, 'managed-residual.jpg'),
    );
    final service = _ScriptedImportService([critical]);
    await _pumpReview(tester, service, candidates);

    _invokeImportAction(tester);
    await _waitForIo(tester);
    await _pumpFrames(tester);

    expect(service.startedFiles, ['photo-0.jpg']);
    expect(find.text('导入已停止：数据一致性需要检查'), findsOneWidget);
    expect(find.textContaining('请停止继续导入'), findsOneWidget);
    expect(find.textContaining('managed-residual.jpg'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester
        .tap(find.byKey(const ValueKey('photo-import-critical-diagnostics')));
    await _pumpFrames(tester);
    expect(find.textContaining('Hive 补偿错误'), findsOneWidget);
    await tester.tap(find.text('关闭').last);
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('photo-import-critical-close')));
    await _pumpFrames(tester);
    final action = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '导入(2)'),
    );
    expect(action.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ordinary recoverable photo failures continue the batch',
      (tester) async {
    const recoverable = PrivatePhotoImportException(
      'recoverable',
      businessError: FileSystemException('copy failed'),
    );
    final service = _ScriptedImportService([recoverable, recoverable]);
    await _pumpReview(tester, service, candidates);

    _invokeImportAction(tester);
    await _waitForIo(tester);
    await _pumpFrames(tester);

    expect(service.startedFiles, ['photo-0.jpg', 'photo-1.jpg']);
    expect(find.text('照片导入完成'), findsOneWidget);
    expect(find.text('导入已停止：数据一致性需要检查'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var index = 0; index < 8; index++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _invokeImportAction(WidgetTester tester) {
  final action = tester.widget<TextButton>(
    find.widgetWithText(TextButton, '导入(2)'),
  );
  expect(action.onPressed, isNotNull);
  action.onPressed!();
}

Future<void> _waitForIo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
}

Future<void> _pumpReview(
  WidgetTester tester,
  PrivatePhotoImportService service,
  List<LocalImageImportCandidate> candidates,
) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [privatePhotoImportServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        home: PhotoMetadataReviewPage(
          candidates: candidates,
          localImportService: const _AlwaysReadableLocalImportService(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _ScriptedImportService extends PrivatePhotoImportService {
  _ScriptedImportService(this.failures);

  final List<PrivatePhotoImportException> failures;
  final List<String> startedFiles = [];

  @override
  Future<PrivatePhotoImportResult> importFile({
    required File source,
    required String preferredFileName,
    required PhotoRepository photoRepository,
    required PrivatePhotoDuplicateQuery duplicateQuery,
    required Photo Function(PrivatePhotoImportFacts facts) buildPhoto,
  }) async {
    startedFiles.add(preferredFileName);
    final index = startedFiles.length - 1;
    if (index < failures.length) throw failures[index];
    throw StateError('Unexpected scripted import call.');
  }
}

class _AlwaysReadableLocalImportService extends LocalImageImportService {
  const _AlwaysReadableLocalImportService();

  @override
  Future<bool> isReadableFile(String path) async => true;
}
