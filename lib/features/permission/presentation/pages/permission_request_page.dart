import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/location_service.dart';

/// 权限申请页 - 申请位置 + 相册
class PermissionRequestPage extends ConsumerStatefulWidget {
  const PermissionRequestPage({super.key});

  @override
  ConsumerState<PermissionRequestPage> createState() =>
      _PermissionRequestPageState();
}

class _PermissionRequestPageState
    extends ConsumerState<PermissionRequestPage> {
  bool _requestingLocation = false;
  bool _requestingPhotos = false;
  bool _locationGranted = false;
  bool _photosGranted = false;

  Future<void> _requestLocation() async {
    setState(() => _requestingLocation = true);
    try {
      final ok = await LocationService.instance.ensurePermission();
      if (!mounted) return;
      setState(() => _locationGranted = ok);
    } finally {
      if (mounted) setState(() => _requestingLocation = false);
    }
  }

  Future<void> _requestPhotos() async {
    setState(() => _requestingPhotos = true);
    try {
      // 优先用 photo_manager 请求相册，更精准
      // 这里用 permission_handler 兜底
      final status = await Permission.photos.request();
      if (!mounted) return;
      setState(
        () => _photosGranted = status.isGranted || status.isLimited,
      );
    } finally {
      if (mounted) setState(() => _requestingPhotos = false);
    }
  }

  void _enter() {
    final auth = ref.read(authRepositoryProvider);
    context.go(auth.hasSession ? RouteNames.map : RouteNames.authLogin);
  }

  Future<void> _openSystemSettings() async {
    await openAppSettings();
  }

  @override
  Widget build(BuildContext context) {
    final allGranted = _locationGranted && _photosGranted;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: AppColors.background,
        actions: [
          TextButton(onPressed: _enter, child: const Text('稍后设置')),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Text(
                '需要你的授权',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                '为了提供完整的足迹记录体验，请授予以下权限。\n你可以随时在系统设置中修改。',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 32),
              _PermissionCard(
                icon: Icons.location_on_outlined,
                title: '位置信息',
                desc: '用于在地图上记录足迹、读取照片的拍摄地点',
                granted: _locationGranted,
                loading: _requestingLocation,
                onRequest: _requestLocation,
              ),
              const SizedBox(height: 16),
              _PermissionCard(
                icon: Icons.photo_library_outlined,
                title: '相册访问',
                desc: '用于导入旅行照片并自动匹配 GPS 信息',
                granted: _photosGranted,
                loading: _requestingPhotos,
                onRequest: _requestPhotos,
              ),
              const Spacer(),
              if (allGranted) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _enter,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 52),
                    ),
                    child: const Text('开始记录我的旅行'),
                  ),
                ),
              ] else ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openSystemSettings,
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('前往系统设置'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.title,
    required this.desc,
    required this.granted,
    required this.loading,
    required this.onRequest,
  });

  final IconData icon;
  final String title;
  final String desc;
  final bool granted;
  final bool loading;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (granted)
                        const Icon(
                          Icons.check_circle,
                          color: AppColors.success,
                          size: 20,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  if (!granted)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: loading ? null : onRequest,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: loading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('授权'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
