import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/constants/storage_keys.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/backup_export_platform.dart';
import '../../../../core/services/backup_preview.dart';
import '../../../../core/services/backup_service.dart';
import '../../../../core/services/data_reset_service.dart';
import '../../../../core/services/restore_execution_service.dart';
import '../../../../core/services/restore_preview.dart';

/// 设置页
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  bool _backingUp = false;
  bool _resetting = false;
  bool _restoring = false;

  bool get _dataOperationInProgress => _backingUp || _restoring || _resetting;

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authRepositoryProvider);
    final session = auth.currentSession;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          _Section(
            title: '账号',
            children: [
              _Item(
                icon: Icons.person_outline,
                title: session?.displayName ?? '未登录',
                subtitle: session == null
                    ? '登录后进入本地记录空间'
                    : '${session.account} · 本地优先账号',
                onTap: session == null
                    ? () => context.go(RouteNames.authLogin)
                    : null,
              ),
              if (session != null)
                _Item(
                  icon: Icons.logout,
                  title: '退出登录',
                  subtitle: '只清除本地会话，不删除旅行记录',
                  onTap: () async {
                    await ref.read(authRepositoryProvider).logout();
                    if (context.mounted) {
                      context.go(RouteNames.authLogin);
                    }
                  },
                ),
            ],
          ),
          _Section(
            title: '通用',
            children: [
              _Item(
                icon: Icons.cloud_sync_outlined,
                title: '云同步（待接入）',
                subtitle: '登录后可同步行程与足迹',
                onTap: () {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('后端服务尚未接入')));
                },
              ),
              _Item(
                icon: Icons.color_lens_outlined,
                title: '主题外观',
                subtitle: '跟随系统',
                onTap: () => _showComingSoon(context, '主题外观将在下一版接入'),
              ),
              _Item(
                icon: Icons.language_outlined,
                title: '语言',
                subtitle: '简体中文',
                onTap: () => _showComingSoon(context, '多语言将在下一版接入'),
              ),
              _Item(
                icon: Icons.admin_panel_settings_outlined,
                title: '维护模式',
                subtitle: '功能开关、地图模式与内容源设置',
                onTap: () => context.push(RouteNames.admin),
              ),
            ],
          ),
          _Section(
            title: '数据',
            children: [
              _Item(
                icon: Icons.archive_outlined,
                title: '创建本地备份',
                subtitle: _backingUp
                    ? '正在创建备份…'
                    : '导出 Trip、Footprint、Photo、Guide、Settings 和 App 私有照片；'
                        '不复制 Finder / Photos 外部原图',
                onTap: _dataOperationInProgress ? null : _createLocalBackup,
              ),
              _Item(
                icon: Icons.import_export,
                title: '从本地备份恢复',
                subtitle: _restoring
                    ? '正在执行安全恢复…'
                    : '校验预览后恢复，并自动创建 rollback snapshot',
                onTap: _dataOperationInProgress ? null : _selectAndRestore,
              ),
              _Item(
                icon: Icons.delete_outline,
                title: '清空所有数据',
                subtitle: _resetting ? '正在准备数据清理…' : '预览后确认，仅清理 App 管理的数据',
                destructive: true,
                onTap: _dataOperationInProgress ? null : _confirmClear,
              ),
            ],
          ),
          _Section(
            title: '关于',
            children: [
              const _Item(
                icon: Icons.info_outline,
                title: '版本',
                subtitle: '0.35.0 (4)',
              ),
              _Item(
                icon: Icons.privacy_tip_outlined,
                title: '隐私政策',
                onTap: () => _showComingSoon(context, '隐私政策页面将在下一版接入'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _createLocalBackup() async {
    if (_dataOperationInProgress) return;
    setState(() => _backingUp = true);
    var progressVisible = false;
    ValueNotifier<BackupProgress?>? progressNotifier;
    BackupCancellationToken? cancellationToken;
    try {
      final exportPlatform = ref.read(backupExportPlatformProvider);
      if (!exportPlatform.isSupported) {
        _showMessage('当前平台暂不支持直接导出本地备份，请在 macOS App 中创建。');
        return;
      }

      final backupService = ref.read(backupServiceProvider);
      final BackupPreview preview;
      try {
        preview = await backupService.preview();
      } catch (error) {
        if (!mounted) return;
        await _showBackupFailure(error, previewOnly: true);
        return;
      }
      if (!mounted) return;

      final confirmed = await _showBackupPreview(preview);
      if (confirmed != true || !mounted) {
        if (mounted) _showMessage('已取消创建备份，未生成任何文件。');
        return;
      }

      final BackupSaveSelection? selection;
      try {
        final selected = await exportPlatform.chooseDestination(
          suggestedName: _suggestedBackupFileName(DateTime.now()),
        );
        if (selected != null &&
            (selected.path != selected.path.trim() ||
                !p.isAbsolute(selected.path) ||
                !selected.path.endsWith(BackupService.fileExtension))) {
          throw const FormatException(
            'Save panel returned an invalid backup destination.',
          );
        }
        selection = selected;
      } catch (_) {
        if (!mounted) return;
        // No BackupService work has started at this boundary. Release the UI
        // operation immediately instead of keeping all data actions disabled
        // while an error dialog is awaiting dismissal.
        setState(() => _backingUp = false);
        _showMessage(
          '无法打开系统保存面板，未创建备份或临时文件。请检查 macOS 文件访问权限后重试。',
        );
        return;
      }
      if (selection == null || !mounted) {
        if (mounted) _showMessage('已取消保存，未生成任何备份文件。');
        return;
      }

      progressNotifier = ValueNotifier<BackupProgress?>(null);
      cancellationToken = BackupCancellationToken();
      progressVisible = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => PopScope(
            canPop: false,
            child: ValueListenableBuilder<BackupProgress?>(
              valueListenable: progressNotifier!,
              builder: (context, progress, _) => AlertDialog(
                title: const Text('正在创建备份'),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_backupProgressText(progress)),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(
                        value: _backupProgressFraction(progress),
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          '${progress.processedFiles}/${progress.totalFiles} 个文件 · '
                          '${_formatBytes(progress.processedBytes)} / '
                          '${_formatBytes(progress.totalBytes)}',
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: progress?.stage == BackupProgressStage.completing
                        ? null
                        : cancellationToken!.cancel,
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final result = await backupService.createBackup(
        destination: File(selection.path),
        appVersion: AppConstants.appVersion,
        overwriteExisting: selection.overwriteConfirmed,
        onProgress: (progress) => progressNotifier?.value = progress,
        cancellationToken: cancellationToken,
      );
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      progressVisible = false;
      await _showBackupSuccess(result);
    } catch (error) {
      if (!mounted) return;
      if (progressVisible) {
        Navigator.of(context, rootNavigator: true).pop();
        progressVisible = false;
      }
      await _showBackupFailure(error);
    } finally {
      if (mounted && progressVisible) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (mounted) setState(() => _backingUp = false);
      progressNotifier?.dispose();
    }
  }

  String _backupProgressText(BackupProgress? progress) {
    if (progress == null) return '正在准备一致快照，请勿关闭 App…';
    return switch (progress.stage) {
      BackupProgressStage.preparingSnapshot => '正在准备一致快照…',
      BackupProgressStage.copyingPrivatePhotos => '正在复制 App 私有照片…',
      BackupProgressStage.generatingArchive => '正在生成流式 ZIP archive…',
      BackupProgressStage.validatingArchive => '正在验证 archive 与 checksum…',
      BackupProgressStage.savingToSelectedLocation => '正在保存到所选位置…',
      BackupProgressStage.completing => '正在完成并原子保存备份…',
    };
  }

  double? _backupProgressFraction(BackupProgress? progress) {
    if (progress == null) return null;
    if (progress.totalBytes > 0) {
      return (progress.processedBytes / progress.totalBytes).clamp(0, 1);
    }
    if (progress.totalFiles > 0) {
      return (progress.processedFiles / progress.totalFiles).clamp(0, 1);
    }
    return null;
  }

  Future<bool?> _showBackupPreview(BackupPreview preview) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('创建本地备份？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PreviewCount(label: 'Trip', value: preview.tripCount),
              _PreviewCount(
                label: 'Footprint',
                value: preview.footprintCount,
              ),
              _PreviewCount(label: 'Photo 记录', value: preview.photoCount),
              _PreviewCount(label: 'Guide', value: preview.guideCount),
              _PreviewCount(
                label: 'App 私有照片',
                value: preview.privatePhotoCount,
                suffix: _formatBytes(preview.privatePhotoSizeBytes),
              ),
              _PreviewCount(
                label: 'External Photo',
                value: preview.externalPhotoCount,
              ),
              _PreviewCount(
                label: 'Schema version',
                value: preview.dataSchemaVersion,
              ),
              const SizedBox(height: 12),
              const Text(
                '备份包含可迁移的行程、足迹、照片记录、攻略、设置、metadata 和 App 私有照片。',
              ),
              const SizedBox(height: 8),
              const Text(
                'Finder 或系统 Photos 中的外部原图不会被读取或复制，也不会把绝对路径写入备份。'
                'External Photo 恢复后可能需要重新关联或重新导入。',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('选择保存位置'),
          ),
        ],
      ),
    );
  }

  Future<void> _showBackupSuccess(BackupCreationResult result) {
    final exportPlatform = ref.read(backupExportPlatformProvider);
    final file = result.file;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('备份创建成功'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('文件名：${file.uri.pathSegments.last}'),
              Text('保存位置：${file.parent.path}'),
              Text('文件大小：${_formatBytes(result.sizeBytes)}'),
              Text('创建时间：${result.manifest.createdAt.toLocal()}'),
              const SizedBox(height: 8),
              Text(
                'Trip ${result.manifest.tripCount} · '
                'Footprint ${result.manifest.footprintCount} · '
                'Photo ${result.manifest.photoCount}',
              ),
            ],
          ),
        ),
        actions: [
          if (exportPlatform.canRevealInFileManager)
            TextButton(
              onPressed: () async {
                var revealed = false;
                try {
                  revealed = await exportPlatform.revealInFileManager(
                    file.path,
                  );
                } catch (_) {
                  revealed = false;
                }
                if (!revealed && mounted) {
                  _showMessage('无法打开 Finder，请根据上方保存位置查找文件。');
                }
              },
              child: const Text('在 Finder 中显示'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Future<void> _showBackupFailure(
    Object error, {
    bool previewOnly = false,
  }) {
    final message = _backupFailureMessage(error, previewOnly: previewOnly);
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(previewOnly ? '无法生成备份预览' : '备份创建失败'),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  String _backupFailureMessage(Object error, {required bool previewOnly}) {
    if (error is BackupException) {
      return switch (error.kind) {
        BackupFailureKind.concurrentOperation =>
          'Restore、Data Reset、Repository 写入或另一项 Backup 正在执行。'
              '本次未创建备份，请稍后重试。',
        BackupFailureKind.permissionDenied => '没有所选目录的写入权限。未生成有效备份，请选择其他位置后重试。',
        BackupFailureKind.diskFull => '磁盘可用空间不足。未生成有效备份，请释放空间后重试。',
        BackupFailureKind.cancelled => '已安全取消创建备份，未生成有效 archive。',
        BackupFailureKind.privatePhotoMissing =>
          '某个 App 私有照片文件已缺失，备份已停止且未生成有效 archive。\n\n${error.message}',
        BackupFailureKind.privatePhotoRead =>
          '无法读取 App 私有照片，备份已停止；Finder / Photos 外部原图未被访问。\n\n${error.message}',
        BackupFailureKind.integrity =>
          '当前数据关系不完整，无法创建备份。未生成有效 archive，请保留现场并交由 QA 处理。\n\n${error.message}',
        BackupFailureKind.serialization =>
          '本地数据无法序列化为 JSON，未生成有效备份。\n\n${error.message}',
        BackupFailureKind.archiveFinalize ||
        BackupFailureKind.checksumValidation =>
          'ZIP 或 SHA-256 校验未完成，未生成有效备份。\n\n${error.message}',
        BackupFailureKind.destinationExists =>
          '目标文件已存在，或在最终提交前发生变化。为避免覆盖竞争文件，本次安全失败；'
              '原文件保持不变，请重新选择保存位置。',
        BackupFailureKind.destinationWrite =>
          '无法写入或保存所选目标位置，未留下有效的 .travelmate-backup。\n\n${error.message}',
        BackupFailureKind.temporaryCleanup =>
          '备份失败，且 App staging 或本次新建的目标文件清理失败。'
              '请勿把残留文件当作有效备份，并交由 QA 处理：\n'
              '${error.partialPath ?? error.message}',
        BackupFailureKind.unsupported => '当前平台或文件类型不支持创建本地备份。',
        BackupFailureKind.unknown => previewOnly
            ? '读取备份统计失败，未创建 archive，也未修改现有数据。\n\n$error'
            : '未生成有效备份。\n\n$error',
      };
    }
    return previewOnly
        ? '读取备份统计失败，未创建 archive，也未修改现有数据。\n\n$error'
        : '保存面板或文件系统操作失败，未生成有效备份。\n\n$error';
  }

  String _suggestedBackupFileName(DateTime value) {
    String two(int part) => part.toString().padLeft(2, '0');
    return 'TravelMate_Backup_${value.year}-${two(value.month)}-'
        '${two(value.day)}_${two(value.hour)}${two(value.minute)}';
  }

  Future<void> _selectAndRestore() async {
    final selected = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Travel Mate Backup',
          extensions: ['travelmate-backup'],
        ),
      ],
    );
    if (selected == null || !mounted) return;

    setState(() => _restoring = true);
    RestorePreviewSession? session;
    final cancellationToken = RestoreSelectedBackupCancellationToken();
    final progressNotifier =
        ValueNotifier<RestoreSelectedBackupProgress?>(null);
    var importDialogVisible = false;
    var executionDialogVisible = false;
    try {
      final backupFile = File(selected.path);
      importDialogVisible = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => PopScope(
            canPop: false,
            child: ValueListenableBuilder<RestoreSelectedBackupProgress?>(
              valueListenable: progressNotifier,
              builder: (context, progress, _) => AlertDialog(
                title: const Text('正在安全读取所选备份'),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('正在将所选文件导入 Travel Mate 受管恢复目录…'),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(
                        value: progress == null || progress.totalBytes <= 0
                            ? null
                            : (progress.processedBytes / progress.totalBytes)
                                .clamp(0, 1),
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          '${_formatBytes(progress.processedBytes)} / '
                          '${_formatBytes(progress.totalBytes)}',
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: cancellationToken.cancel,
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      try {
        session =
            await ref.read(restorePreviewServiceProvider).prepareSelectedLeaf(
                  backupFile,
                  cancellationToken: cancellationToken,
                  onProgress: (progress) => progressNotifier.value = progress,
                );
      } catch (error) {
        if (!mounted) return;
        if (importDialogVisible) {
          Navigator.of(context, rootNavigator: true).pop();
          importDialogVisible = false;
        }
        if (error is RestoreSelectedBackupException && error.isCancelled) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已取消读取备份，当前数据未修改。')),
          );
          return;
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          const SnackBar(
            content: Text('无法安全读取或校验所选备份；当前数据未修改，请重新选择。'),
          ),
        );
        return;
      }

      if (!mounted) return;
      if (importDialogVisible) {
        Navigator.of(context, rootNavigator: true).pop();
        importDialogVisible = false;
      }
      final confirmed = await _showRestorePreview(
        session.preview,
        selectedFileName: session.selectedFileName,
      );
      if (confirmed != true || !mounted) return;

      executionDialogVisible = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => const PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  CircularProgressIndicator(),
                  SizedBox(width: 20),
                  Expanded(child: Text('正在恢复并校验数据，请勿关闭 App…')),
                ],
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final executionSession = session;
      session = null;
      final result = await ref
          .read(restoreExecutionServiceProvider)
          .restorePrepared(executionSession);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      executionDialogVisible = false;
      await _showRestoreResult(result);
      if (!mounted || !result.isSuccess) return;

      ref
        ..invalidate(tripRepositoryProvider)
        ..invalidate(footprintRepositoryProvider)
        ..invalidate(photoRepositoryProvider)
        ..invalidate(guideRepositoryProvider)
        ..invalidate(authRepositoryProvider)
        ..invalidate(adminSettingsRepositoryProvider);
      context.go(RouteNames.splash);
    } finally {
      if (mounted && importDialogVisible) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (mounted && executionDialogVisible) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      try {
        await session?.cancel();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('恢复未执行，但 App 受管暂存目录未能完全清理；请交由 QA 检查。'),
            ),
          );
        }
      }
      progressNotifier.dispose();
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<bool?> _showRestorePreview(
    RestorePreview preview, {
    required String selectedFileName,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认恢复此备份？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PreviewCount(label: 'Trip', value: preview.tripCount),
              _PreviewCount(label: 'Footprint', value: preview.footprintCount),
              _PreviewCount(label: 'Photo', value: preview.photoCount),
              _PreviewCount(label: 'Guide', value: preview.guideCount),
              _PreviewCount(
                label: '私有照片',
                value: preview.privatePhotoCount,
                suffix: _formatBytes(preview.privatePhotoSizeBytes),
              ),
              const SizedBox(height: 12),
              Text('所选备份：$selectedFileName'),
              Text('备份时间：${preview.backupCreatedAt.toLocal()}'),
              Text('数据 Schema：v${preview.dataSchemaVersion}'),
              if (preview.hasWarnings) ...[
                const SizedBox(height: 12),
                for (final warning in preview.warnings) Text('⚠ $warning'),
              ],
              const SizedBox(height: 12),
              const Text(
                '恢复会替换行程、足迹、照片、攻略、设置和 metadata；'
                '当前 session 与临时认证数据不会从备份导入。执行前会自动创建 rollback snapshot。',
              ),
              const SizedBox(height: 8),
              const Text(
                '只操作 Travel Mate 的 Application Support；不会覆盖或删除 Finder / Photos 原图。',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
  }

  Future<void> _showRestoreResult(RestoreExecutionResult result) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(result.isSuccess ? '恢复完成' : '恢复失败'),
        content: SingleChildScrollView(
          child: result.isSuccess
              ? Text(
                  '已恢复 ${result.restoredRecordCount} 条数据和 '
                  '${result.restoredPhotoCount} 个私有照片文件。\n\n'
                  'rollback snapshot：${result.rollbackSnapshot?.path}\n\n'
                  '确认后将重新进入 App。',
                )
              : Text(
                  '失败阶段：${result.failureStage?.label ?? '未知'}\n'
                  '${result.errorDescription ?? '未知错误'}\n\n'
                  '${result.rollbackAttempted ? result.rollbackSucceeded ? '已自动恢复执行前的数据。' : '自动回滚未完成，请保留现场并交由 QA 处理。' : '尚未进入破坏性步骤，原数据未被修改。'}',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear() async {
    setState(() => _resetting = true);
    try {
      final service = ref.read(dataResetServiceProvider);
      final DataResetPreview preview;
      try {
        preview = await service.preview();
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法生成清理预览：$error')));
        return;
      }

      if (!mounted) return;
      final confirmed = await _showResetPreview(preview);
      if (confirmed != true || !mounted) return;

      final result = await service.reset(preview: preview);
      if (!mounted) return;
      await _showResetResult(result);

      if (!mounted) return;
      if (result.isSuccess &&
          ref.read(authRepositoryProvider).currentSession == null) {
        context.go(RouteNames.authLogin);
      }
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  Future<bool?> _showResetPreview(DataResetPreview preview) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空所有数据？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PreviewCount(
                label: 'Trip',
                value: preview.countForBox(StorageKeys.boxTrips),
              ),
              _PreviewCount(
                label: 'Footprint',
                value: preview.countForBox(StorageKeys.boxFootprints),
              ),
              _PreviewCount(
                label: 'Photo',
                value: preview.countForBox(StorageKeys.boxPhotos),
              ),
              _PreviewCount(
                label: '私有照片',
                value: preview.privatePhotoCount,
                suffix: _formatBytes(preview.privatePhotoSizeBytes),
              ),
              _PreviewCount(
                label: 'Restore operations',
                value: preview.restoreOperationCount,
              ),
              _PreviewCount(
                label: 'Staged backups',
                value: preview.stagedRestoreBackupCount,
                suffix: _formatBytes(preview.stagedRestoreBackupSizeBytes),
              ),
              _PreviewCount(
                label: 'Staged photos',
                value: preview.stagedRestorePhotoCount,
                suffix: _formatBytes(preview.stagedRestorePhotoSizeBytes),
              ),
              _PreviewCount(
                label: 'Operation artifacts',
                value: preview.restoreOperationArtifactCount,
                suffix: _formatBytes(
                  preview.restoreOperationArtifactSizeBytes,
                ),
              ),
              _PreviewCount(
                label: 'Rollback snapshot',
                value: preview.rollbackSnapshotCount,
                suffix: _formatBytes(preview.rollbackSnapshotSizeBytes),
              ),
              _PreviewCount(
                label: '关联清理文件',
                value: preview.restoreSnapshotArtifactCount,
                suffix: _formatBytes(
                  preview.restoreSnapshotArtifactSizeBytes,
                ),
              ),
              _PreviewCount(
                label: 'Backup staging artifacts',
                value: preview.backupOperationArtifactCount,
                suffix: _formatBytes(
                  preview.backupOperationArtifactSizeBytes,
                ),
              ),
              _PreviewCount(
                label: 'Photo delete quarantine',
                value: preview.quarantineFileCount,
                suffix: _formatBytes(preview.quarantineSizeBytes),
              ),
              const SizedBox(height: 16),
              Text('即将删除', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              for (final item in preview.upcomingDeletionItems)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• $item'),
                ),
              const SizedBox(height: 12),
              Text(
                '只会删除 Travel Mate 管理的本地目录；不会删除 macOS Photos 原图、Finder 用户文件或外部路径照片。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
  }

  Future<void> _showResetResult(DataResetResult result) {
    final title = result.isSuccess ? '数据清理完成' : '数据清理未完成';
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('成功删除 ${result.successfulItemCount} 项。'),
              Text(
                '已清理 Restore operations '
                '${result.clearedRestoreOperationCount} 个。',
              ),
              Text(
                '已清理 staged backups '
                '${result.clearedStagedRestoreBackupCount} 份。',
              ),
              Text(
                '已清理 staged photos '
                '${result.clearedStagedRestorePhotoCount} 个。',
              ),
              Text(
                '已清理 operation artifacts '
                '${result.clearedRestoreOperationArtifactCount} 个。',
              ),
              Text(
                '已清理 rollback snapshot '
                '${result.clearedRollbackSnapshotCount} 份。',
              ),
              Text(
                '已清理关联临时文件 '
                '${result.clearedRestoreSnapshotArtifactCount} 个。',
              ),
              Text(
                '已清理 Backup staging artifacts '
                '${result.clearedBackupOperationArtifactCount} 个。',
              ),
              Text(
                '已清理 Photo delete quarantine '
                '${result.clearedQuarantineFileCount} 个。',
              ),
              if (!result.isSuccess) ...[
                const SizedBox(height: 12),
                Text('失败 ${result.failedItemCount} 项：'),
                const SizedBox(height: 8),
                for (final failure in result.failures)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '• ${failure.stage.label} / ${failure.item}\n  ${failure.reason}',
                    ),
                  ),
                const Text('未显示“全部清空成功”；可处理失败原因后重新执行。'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kib = bytes / 1024;
    if (kib < 1024) return '${kib.toStringAsFixed(1)} KB';
    final mib = kib / 1024;
    if (mib < 1024) return '${mib.toStringAsFixed(1)} MB';
    return '${(mib / 1024).toStringAsFixed(1)} GB';
  }

  void _showComingSoon(BuildContext context, String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _PreviewCount extends StatelessWidget {
  const _PreviewCount({required this.label, required this.value, this.suffix});

  final String label;
  final int value;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    final detail = suffix == null ? '$value' : '$value · $suffix';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(detail),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppColors.error : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: color ?? AppColors.primary),
        title: Text(title, style: TextStyle(color: color)),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
