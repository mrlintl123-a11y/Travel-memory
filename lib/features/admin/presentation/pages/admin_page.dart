import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_selector/file_selector.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/admin_settings.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/guide.dart';
import '../../../../data/models/photo.dart';
import '../../../../data/models/trip.dart';

class AdminPage extends ConsumerStatefulWidget {
  const AdminPage({super.key});

  @override
  ConsumerState<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends ConsumerState<AdminPage> {
  final _accountController = TextEditingController();
  final _passcodeController = TextEditingController();
  final _confirmController = TextEditingController();
  AdminSettings? _settings;
  bool _unlocked = false;

  @override
  void dispose() {
    _accountController.dispose();
    _passcodeController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _setPasscode() async {
    if (_accountController.text.trim().isEmpty) {
      _showMessage('请输入维护账号');
      return;
    }
    if (_passcodeController.text.length < 6) {
      _showMessage('维护密码至少需要 6 位');
      return;
    }
    if (_passcodeController.text != _confirmController.text) {
      _showMessage('两次输入的维护密码不一致');
      return;
    }
    final repo = ref.read(adminSettingsRepositoryProvider);
    await repo.setCredentials(
      account: _accountController.text,
      passcode: _passcodeController.text,
    );
    if (!mounted) return;
    setState(() {
      _settings = repo.get();
      _unlocked = true;
    });
    _showMessage('维护账号已设置');
  }

  Future<void> _setMapMode(MapDisplayMode mode) async {
    final repo = ref.read(adminSettingsRepositoryProvider);
    await repo.setMapMode(mode);
    if (!mounted) return;
    setState(() => _settings = repo.get());
    _showMessage('已切换为${mode.label}');
  }

  Future<void> _setCuratedGuideFeedEnabled(bool enabled) async {
    final repo = ref.read(adminSettingsRepositoryProvider);
    await repo.setCuratedGuideFeedEnabled(enabled);
    if (!mounted) return;
    setState(() => _settings = repo.get());
  }

  Future<void> _registerOfflinePack(
    String name,
    String note,
    String? path,
    OfflineMapPackFormat? format,
  ) async {
    final repo = ref.read(adminSettingsRepositoryProvider);
    await repo.setOfflinePack(
      name: name,
      note: note,
      path: path,
      format: format,
    );
    if (!mounted) return;
    setState(() => _settings = repo.get());
    _showMessage('已登记开放离线地图包');
  }

  Future<void> _clearOfflinePack() async {
    final repo = ref.read(adminSettingsRepositoryProvider);
    await repo.clearOfflinePack();
    if (!mounted) return;
    setState(() => _settings = repo.get());
    _showMessage('已清除离线地图包登记');
  }

  void _unlock() {
    final ok = ref.read(adminSettingsRepositoryProvider).verifyCredentials(
          account: _accountController.text,
          passcode: _passcodeController.text,
        );
    if (!ok) {
      _showMessage('维护账号或密码不正确');
      return;
    }
    setState(() => _unlocked = true);
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(adminSettingsRepositoryProvider);
    final settings = _settings ?? repo.get();
    final stats = _LocalDataStats.from(
      trips: ref.watch(tripRepositoryProvider).getAll(),
      footprints: ref.watch(footprintRepositoryProvider).getAll(),
      photos: ref.watch(photoRepositoryProvider).getAll(),
      guides: ref.watch(guideRepositoryProvider).getAll(),
      settings: settings,
    );
    if (_accountController.text.isEmpty) {
      _accountController.text = settings.adminAccount;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('维护模式')),
      body: settings.hasPasscode && !_unlocked
          ? _UnlockView(
              accountController: _accountController,
              controller: _passcodeController,
              onSubmit: _unlock,
            )
          : settings.hasPasscode
              ? _AdminConsole(
                  settings: settings,
                  stats: stats,
                  onMapModeChanged: _setMapMode,
                  onGuideFeedChanged: _setCuratedGuideFeedEnabled,
                  onOfflinePackRegistered: _registerOfflinePack,
                  onOfflinePackCleared: _clearOfflinePack,
                )
              : _SetupPasscodeView(
                  accountController: _accountController,
                  passcodeController: _passcodeController,
                  confirmController: _confirmController,
                  onSubmit: _setPasscode,
                ),
    );
  }
}

class _LocalDataStats {
  const _LocalDataStats({
    required this.tripCount,
    required this.footprintCount,
    required this.photoCount,
    required this.guideCount,
    required this.offlinePackCount,
    required this.mapModeLabel,
    required this.curatedGuideFeedLabel,
    required this.recentUpdatedAt,
  });

