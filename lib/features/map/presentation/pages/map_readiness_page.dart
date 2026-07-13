import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/admin_settings.dart';

class MapReadinessPage extends ConsumerWidget {
  const MapReadinessPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(adminSettingsRepositoryProvider).get();
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final photos = ref.watch(photoRepositoryProvider).getAll();
    final guideCount = ref.watch(guideRepositoryProvider).getAll().length;

    return Scaffold(
      appBar: AppBar(title: const Text('地图整备')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _ReadinessHero(settings: settings),
          const SizedBox(height: 16),
          const _SectionTitle('当前地图能力'),
          _CapabilityCard(
            icon: Icons.language_outlined,
            title: '在线开放地图',
            status: '已可用',
            description: 'Web、桌面和移动端均可缩放、拖动、查看足迹路线；长按地图可创建打卡地点。',
            actionLabel: '查看在线地图',
            onAction: () => context.go(RouteNames.map),
          ),
          _CapabilityCard(
            icon: Icons.public_outlined,
            title: '足迹预览地图',
            status: '已可用',
            description: '不依赖外部底图；断网或离线包不可用时仍可查看已保存足迹点和路线。',
            actionLabel: '进入维护模式切换',
            onAction: () => context.push(RouteNames.admin),
          ),
          _CapabilityCard(
            icon: Icons.map_outlined,
            title: '在线高德地图',
            status: AppConstants.hasAmapKey ? '可接入' : '待配置 Key',
            description: AppConstants.hasAmapKey
                ? '已检测到高德 Key。下一步在 Android/iOS 接入原生高德底图、POI 和路线。'
                : '适合国内移动端在线底图、POI 和路线能力；未配置时继续使用在线开放地图。',
            actionLabel: '进入维护模式',
            onAction: () => context.push(RouteNames.admin),
          ),
          _CapabilityCard(
            icon: Icons.offline_pin_outlined,
            title: '开放离线底图',
            status: settings.hasOfflinePack
                ? '已登记'
                : settings.mapMode == MapDisplayMode.offlineOpenMap
                    ? '缺少离线包'
                    : '建议备份方向',
            description: !settings.hasOfflinePack
                ? '优先做 MBTiles / PMTiles / 合规离线瓦片包；缺包时回退到足迹预览地图。'
                : '${settings.offlinePackName} · ${settings.offlinePackFormat.label}：${settings.offlinePackStatus}',
            actionLabel: settings.hasOfflinePack ? '维护离线包' : '去维护台登记',
            onAction: () => context.push(RouteNames.admin),
          ),
          const SizedBox(height: 16),
          const _SectionTitle('地图信息层'),
          _LayerReadinessCard(
            title: '我打卡的地点',
            value: '${footprints.length} 个地点',
            description: '按城市、时间和照片整理你的打卡足迹。',
            icon: Icons.where_to_vote_outlined,
            onTap: () => context.push(RouteNames.checkinPlaces),
          ),
          _LayerReadinessCard(
            title: '天气层',
            value: '待接 API',
            description: '在线模式接实时天气；离线模式展示最近一次天气快照。',
            icon: Icons.wb_sunny_outlined,
            onTap: () => _showComingSoon(context, '天气层下一步接入城市天气 API'),
          ),
          _LayerReadinessCard(
            title: '景点 / POI 层',
            value: '先用本地足迹',
            description: '先从已打卡景点展示；后续接 POI、热门景点和附近可打卡地点。',
            icon: Icons.attractions_outlined,
            onTap: () => context.push(RouteNames.footprintCreate),
          ),
          _LayerReadinessCard(
            title: '照片定位层',
            value: '${photos.where((photo) => photo.hasGps).length} 张有定位',
            description: '通过照片 GPS 生成足迹，是当前地图最稳定的数据来源。',
            icon: Icons.photo_library_outlined,
            onTap: () => context.push(RouteNames.photoImport),
          ),
          _LayerReadinessCard(
            title: '攻略联动层',
            value: '$guideCount 篇攻略',
            description: '后续把攻略中的地点标签转成地图提示，不把外部正文保存成本地攻略。',
            icon: Icons.menu_book_outlined,
            onTap: () => context.push(RouteNames.guideList),
          ),
        ],
      ),
    );
  }

  void _showComingSoon(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

class _ReadinessHero extends StatelessWidget {
  const _ReadinessHero({required this.settings});

  final AdminSettings settings;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.memoryMapTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.layers_outlined, color: AppColors.primary),
              const SizedBox(width: 8),
              Text('地图整备状态', style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '当前采用“在线开放地图 + 本地足迹预览兜底 + 开放离线地图包”的路线。在线底图已可使用，下一步继续接入真实离线渲染、高德移动端、天气和景点数据。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatusPill(text: settings.mapMode.label),
              _StatusPill(
                text: AppConstants.hasAmapKey ? '高德 Key 已配置' : '高德 Key 未配置',
              ),
              _StatusPill(
                text: settings.hasOfflinePack
                    ? settings.offlinePackFormat.label
                    : '未导入离线包',
              ),
            ],
          ),
          if (settings.hasOfflinePack) ...[
            const SizedBox(height: 10),
            Text(
              '离线包：${settings.offlinePackName} · ${settings.offlinePackPath ?? '未记录路径'}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outline, width: 0.5),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }
}

class _CapabilityCard extends StatelessWidget {
  const _CapabilityCard({
    required this.icon,
    required this.title,
    required this.status,
    required this.description,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String status;
  final String description;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(description, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.arrow_forward, size: 16),
                label: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LayerReadinessCard extends StatelessWidget {
  const _LayerReadinessCard({
    required this.title,
    required this.value,
    required this.description,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String value;
  final String description;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: colors.surfaceContainerHighest,
        foregroundColor: colors.primary,
        child: Icon(icon, size: 20),
      ),
      title: Text(title),
      subtitle: Text(description),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
          Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
        ],
      ),
      onTap: onTap,
    );
  }
}
