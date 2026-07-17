import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/photo_duplicate_service.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../../../../shared/widgets/travel_image.dart';

class PhotoDuplicateCleanupPage extends ConsumerStatefulWidget {
  const PhotoDuplicateCleanupPage({super.key});

  @override
  ConsumerState<PhotoDuplicateCleanupPage> createState() =>
      _PhotoDuplicateCleanupPageState();
}

class _PhotoDuplicateCleanupPageState
    extends ConsumerState<PhotoDuplicateCleanupPage> {
  final _service = const PhotoDuplicateService();
  final Map<String, String> _keepByGroup = {};
  List<PhotoDuplicateGroup> _groups = const [];
  bool _scanning = true;
  int _current = 0;
  int _total = 0;
  String _fileName = '';

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _current = 0;
      _total = 0;
      _fileName = '';
    });
    final groups = await _service.scan(
      ref.read(photoRepositoryProvider),
      onProgress: (current, total, fileName) {
        if (!mounted) return;
        setState(() {
          _current = current;
          _total = total;
          _fileName = fileName;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _scanning = false;
      _keepByGroup
        ..clear()
        ..addEntries(
          groups.map((group) => MapEntry(group.id, group.recommendedKeepId)),
        );
    });
  }

  Future<void> _deleteOthers(PhotoDuplicateGroup group) async {
    final keepId = _keepByGroup[group.id] ?? group.recommendedKeepId;
    final deleting = group.photos.where((photo) => photo.id != keepId).toList();
    if (deleting.isEmpty) return;
    final repository = ref.read(photoRepositoryProvider);
    final deletionImpact = repository.deletionImpactFor(
      deleting.map((photo) => photo.id),
    );
    final footprintCount = deletionImpact.footprintIds.length;
    final tripCount = deletionImpact.tripIds.length;
    final impact = [
      if (footprintCount > 0) '$footprintCount 个足迹',
      if (tripCount > 0) '$tripCount 个行程关联',
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除重复项'),
        content: Text(
          '将保留 1 张，并从 Travel Mate 删除 ${deleting.length} 条重复照片记录。'
          '${impact.isEmpty ? '' : '会清理 ${impact.join('、')}。'}\n\n'
          '只会删除无人引用的 App 私有副本，不会删除系统相册或 Finder 原图。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除重复项'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await repository.deleteMany(deleting.map((photo) => photo.id));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已删除 ${deleting.length} 条重复照片记录')));
    await _scan();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('清理重复照片'),
        actions: [
          IconButton(
            onPressed: _scanning ? null : _scan,
            tooltip: '重新扫描',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _scanning
          ? _ScanProgress(current: _current, total: _total, fileName: _fileName)
          : _groups.isEmpty
              ? const EmptyView(
                  icon: Icons.verified_outlined,
                  title: '没有发现重复照片',
                  subtitle: '已检查内容哈希、相册标识、来源信息和照片元数据',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: _groups.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 14),
                  itemBuilder: (_, index) => _DuplicateGroupCard(
                    group: _groups[index],
                    keepId: _keepByGroup[_groups[index].id] ??
                        _groups[index].recommendedKeepId,
                    onKeepChanged: (id) {
                      setState(() => _keepByGroup[_groups[index].id] = id);
                    },
                    onDeleteOthers: () => _deleteOthers(_groups[index]),
                  ),
                ),
    );
  }
}

class _ScanProgress extends StatelessWidget {
  const _ScanProgress({
    required this.current,
    required this.total,
    required this.fileName,
  });

  final int current;
  final int total;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final progress = total == 0 ? null : current / total;
    return Center(
      child: SizedBox(
        width: 440,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('正在扫描 Travel Mate 照片库'),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 10),
                Text(total == 0 ? '准备中...' : '$current / $total'),
                if (fileName.isNotEmpty)
                  Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  const _DuplicateGroupCard({
    required this.group,
    required this.keepId,
    required this.onKeepChanged,
    required this.onDeleteOthers,
  });

  final PhotoDuplicateGroup group;
  final String keepId;
  final ValueChanged<String> onKeepChanged;
  final VoidCallback onDeleteOthers;

  @override
  Widget build(BuildContext context) {
    final strong = group.confidence == PhotoDuplicateConfidence.strong;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  strong ? Icons.verified_outlined : Icons.help_outline,
                  color: strong ? AppColors.success : AppColors.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    strong
                        ? '强重复 · ${group.photos.length} 张'
                        : '疑似重复 · ${group.photos.length} 张（需仔细确认）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              group.reasons.take(4).join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            for (final photo in group.photos)
              Semantics(
                selected: photo.id == keepId,
                button: true,
                label: '保留 ${photo.originalFileName ?? photo.id}',
                child: ListTile(
                  leading: Icon(
                    photo.id == keepId
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: photo.id == keepId ? AppColors.primary : null,
                  ),
                  title: _DuplicatePhotoRow(
                    photo: photo,
                    recommended: photo.id == group.recommendedKeepId,
                  ),
                  contentPadding: EdgeInsets.zero,
                  onTap: () => onKeepChanged(photo.id),
                ),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: onDeleteOthers,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text('保留 1 张，删除 ${group.photos.length - 1} 张'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicatePhotoRow extends StatelessWidget {
  const _DuplicatePhotoRow({required this.photo, required this.recommended});

  final Photo photo;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (photo.hasGps) '有 GPS',
      if (photo.captureTime.isKnown) photo.captureTime.label,
      if (photo.footprintId != null) '已关联足迹',
      if (photo.tripId != null) '已关联行程',
      if (photo.width != null && photo.height != null)
        '${photo.width}×${photo.height}',
    ];
    return Row(
      children: [
        TravelImage(
          filePath: photo.path,
          externalPhotoUnavailable: photo.isExternalUnavailable,
          width: 72,
          height: 72,
          borderRadius: BorderRadius.circular(8),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                photo.originalFileName ?? _fileName(photo.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                details.isEmpty ? '元数据较少' : details.join(' · '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (recommended)
                Text(
                  '建议保留',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: AppColors.success,
                        fontWeight: FontWeight.w600,
                      ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _fileName(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }
}