  final int tripCount;
  final int footprintCount;
  final int photoCount;
  final int guideCount;
  final int offlinePackCount;
  final String mapModeLabel;
  final String curatedGuideFeedLabel;
  final DateTime? recentUpdatedAt;

  factory _LocalDataStats.from({
    required List<Trip> trips,
    required List<Footprint> footprints,
    required List<Photo> photos,
    required List<Guide> guides,
    required AdminSettings settings,
  }) {
    final timestamps = <DateTime>[
      if (settings.updatedAt != null) settings.updatedAt!,
      if (settings.offlinePackCheckedAt != null) settings.offlinePackCheckedAt!,
      for (final item in trips) ...[
        if (item.updatedAt != null) item.updatedAt!,
        if (item.createdAt != null) item.createdAt!,
      ],
      for (final item in footprints) ...[
        if (item.visitedAt != null) item.visitedAt!,
        if (item.createdAt != null) item.createdAt!,
      ],
      for (final item in photos)
        if (item.takenAt != null) item.takenAt!,
      for (final item in guides) ...[
        if (item.updatedAt != null) item.updatedAt!,
        if (item.createdAt != null) item.createdAt!,
      ],
    ];
    timestamps.sort((a, b) => b.compareTo(a));
    return _LocalDataStats(
      tripCount: trips.length,
      footprintCount: footprints.length,
      photoCount: photos.length,
      guideCount: guides.length,
      offlinePackCount: settings.hasOfflinePack ? 1 : 0,
      mapModeLabel: settings.mapMode.label,
      curatedGuideFeedLabel: settings.curatedGuideFeedEnabled ? '已开启' : '已关闭',
      recentUpdatedAt: timestamps.isEmpty ? null : timestamps.first,
    );
  }
}

class _SetupPasscodeView extends StatelessWidget {
  const _SetupPasscodeView({
    required this.accountController,
    required this.passcodeController,
    required this.confirmController,
    required this.onSubmit,
  });

  final TextEditingController accountController;
  final TextEditingController passcodeController;
  final TextEditingController confirmController;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return _AdminAuthShell(
      icon: Icons.admin_panel_settings_outlined,
      title: '设置维护账号',
      subtitle: '管理员模式只用于功能维护和后台设置，不读取用户照片、行程、足迹或攻略。',
      children: [
        TextField(
          controller: accountController,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: '维护账号'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: passcodeController,
          obscureText: true,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: '维护密码'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: confirmController,
          obscureText: true,
          onSubmitted: (_) => onSubmit(),
          decoration: const InputDecoration(labelText: '确认维护密码'),
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: onSubmit,
          child: const Text('启用维护模式'),
        ),
      ],
    );
  }
}

class _UnlockView extends StatelessWidget {
  const _UnlockView({
    required this.accountController,
    required this.controller,
    required this.onSubmit,
  });

  final TextEditingController accountController;
  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return _AdminAuthShell(
      icon: Icons.lock_outline,
      title: '进入维护模式',
      subtitle: '验证维护账号后可调整地图、精选攻略和功能开关。',
      children: [
        TextField(
          controller: accountController,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: '维护账号'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          obscureText: true,
          onSubmitted: (_) => onSubmit(),
          decoration: const InputDecoration(labelText: '维护密码'),
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: onSubmit,
          child: const Text('进入'),
        ),
      ],
    );
  }
}

