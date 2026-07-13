import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_reverse_geocoding_batch_service.dart';
import '../../../../core/services/reverse_geocoding_service.dart';

/// Maintenance screen for enriching existing GPS footprints in place.
///
/// Routing is intentionally configured by the app shell so this page can stay
/// independent from the footprint list and is also safe to omit on Web.
class FootprintGeocodingMaintenancePage extends ConsumerStatefulWidget {
  const FootprintGeocodingMaintenancePage({super.key});

  @override
  ConsumerState<FootprintGeocodingMaintenancePage> createState() =>
      _FootprintGeocodingMaintenancePageState();
}

class _FootprintGeocodingMaintenancePageState
    extends ConsumerState<FootprintGeocodingMaintenancePage> {
  late final ReverseGeocodingService _reverseGeocodingService;
  late final FootprintReverseGeocodingBatchService _batchService;

  bool _running = false;
  FootprintGeocodingProgress? _progress;
  FootprintGeocodingBatchResult? _result;
  String? _fatalError;

  @override
  void initState() {
    super.initState();
    _reverseGeocodingService = defaultReverseGeocodingService();
    _batchService = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: _reverseGeocodingService,
    );
  }

  Future<void> _run({bool retryFailedOnly = false}) async {
    if (_running) {
      _showMessage('正在识别中，请稍候');
      return;
    }
    final footprintRepository = ref.read(footprintRepositoryProvider);
    final photoRepository = ref.read(photoRepositoryProvider);
    final all = footprintRepository.getAll();
    final retryableIds = _result?.failures
            .where((failure) => failure.canRetry)
            .map((failure) => failure.footprintId)
            .toSet() ??
        const <String>{};
    final targets = retryFailedOnly && retryableIds.isNotEmpty
        ? all
            .where((footprint) => retryableIds.contains(footprint.id))
            .toList(growable: false)
        : retryFailedOnly
            ? _batchService.eligibleFootprints(
                all,
                retryFailedOnly: true,
              )
            : _batchService.eligibleFootprints(all);
    if (targets.isEmpty) {
      _showMessage(retryFailedOnly ? '没有需要重试的足迹' : '没有需要补全地区的足迹');
      return;
    }

    setState(() {
      _running = true;
      _progress = null;
      _result = null;
      _fatalError = null;
    });
    try {
      final result = await _batchService.run(
        footprints: targets,
        footprintRepository: footprintRepository,
        photoRepository: photoRepository,
        retryFailedOnly: retryFailedOnly,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      ref.invalidate(footprintRepositoryProvider);
      ref.invalidate(photoRepositoryProvider);
      if (!mounted) return;
      setState(() => _result = result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _fatalError = _safeMessage(error));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final footprintRepository = ref.watch(footprintRepositoryProvider);
    final photoRepository = ref.watch(photoRepositoryProvider);
    final all = footprintRepository.getAll();
    final inventory = _batchService.diagnose(
      all,
      photos: photoRepository.getAll(),
    );
    final requestableCount = _batchService.eligibleFootprints(all).length;
    final retryCount =
        _result?.failures.where((failure) => failure.canRetry).length ??
            _batchService
                .eligibleFootprints(
                  all,
                  retryFailedOnly: true,
                )
                .length;
    final unavailable =
        _reverseGeocodingService is UnavailableReverseGeocodingService;

    return Scaffold(
      appBar: AppBar(title: const Text('补全足迹地点信息')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _OverviewCard(
            inventory: inventory,
            retryCount: retryCount,
            requiresNetwork: _reverseGeocodingService.requiresNetwork,
            unavailable: unavailable,
          ),
          const SizedBox(height: 12),
          _InventoryDetailsCard(inventory: inventory),
          const SizedBox(height: 12),
          if (_running) _ProgressCard(progress: _progress),
          if (_running) const SizedBox(height: 12),
          if (_result case final result?) ...[
            _ResultCard(
              result: result,
              onRetry: result.canRetry && !_running
                  ? () => _run(retryFailedOnly: true)
                  : null,
            ),
            const SizedBox(height: 12),
          ],
          if (_fatalError case final error?) ...[
            _ErrorCard(message: error),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            key: const ValueKey('footprint-geocoding-start'),
            onPressed:
                _running || requestableCount == 0 || unavailable ? null : _run,
            icon: _running
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.public_outlined),
            label: Text(
              _running ? '正在识别…' : '识别有效 GPS 足迹（$requestableCount）',
            ),
          ),
          if (unavailable) ...[
            const SizedBox(height: 8),
            Text(
              '当前平台没有可用的系统逆地理编码组件。GPS 和地图点不受影响，可稍后在 macOS、iOS 或 Android 端重试。',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 16),
          const _PrivacyCard(),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.inventory,
    required this.retryCount,
    required this.requiresNetwork,
    required this.unavailable,
  });

  final FootprintGeocodingInventory inventory;
  final int retryCount;
  final bool requiresNetwork;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('识别已有 GPS 足迹', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '待识别 $pendingCount 个${retryCount > 0 ? ' · 可重试 $retryCount 个' : ''}',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _CountBadge(
                  label: '没有 GPS',
                  count: inventory.noGps,
                  color: colors.tertiary,
                ),
                _CountBadge(
                  label: 'GPS 无效',
                  count: inventory.invalidGps,
                  color: colors.error,
                ),
                _CountBadge(
                  label: 'GPS 有效待识别',
                  count: inventory.validGpsPending,
                  color: colors.primary,
                ),
                _CountBadge(
                  label: '近似地区',
                  count: inventory.approximateLocations,
                  color: colors.secondary,
                ),
                _CountBadge(
                  label: '上次失败原因未知',
                  count: inventory.previousFailuresUnknown,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '无网络',
                  count: inventory.networkFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '超时',
                  count: inventory.timeoutFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '限流',
                  count: inventory.rateLimitedFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '服务不可用',
                  count: inventory.serviceUnavailableFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '权限不可用',
                  count: inventory.permissionFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: 'macOS 网络权限缺失',
                  count: inventory.networkPermissionFailures,
                  color: colors.error,
                ),
                _CountBadge(
                  label: '坐标系统待确认',
                  count: inventory.coordinateSystemIssues,
                  color: colors.secondary,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              unavailable
                  ? '服务状态：当前平台不可用'
                  : requiresNetwork
                      ? '服务状态：优先使用系统地点服务；无结果或暂时失败时回退 Photon / OpenStreetMap'
                      : '服务状态：本地地点服务',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(
              '已有高质量国家、省州和城市信息的足迹会跳过；只有一层地区信息的记录仍会补全空白字段。用户手动填写和确认过的字段不会被覆盖。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(
              '统计以足迹为主：已经关联足迹的照片不重复计算；尚未关联足迹的照片单独列出。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  int get pendingCount => inventory.totalPending;
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          '$label $count',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
    );
  }
}

class _InventoryDetailsCard extends StatelessWidget {
  const _InventoryDetailsCard({required this.inventory});

  final FootprintGeocodingInventory inventory;

  @override
  Widget build(BuildContext context) {
    final details = inventory.details
        .where(
          (detail) =>
              detail.category !=
                  FootprintLocationDiagnosticCategory.alreadyStructured &&
              detail.category !=
                  FootprintLocationDiagnosticCategory.approximateLocation,
        )
        .toList(growable: false);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: details.length <= 12,
        leading: const Icon(Icons.fact_check_outlined),
        title: Text('待处理诊断（${details.length}）'),
        subtitle: const Text('无 GPS 和无效 GPS 不会发送地点识别请求；点击条目查看原因'),
        children: [
          if (details.isEmpty)
            const ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('没有待处理的足迹'),
            )
          else
            for (final detail in details) _DiagnosticListTile(detail: detail),
        ],
      ),
    );
  }
}

