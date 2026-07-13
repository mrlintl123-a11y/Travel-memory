import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/database_service.dart';

/// 设置页
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('后端服务尚未接入')),
                  );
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
                title: '导入 / 导出',
                onTap: () => _showComingSoon(context, '本地备份与恢复将在下一版接入'),
              ),
              _Item(
                icon: Icons.delete_outline,
                title: '清空所有数据',
                destructive: true,
                onTap: () => _confirmClear(context),
              ),
            ],
          ),
          _Section(
            title: '关于',
            children: [
              const _Item(
                icon: Icons.info_outline,
                title: '版本',
                subtitle: '0.1.0',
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

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('清空所有数据？'),
        content: const Text('所有行程、足迹、照片、攻略都将被删除，且不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final db = DatabaseService.instance;
      await db.trips.clear();
      await db.footprints.clear();
      await db.photos.clear();
      await db.guides.clear();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清空')),
        );
      }
    }
  }

  void _showComingSoon(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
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