class _AdminAuthShell extends StatelessWidget {
  const _AdminAuthShell({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(icon, size: 56, color: AppColors.primary),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminConsole extends StatelessWidget {
  const _AdminConsole({
    required this.settings,
    required this.stats,
    required this.onMapModeChanged,
    required this.onGuideFeedChanged,
    required this.onOfflinePackRegistered,
    required this.onOfflinePackCleared,
  });

  final AdminSettings settings;
  final _LocalDataStats stats;
  final Future<void> Function(MapDisplayMode mode) onMapModeChanged;
  final Future<void> Function(bool enabled) onGuideFeedChanged;
  final Future<void> Function(
    String name,
    String note,
    String? path,
    OfflineMapPackFormat? format,
  ) onOfflinePackRegistered;
  final Future<void> Function() onOfflinePackCleared;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _PrivacyNotice(),
        const SizedBox(height: 16),
        const _SectionTitle('本地数据诊断'),
        _LocalDataDiagnosticsPanel(stats: stats),
        const SizedBox(height: 16),
        const _SectionTitle('地图模式'),
        for (final mode in MapDisplayMode.values)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                settings.mapMode == mode
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: AppColors.primary,
              ),
              title: Text(mode.label),
              subtitle: Text(mode.description),
              onTap: () async => onMapModeChanged(mode),
            ),
          ),
        const SizedBox(height: 16),
        const _SectionTitle('内容源'),
        Card(
          child: SwitchListTile(
            value: settings.curatedGuideFeedEnabled,
            title: const Text('精选攻略摘要流'),
            subtitle: const Text('展示自有摘要、来源标签和外链，不复制平台正文。'),
            onChanged: onGuideFeedChanged,
          ),
        ),
        const SizedBox(height: 16),
        const _SectionTitle('离线地图包'),
        _OfflineMapPanel(
          settings: settings,
          onOfflinePackRegistered: onOfflinePackRegistered,
          onOfflinePackCleared: onOfflinePackCleared,
        ),
        const SizedBox(height: 16),
        const _SectionTitle('维护状态'),
        _StatusRow(label: '维护账号', value: settings.adminAccount),
        _StatusRow(
          label: '高德 Key',
          value: AppConstants.hasAmapKey ? '已配置' : '未配置',
        ),
        const _StatusRow(label: '账号模式', value: '本地优先'),
        const _StatusRow(label: '管理员权限', value: '仅显示数量和功能状态'),
      ],
    );
  }
}

class _LocalDataDiagnosticsPanel extends StatelessWidget {
  const _LocalDataDiagnosticsPanel({required this.stats});

