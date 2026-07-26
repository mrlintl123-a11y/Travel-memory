import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/backup_export_platform.dart';
import 'package:travel_mate/core/services/backup_manifest.dart';
import 'package:travel_mate/core/services/backup_preview.dart';
import 'package:travel_mate/core/services/backup_service.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/secure_managed_file.dart';
import 'package:travel_mate/data/repositories/auth_repository.dart';
import 'package:travel_mate/features/settings/presentation/pages/settings_page.dart';

void main() {
  late Directory root;

  test('default export support follows descriptor-safe file capability', () {
    const access = SecureManagedFileAccess();
    const platform = DefaultBackupExportPlatform();
    expect(
      platform.isSupported,
      access.capability == SecureLocalFileCapability.macOsDescriptorSafe,
    );
    expect(platform.isSupported, Platform.isMacOS);
  });

  test('unsupported IO capability cannot open a save panel', () async {
    const platform = DefaultBackupExportPlatform(
      secureFiles: _UnsupportedSecureManagedFileAccess(),
    );
    expect(platform.isSupported, isFalse);
    expect(platform.canRevealInFileManager, isFalse);
    expect(
      await platform.chooseDestination(suggestedName: 'blocked'),
      isNull,
    );
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('backup_creation_ui_');
    Hive.init(p.join(root.path, 'hive'));
    for (final name in StorageKeys.managedBoxNames) {
      await Hive.openBox<dynamic>(name);
    }
  });

  tearDown(() async {
    await Hive.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets(
      'Settings shows create, restore, reset order and readonly preview',
      (tester) async {
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(selection: null);
    await _pumpSettings(tester, service: service, platform: platform);

    final create = find.text('创建本地备份');
    final restore = find.text('从本地备份恢复');
    final reset = find.text('清空所有数据');
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();

    expect(create, findsOneWidget);
    expect(restore, findsOneWidget);
    expect(reset, findsOneWidget);
    expect(
      tester.getTopLeft(create).dy,
      lessThan(tester.getTopLeft(restore).dy),
    );
    expect(
      tester.getTopLeft(restore).dy,
      lessThan(tester.getTopLeft(reset).dy),
    );
    expect(find.textContaining('不复制 Finder / Photos 外部原图'), findsOneWidget);

    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(find.text('创建本地备份？'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('11'), findsOneWidget);
    expect(find.text('Footprint'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Photo 记录'), findsOneWidget);
    expect(find.text('13'), findsOneWidget);
    expect(find.text('Guide'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.text('App 私有照片'), findsOneWidget);
    expect(find.text('15 · 2.0 KB'), findsOneWidget);
    expect(find.text('External Photo'), findsOneWidget);
    expect(find.text('16'), findsOneWidget);
    expect(find.text('Schema version'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.textContaining('不会被读取或复制'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(service.previewCalls, 1);
    expect(service.createCalls, 0);
    expect(platform.chooseCalls, 0);
    expect(find.textContaining('未生成任何文件'), findsOneWidget);
    expect(root.listSync().whereType<File>(), isEmpty);
  });

  testWidgets('save panel cancellation is cancellation, not an error',
      (tester) async {
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(selection: null);
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(platform.chooseCalls, 1);
    expect(platform.lastSuggestedName, startsWith('TravelMate_Backup_'));
    expect(
      platform.lastSuggestedName,
      isNot(endsWith(BackupService.fileExtension)),
    );
    expect(service.createCalls, 0);
    expect(find.textContaining('已取消保存'), findsOneWidget);
    expect(find.text('备份创建失败'), findsNothing);
    expect(find.text('正在创建备份…'), findsNothing);
    expect(_tileFor(tester, '创建本地备份').onTap, isNotNull);
    _expectNoBackupArtifacts(root);
    expect(
      DatabaseService.instance.managedOperations.snapshotActiveOperations(),
      isEmpty,
    );
  });

  testWidgets(
      'save panel PlatformException releases loading and allows a retry',
      (tester) async {
    final destination = File(
      p.join(root.path, 'retry.travelmate-backup'),
    );
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(
      selection: null,
      chooseSequence: [
        PlatformException(
          code: 'save-panel-failed',
          message: 'NSSavePanel unavailable',
        ),
        BackupSaveSelection(
          path: destination.path,
          overwriteConfirmed: false,
        ),
      ],
    );
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('无法打开系统保存面板'), findsOneWidget);
    expect(find.text('正在创建备份…'), findsNothing);
    expect(_tileFor(tester, '创建本地备份').onTap, isNotNull);
    expect(service.createCalls, 0);
    _expectNoBackupArtifacts(root);
    expect(
      DatabaseService.instance.managedOperations.snapshotActiveOperations(),
      isEmpty,
    );

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(seconds: 1));

    expect(platform.chooseCalls, 2);
    expect(service.createCalls, 1);
    expect(find.text('备份创建成功'), findsOneWidget);
    expect(destination.existsSync(), isTrue);
    await tester.tap(find.text('完成'));
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('ordinary async save-panel error releases loading state',
      (tester) async {
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(
      selection: null,
      chooseSequence: [StateError('file selector failed asynchronously')],
    );
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('无法打开系统保存面板'), findsOneWidget);
    expect(find.text('正在创建备份…'), findsNothing);
    expect(_tileFor(tester, '创建本地备份').onTap, isNotNull);
    expect(service.createCalls, 0);
    _expectNoBackupArtifacts(root);
    expect(
      DatabaseService.instance.managedOperations.snapshotActiveOperations(),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid save-panel result fails before BackupService starts',
      (tester) async {
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(
      selection: const BackupSaveSelection(
        path: 'relative/invalid.travelmate-backup',
        overwriteConfirmed: false,
      ),
    );
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('无法打开系统保存面板'), findsOneWidget);
    expect(_tileFor(tester, '创建本地备份').onTap, isNotNull);
    expect(service.createCalls, 0);
    _expectNoBackupArtifacts(root);
  });

  testWidgets('duplicate click is blocked while preview is loading',
      (tester) async {
    final previewCompleter = Completer<BackupPreview>();
    final service = _FakeBackupService(
      previewResult: _preview,
      previewCompleter: previewCompleter,
    );
    final platform = _FakeBackupExportPlatform(selection: null);
    await _pumpSettings(tester, service: service, platform: platform);

    final create = find.text('创建本地备份');
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pump();
    await tester.tap(create);
    await tester.pump();

    expect(service.previewCalls, 1);
    expect(_tileFor(tester, '从本地备份恢复').onTap, isNull);
    expect(_tileFor(tester, '清空所有数据').onTap, isNull);

    previewCompleter.complete(_preview);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('creation shows blocking progress and complete success details',
      (tester) async {
    final destination = File(
      p.join(root.path, 'chosen.travelmate-backup'),
    );
    final createCompleter = Completer<void>();
    final service = _FakeBackupService(
      previewResult: _preview,
      createCompleter: createCompleter,
    );
    final platform = _FakeBackupExportPlatform(
      selection: BackupSaveSelection(
        path: destination.path,
        overwriteConfirmed: true,
      ),
      canReveal: true,
    );
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('正在准备一致快照，请勿关闭 App…'), findsOneWidget);
    expect(service.createCalls, 1);
    expect(service.lastOverwriteExisting, isTrue);
    expect(service.lastAppVersion, '0.35.0+4');

    createCompleter.complete();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('备份创建成功'), findsOneWidget);
    expect(find.textContaining('chosen.travelmate-backup'), findsOneWidget);
    expect(find.textContaining(root.path), findsOneWidget);
    expect(find.text('文件大小：4 B'), findsOneWidget);
    expect(
      find.textContaining('Trip 11 · Footprint 12 · Photo 13'),
      findsOneWidget,
    );
    expect(destination.existsSync(), isTrue);

    await tester.tap(find.text('在 Finder 中显示'));
    await tester.pump();
    expect(platform.revealCalls, 1);
    await tester.tap(find.text('完成'));
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('external export shows selected-location byte progress',
      (tester) async {
    final destination = File(
      p.join(root.path, 'streaming.travelmate-backup'),
    );
    final createCompleter = Completer<void>();
    final service = _FakeBackupService(
      previewResult: _preview,
      createCompleter: createCompleter,
      progressBeforeWait: const BackupProgress(
        stage: BackupProgressStage.savingToSelectedLocation,
        processedFiles: 0,
        totalFiles: 1,
        processedBytes: 512,
        totalBytes: 1024,
      ),
    );
    final platform = _FakeBackupExportPlatform(
      selection: BackupSaveSelection(
        path: destination.path,
        overwriteConfirmed: false,
      ),
    );
    await _pumpSettings(tester, service: service, platform: platform);

    await _openBackupPreview(tester);
    await tester.tap(find.text('选择保存位置'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('正在保存到所选位置…'), findsOneWidget);
    expect(find.text('0/1 个文件 · 512 B / 1.0 KB'), findsOneWidget);

    createCompleter.complete();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
  });

  for (final revealCase in <({String name, bool result, Object? error})>[
    (name: 'false', result: false, error: null),
    (name: 'exception', result: false, error: StateError('Finder failed')),
  ]) {
    testWidgets(
        'Finder reveal ${revealCase.name} keeps successful backup dismissible',
        (tester) async {
      final destination = File(
        p.join(root.path, 'finder-${revealCase.name}.travelmate-backup'),
      );
      final platform = _FakeBackupExportPlatform(
        selection: BackupSaveSelection(
          path: destination.path,
          overwriteConfirmed: false,
        ),
        canReveal: true,
        revealResult: revealCase.result,
        revealError: revealCase.error,
      );
      await _pumpSettings(
        tester,
        service: _FakeBackupService(previewResult: _preview),
        platform: platform,
      );

      await _openBackupPreview(tester);
      await tester.tap(find.text('选择保存位置'));
      await tester.pumpAndSettle();
      expect(find.text('备份创建成功'), findsOneWidget);

      await tester.tap(find.text('在 Finder 中显示'));
      await tester.pumpAndSettle();

      expect(platform.revealCalls, 1);
      expect(find.textContaining('无法打开 Finder'), findsOneWidget);
      expect(find.text('备份创建成功'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('备份创建成功'), findsNothing);
      expect(destination.existsSync(), isTrue);
    });
  }

  final failureCases = <({BackupFailureKind kind, String expected})>[
    (
      kind: BackupFailureKind.permissionDenied,
      expected: '没有所选目录的写入权限',
    ),
    (kind: BackupFailureKind.diskFull, expected: '磁盘可用空间不足'),
    (kind: BackupFailureKind.privatePhotoMissing, expected: 'App 私有照片文件已缺失'),
    (kind: BackupFailureKind.privatePhotoRead, expected: '无法读取 App 私有照片'),
    (kind: BackupFailureKind.integrity, expected: '当前数据关系不完整'),
    (kind: BackupFailureKind.serialization, expected: '无法序列化为 JSON'),
    (kind: BackupFailureKind.archiveFinalize, expected: 'ZIP 或 SHA-256 校验未完成'),
    (
      kind: BackupFailureKind.checksumValidation,
      expected: 'ZIP 或 SHA-256 校验未完成'
    ),
    (kind: BackupFailureKind.destinationExists, expected: '目标文件已存在'),
    (kind: BackupFailureKind.destinationWrite, expected: '无法写入或保存'),
    (kind: BackupFailureKind.concurrentOperation, expected: '正在执行'),
    (kind: BackupFailureKind.temporaryCleanup, expected: '目标文件清理失败'),
  ];

  for (final item in failureCases) {
    testWidgets('failure UI maps ${item.kind.name} accurately', (tester) async {
      final destination = File(
        p.join(root.path, '${item.kind.name}.travelmate-backup'),
      );
      final service = _FakeBackupService(
        previewResult: _preview,
        createError: BackupException(
          'injected ${item.kind.name}',
          kind: item.kind,
          partialPath: item.kind == BackupFailureKind.temporaryCleanup
              ? '${destination.path}.partial'
              : null,
        ),
      );
      final platform = _FakeBackupExportPlatform(
        selection: BackupSaveSelection(
          path: destination.path,
          overwriteConfirmed: false,
        ),
      );
      await _pumpSettings(tester, service: service, platform: platform);

      await _openBackupPreview(tester);
      await tester.tap(find.text('选择保存位置'));
      await tester.pumpAndSettle();

      expect(find.text('备份创建失败'), findsOneWidget);
      expect(find.textContaining(item.expected), findsOneWidget);
      expect(find.text('备份创建成功'), findsNothing);
    });
  }

  testWidgets('unsupported web-style platform shows a downgrade message',
      (tester) async {
    final service = _FakeBackupService(previewResult: _preview);
    final platform = _FakeBackupExportPlatform(
      selection: null,
      supported: false,
    );
    await _pumpSettings(tester, service: service, platform: platform);

    final create = find.text('创建本地备份');
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(find.textContaining('当前平台暂不支持直接导出'), findsOneWidget);
    expect(service.previewCalls, 0);
    expect(platform.chooseCalls, 0);
  });
}

const _preview = BackupPreview(
  tripCount: 11,
  footprintCount: 12,
  photoCount: 13,
  guideCount: 14,
  privatePhotoCount: 15,
  privatePhotoSizeBytes: 2048,
  dataSchemaVersion: 1,
  externalPhotoCount: 16,
);

Future<void> _pumpSettings(
  WidgetTester tester, {
  required BackupService service,
  required BackupExportPlatform platform,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          AuthRepository(DatabaseService.instance),
        ),
        backupServiceProvider.overrideWithValue(service),
        backupExportPlatformProvider.overrideWithValue(platform),
      ],
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openBackupPreview(WidgetTester tester) async {
  final create = find.text('创建本地备份');
  await tester.ensureVisible(create);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(create);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.text('创建本地备份？'), findsOneWidget);
}

ListTile _tileFor(WidgetTester tester, String title) {
  return tester.widget<ListTile>(
    find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
  );
}

class _FakeBackupService extends BackupService {
  _FakeBackupService({
    required this.previewResult,
    this.previewCompleter,
    this.createCompleter,
    this.createError,
    this.progressBeforeWait,
  });

  final BackupPreview previewResult;
  final Completer<BackupPreview>? previewCompleter;
  final Completer<void>? createCompleter;
  final Object? createError;
  final BackupProgress? progressBeforeWait;

  int previewCalls = 0;
  int createCalls = 0;
  String? lastAppVersion;
  bool? lastOverwriteExisting;

  @override
  Future<BackupPreview> preview() async {
    previewCalls++;
    return previewCompleter?.future ?? previewResult;
  }

  @override
  Future<BackupCreationResult> createBackup({
    required File destination,
    required String appVersion,
    bool overwriteExisting = false,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) async {
    createCalls++;
    lastAppVersion = appVersion;
    lastOverwriteExisting = overwriteExisting;
    if (progressBeforeWait != null) onProgress?.call(progressBeforeWait!);
    await createCompleter?.future;
    if (createError != null) throw createError!;
    destination.writeAsBytesSync([1, 2, 3, 4]);
    final manifest = BackupManifest(
      backupFormatVersion: 1,
      dataSchemaVersion: 1,
      appVersion: appVersion,
      createdAt: DateTime.utc(2026, 7, 18, 9, 30),
      tripCount: previewResult.tripCount,
      footprintCount: previewResult.footprintCount,
      photoCount: previewResult.photoCount,
      checksum: 'sha256:test',
    );
    return BackupCreationResult(
      file: destination,
      manifest: manifest,
      privatePhotoCount: previewResult.privatePhotoCount,
      sizeBytes: 4,
    );
  }
}

class _FakeBackupExportPlatform implements BackupExportPlatform {
  _FakeBackupExportPlatform({
    required this.selection,
    this.supported = true,
    this.canReveal = false,
    this.revealResult = true,
    this.revealError,
    this.chooseSequence = const [],
  });

  final BackupSaveSelection? selection;
  final bool supported;
  final bool canReveal;
  final bool revealResult;
  final Object? revealError;
  final List<Object?> chooseSequence;

  int chooseCalls = 0;
  int revealCalls = 0;
  String? lastSuggestedName;

  @override
  bool get isSupported => supported;

  @override
  bool get canRevealInFileManager => canReveal;

  @override
  Future<BackupSaveSelection?> chooseDestination({
    required String suggestedName,
  }) async {
    chooseCalls++;
    lastSuggestedName = suggestedName;
    await Future<void>.delayed(Duration.zero);
    if (chooseCalls <= chooseSequence.length) {
      final outcome = chooseSequence[chooseCalls - 1];
      if (outcome == null) return null;
      if (outcome is BackupSaveSelection) return outcome;
      throw outcome;
    }
    return selection;
  }

  @override
  Future<bool> revealInFileManager(String filePath) async {
    revealCalls++;
    if (revealError != null) throw revealError!;
    return revealResult;
  }
}

void _expectNoBackupArtifacts(Directory root) {
  final artifacts = root.listSync(recursive: true, followLinks: false).where(
        (entry) =>
            entry.path.contains('backup_operations') ||
            entry.path.endsWith('.partial') ||
            entry.path.endsWith(BackupService.fileExtension),
      );
  expect(artifacts, isEmpty);
}

class _UnsupportedSecureManagedFileAccess extends SecureManagedFileAccess {
  const _UnsupportedSecureManagedFileAccess();

  @override
  SecureLocalFileCapability get capability =>
      SecureLocalFileCapability.unsupported;
}