class _DiagnosticListTile extends StatelessWidget {
  const _DiagnosticListTile({required this.detail});

  final FootprintLocationDiagnostic detail;

  @override
  Widget build(BuildContext context) {
    final title = detail.footprintName.trim().isEmpty
        ? '未命名足迹'
        : detail.footprintName.trim();
    final typeLabel =
        detail.recordType == LocationDiagnosticRecordType.photo ? '照片' : '足迹';
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      leading: Icon(_diagnosticIcon(detail.category)),
      title: Text(title),
      subtitle: Text('$typeLabel · ${detail.category.label}'),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            detail.message,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            _coordinateText(detail),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 2),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '$typeLabel ID：${detail.footprintId}'
            '${detail.stableCode == null ? '' : ' · 诊断代码：${detail.stableCode}'}'
            '${detail.attemptCount == 0 ? '' : ' · 已尝试 ${detail.attemptCount} 次'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (detail.rawProviderCode case final code?) ...[
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '原始 Provider 代码：$code',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.progress});

  final FootprintGeocodingProgress? progress;

  @override
  Widget build(BuildContext context) {
    final value = progress;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('正在识别足迹地区', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: value?.fraction),
            const SizedBox(height: 10),
            Text(
              value == null
                  ? '正在准备…'
                  : '正在识别 ${value.current} / ${value.total}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (value != null) ...[
              const SizedBox(height: 4),
              Text(
                '成功 ${value.success}（近似 ${value.approximate}）· '
                '失败 ${value.failed} · '
                '跳过 ${value.skipped} · 重试 ${value.retries} · '
                '缓存 ${value.cacheHits}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result, required this.onRetry});

  final FootprintGeocodingBatchResult result;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.task_alt, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '识别完成',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '成功 ${result.success}（近似 ${result.approximate}）· '
              '失败 ${result.failed} · '
              '跳过 ${result.skipped} · 重试 ${result.retries} · '
              '缓存命中 ${result.cacheHits}',
            ),
            if (result.issueDetails.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _CountBadge(
                    label: '没有 GPS',
                    count: result.noGps,
                    color: colors.tertiary,
                  ),
                  _CountBadge(
                    label: 'GPS 无效',
                    count: result.invalidGps,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '无匹配地区',
                    count: result.noResult,
                    color: colors.secondary,
                  ),
                  _CountBadge(
                    label: '无网络',
                    count: result.networkFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '超时',
                    count: result.timeoutFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '限流',
                    count: result.rateLimitedFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '服务暂时不可用',
                    count: result.serviceUnavailableFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '权限不可用',
                    count: result.permissionFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: 'macOS 网络权限缺失',
                    count: result.networkPermissionFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '已取消',
                    count: result.cancelledFailures,
                    color: colors.secondary,
                  ),
                  _CountBadge(
                    label: '未知错误',
                    count: result.unknownFailures,
                    color: colors.error,
                  ),
                  _CountBadge(
                    label: '坐标系统待确认',
                    count: result.coordinateSystemIssues,
                    color: colors.secondary,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '失败与待整理详情（${result.issueDetails.length}）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                children: [
                  for (final detail in result.issueDetails)
                    _DiagnosticListTile(detail: detail),
                ],
              ),
            ],
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('重试失败项'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          '批量识别未能完成：$message',
          style: TextStyle(color: colors.onErrorContainer),
        ),
      ),
    );
  }
}