  final _LocalDataStats stats;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            _DiagnosticRow(
              icon: Icons.photo_album_outlined,
              label: '行程',
              value: '${stats.tripCount}',
            ),
            _DiagnosticRow(
              icon: Icons.add_location_alt_outlined,
              label: '足迹',
              value: '${stats.footprintCount}',
            ),
            _DiagnosticRow(
              icon: Icons.photo_library_outlined,
              label: '照片',
              value: '${stats.photoCount}',
            ),
            _DiagnosticRow(
              icon: Icons.menu_book_outlined,
              label: '攻略',
              value: '${stats.guideCount}',
            ),
            _DiagnosticRow(
              icon: Icons.offline_pin_outlined,
              label: '离线包登记',
              value: '${stats.offlinePackCount}',
            ),
            _DiagnosticRow(
              icon: Icons.map_outlined,
              label: '地图模式',
              value: stats.mapModeLabel,
            ),
            _DiagnosticRow(
              icon: Icons.dynamic_feed_outlined,
              label: '精选攻略',
              value: stats.curatedGuideFeedLabel,
            ),
            _DiagnosticRow(
              icon: Icons.update_outlined,
              label: '最近更新时间',
              value: stats.recentUpdatedAt == null
                  ? '暂无可用记录'
                  : _formatDateTime(stats.recentUpdatedAt!),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    String two(int item) => item.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

class _DiagnosticRow extends StatelessWidget {
  const _DiagnosticRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(icon, color: AppColors.primary, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(label)),
          Text(
            value,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

class _OfflineMapPanel extends StatelessWidget {
  const _OfflineMapPanel({
    required this.settings,
    required this.onOfflinePackRegistered,
    required this.onOfflinePackCleared,
  });

  final AdminSettings settings;
  final Future<void> Function(
    String name,
    String note,
    String? path,
    OfflineMapPackFormat? format,
  ) onOfflinePackRegistered;
  final Future<void> Function() onOfflinePackCleared;

  void _showMessage(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> _showRegisterSheet(BuildContext context) async {
    final nameController = TextEditingController(
      text: settings.offlinePackName ?? '开放离线地图包',
    );
    final pathController = TextEditingController(
      text: settings.offlinePackPath ?? '',
    );
    final noteController = TextEditingController(
      text: settings.offlinePackName == null ? '' : settings.offlinePackStatus,
    );
    final formatNotifier = ValueNotifier<OfflineMapPackFormat>(
      settings.offlinePackFormat,
    );

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
            ),
            child: SafeArea(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.inventory_2_outlined,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '登记开放离线包',
                        style: Theme.of(sheetContext).textTheme.titleLarge,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '第一版支持选择或登记 MBTiles、PMTiles、合规离线瓦片压缩包，用于维护状态、地图回退提示和后续渲染引擎接入。',
                    style: Theme.of(sheetContext).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => _pickOfflinePackFile(
                      sheetContext,
                      nameController,
                      pathController,
                      formatNotifier,
                    ),
                    icon: const Icon(Icons.folder_open_outlined),
                    label: const Text('选择离线包文件'),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<OfflineMapPackFormat>(
                    valueListenable: formatNotifier,
                    builder: (context, format, _) {
                      return _OfflinePackFormatBanner(format: format);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: '离线包名称',
                      hintText: '例如：杭州记忆离线底图',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pathController,
                    decoration: const InputDecoration(
                      labelText: '文件路径或来源',
                      hintText: '/Maps/hangzhou.mbtiles',
                    ),
                    onChanged: (value) {
                      formatNotifier.value =
                          OfflineMapPackFormatText.fromFileName(value);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteController,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: '路径或备注',
                      hintText: '/Maps/hangzhou.mbtiles 或 PMTiles 下载说明',
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () async {
                      if (nameController.text.trim().isEmpty) {
                        _showMessage(sheetContext, '请输入离线包名称');
                        return;
                      }
                      await onOfflinePackRegistered(
                        nameController.text,
                        noteController.text,
                        pathController.text,
                        formatNotifier.value,
                      );
                      if (sheetContext.mounted) {
                        Navigator.pop(sheetContext);
                      }
                    },
                    icon: const Icon(Icons.check),
                    label: const Text('保存登记'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close),
                    label: const Text('取消'),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      nameController.dispose();
      pathController.dispose();
      noteController.dispose();
      formatNotifier.dispose();
    }
  }

  Future<void> _pickOfflinePackFile(
    BuildContext context,
    TextEditingController nameController,
    TextEditingController pathController,
    ValueNotifier<OfflineMapPackFormat> formatNotifier,
  ) async {
    try {
      const typeGroup = XTypeGroup(
        label: '开放离线地图包',
        extensions: <String>['mbtiles', 'pmtiles', 'zip'],
      );
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      final inferred = OfflineMapPackFormatText.fromFileName(file.name);
      if (nameController.text.trim().isEmpty ||
          nameController.text.trim() == '开放离线地图包') {
        nameController.text = file.name;
      }
      pathController.text = file.path.isEmpty ? file.name : file.path;
      formatNotifier.value = inferred;
      if (inferred == OfflineMapPackFormat.unknown) {
        if (!context.mounted) return;
        _showMessage(context, '已选择文件，但格式未识别，请确认是否为合规开放离线包');
      }
    } catch (_) {
      if (!context.mounted) return;
      _showMessage(context, '当前平台无法打开文件选择器，可手动填写离线包路径或来源');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.map_outlined,
                color: AppColors.primary,
              ),
              title: Text(settings.offlinePackName ?? '未导入开放离线底图'),
              subtitle: Text(
                settings.hasOfflinePack
                    ? '${settings.offlinePackFormat.label} · ${settings.offlinePackPath ?? '未记录路径'}\n${settings.offlinePackStatus}'
                    : settings.offlinePackStatus,
              ),
            ),
            if (settings.offlinePackName != null) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onOfflinePackCleared,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('清除登记'),
                ),
              ),
            ],
            const Divider(height: 16),
            _OfflineSourceRow(
              name: '开放离线底图',
              status: '推荐方向：MBTiles / PMTiles / 合规离线瓦片',
              actionLabel: '登记',
              onPressed: () => _showRegisterSheet(context),
            ),
            _OfflineSourceRow(
              name: '高德地图',
              status: '需移动端 SDK、Key 与平台授权；不能在 Web 预览直接下载离线包。',
              actionLabel: '说明',
              onPressed: () => _showMessage(
                context,
                '高德离线能力需按高德移动端 SDK 能力专项接入，当前不下载私有瓦片。',
              ),
            ),
            _OfflineSourceRow(
              name: 'Google Maps',
              status: '不能把 Google 瓦片缓存为第三方 App 离线底图。',
              actionLabel: '说明',
              onPressed: () => _showMessage(
                context,
                'Google 离线地图不作为 App 内离线底图来源；后续采用开放地图离线包。',
              ),
            ),
            _OfflineSourceRow(
              name: 'Apple Maps',
              status: '系统离线地图不可作为 App 内部可导入底图包。',
              actionLabel: '说明',
              onPressed: () => _showMessage(
                context,
                'Apple Maps 离线地图属于系统地图能力，当前不能下载进应用作为底图包。',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineSourceRow extends StatelessWidget {
  const _OfflineSourceRow({
    required this.name,
    required this.status,
    required this.actionLabel,
    required this.onPressed,
  });

  final String name;
  final String status;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            onPressed: onPressed,
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _OfflinePackFormatBanner extends StatelessWidget {
  const _OfflinePackFormatBanner({required this.format});

  final OfflineMapPackFormat format;

  @override
  Widget build(BuildContext context) {
    final color = format == OfflineMapPackFormat.unknown
        ? AppColors.warning
        : AppColors.primary;
    final message = switch (format) {
      OfflineMapPackFormat.mbtiles => '已识别 MBTiles，适合作为离线栅格底图包。',
      OfflineMapPackFormat.pmtiles => '已识别 PMTiles，适合作为单文件开放离线底图。',
      OfflineMapPackFormat.tileArchive => '已识别压缩瓦片包，后续需解包或接入瓦片读取器。',
      OfflineMapPackFormat.unknown =>
        '尚未识别格式，可选择 .mbtiles / .pmtiles / .zip 文件。',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.5),
      ),
      child: Row(
        children: [
          Icon(Icons.verified_outlined, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _PrivacyNotice extends StatelessWidget {
  const _PrivacyNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.memoryMapTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.divider, width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.privacy_tip_outlined, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '维护模式只管理功能开关、地图模式、攻略内容源和诊断状态；不提供用户列表，也不读取照片内容或攻略正文。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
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
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(label),
        trailing: Text(
          value,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
    );
  }
}
