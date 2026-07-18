import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/storage_keys.dart';
import '../../../../core/providers/repository_providers.dart';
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
  bool _resetting = false;
  bool _restoring = false;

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
                icon: Icons.import_export,
                title: '从本地备份恢复',
                subtitle: _restoring
                    ? '正在执行安全恢复…'
                    : '校验预览后恢复，并自动创建 rollback snapshot',
                onTap: _restoring || _resetting ? null : _selectAndRestore,
              ),
              _Item(
                icon: Icons.delete_outline,
                title: '清空所有数据',
                subtitle: _resetting ? '正在准备数据清理…' : '预览后确认，仅清理 App 管理的数据',
                destructive: true,
                onTap: _resetting || _restoring ? null : _confirmClear,
              ),
            ],
          ),
          _Section(
            title: '关于',
            children: [
              const _Item(
                icon: Icons.info_outline,
                title: '版本',
                subtitle: '0.35.0 (3)',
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
    try {
      final backupFile = File(selected.path);
      final RestorePreview preview;
      try {
        preview = await const RestorePreviewService().create(backupFile);
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('备份校验失败：$error')));
        return;
      }

      if (!mounted) return;
      final confirmed = await _showRestorePreview(preview);
      if (confirmed != true || !mounted) return;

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
      final result =
          await ref.read(restoreExecutionServiceProvider).restore(backupFile);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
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
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<bool?> _showRestorePreview(RestorePreview preview) {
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