class _PrivacyCard extends StatelessWidget {
  const _PrivacyCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.privacy_tip_outlined),
                const SizedBox(width: 8),
                Text('网络与隐私', style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '地点识别只向系统地点服务发送必要的经纬度；系统服务无结果或暂时失败时，同一坐标会发送给 Photon / OpenStreetMap。不会上传照片、EXIF 文件、相册内容或账户资料，也不会使用 IP 判断历史照片位置。请求按顺序限速执行，相近坐标会复用内存缓存。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

String _safeMessage(Object error) {
  if (error is GeocodingServiceException) return error.message;
  final type = error.runtimeType.toString().replaceAll(
        RegExp(r'[^A-Za-z0-9_<>?, ]'),
        '',
      );
  return '批量处理遇到未预期错误（${type.isEmpty ? 'Unknown' : type}）';
}

IconData _diagnosticIcon(FootprintLocationDiagnosticCategory category) {
  return switch (category) {
    FootprintLocationDiagnosticCategory.noGps => Icons.location_off_outlined,
    FootprintLocationDiagnosticCategory.invalidGps => Icons.gps_off_outlined,
    FootprintLocationDiagnosticCategory.validGpsPending =>
      Icons.gps_fixed_outlined,
    FootprintLocationDiagnosticCategory.previousFailureUnknown =>
      Icons.help_outline,
    FootprintLocationDiagnosticCategory.noResult => Icons.search_off_outlined,
    FootprintLocationDiagnosticCategory.networkUnavailable =>
      Icons.cloud_off_outlined,
    FootprintLocationDiagnosticCategory.timeout => Icons.timer_off_outlined,
    FootprintLocationDiagnosticCategory.rateLimited => Icons.speed_outlined,
    FootprintLocationDiagnosticCategory.serviceUnavailable =>
      Icons.cloud_sync_outlined,
    FootprintLocationDiagnosticCategory.permissionDenied => Icons.lock_outline,
    FootprintLocationDiagnosticCategory.networkPermissionMissing =>
      Icons.security_outlined,
    FootprintLocationDiagnosticCategory.requestCancelled =>
      Icons.cancel_outlined,
    FootprintLocationDiagnosticCategory.unknownFailure => Icons.error_outline,
    FootprintLocationDiagnosticCategory.coordinateSystemIssue =>
      Icons.sync_problem_outlined,
    FootprintLocationDiagnosticCategory.approximateLocation =>
      Icons.near_me_outlined,
    FootprintLocationDiagnosticCategory.alreadyStructured =>
      Icons.location_on_outlined,
    FootprintLocationDiagnosticCategory.completed => Icons.check_circle_outline,
  };
}

String _coordinateText(FootprintLocationDiagnostic detail) {
  if (detail.category == FootprintLocationDiagnosticCategory.noGps) {
    return '坐标：未提供';
  }
  if (!detail.lat.isFinite || !detail.lng.isFinite) {
    return '坐标：非有限数值';
  }
  return '坐标：${detail.lat.toStringAsFixed(6)}, '
      '${detail.lng.toStringAsFixed(6)}';
}
