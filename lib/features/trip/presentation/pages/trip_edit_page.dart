import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_theme_tokens.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../data/models/trip.dart';
import '../../../../data/models/trip_memory_palette.dart';

/// 行程创建 / 编辑
class TripEditPage extends ConsumerStatefulWidget {
  const TripEditPage({super.key, this.tripId});

  final String? tripId;

  @override
  ConsumerState<TripEditPage> createState() => _TripEditPageState();
}

class _TripEditPageState extends ConsumerState<TripEditPage> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _destCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  Trip? _existingTrip;
  DateTime _start = DateTime.now();
  DateTime _end = DateTime.now().add(const Duration(days: 2));
  TripStatus _status = TripStatus.planning;
  TripMemoryPalette _memoryPalette = TripMemoryPalette.defaultPalette;
  final List<String> _destinations = [];

  bool get _isEditing => _existingTrip != null;

  @override
  void initState() {
    super.initState();
    final tripId = widget.tripId;
    if (tripId == null) return;
    final trip = ref.read(tripRepositoryProvider).getById(tripId);
    if (trip == null) return;
    _existingTrip = trip;
    _titleCtrl.text = trip.title;
    _descCtrl.text = trip.description ?? '';
    _budgetCtrl.text = trip.budget == null ? '' : trip.budget.toString();
    _start = trip.startDate;
    _end = trip.endDate;
    _status = trip.status;
    _memoryPalette = trip.memoryPalette;
    _destinations.addAll(trip.destinations);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _destCtrl.dispose();
    _budgetCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_titleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入行程标题')),
      );
      return;
    }
    final repo = ref.read(tripRepositoryProvider);
    final description = _descCtrl.text.trim();
    final budget = double.tryParse(_budgetCtrl.text);
    final base = _existingTrip;
    final trip = Trip(
      id: base?.id ?? '',
      title: _titleCtrl.text.trim(),
      startDate: _start,
      endDate: _end,
      cover: base?.cover,
      description: description.isEmpty ? null : description,
      destinations: List<String>.from(_destinations),
      footprintIds: base?.footprintIds ?? const [],
      guideId: base?.guideId,
      status: _status,
      budget: budget,
      currency: base?.currency ?? 'CNY',
      memoryPalette: _memoryPalette,
      createdAt: base?.createdAt,
    );
    if (base == null) {
      await repo.create(trip);
    } else {
      await repo.update(trip);
    }
    ref.invalidate(tripRepositoryProvider);
    if (mounted) context.pop();
  }

  Future<void> _pickDateRange() async {
    final res = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _start, end: _end),
    );
    if (res != null) {
      setState(() {
        _start = res.start;
        _end = res.end;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? '编辑行程' : '新建行程'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(labelText: '标题'),
          ),
          const SizedBox(height: 16),
          InkWell(
            onTap: _pickDateRange,
            child: InputDecorator(
              decoration: const InputDecoration(labelText: '日期'),
              child: Text(
                '${_start.toString().substring(0, 10)}  →  '
                '${_end.toString().substring(0, 10)}',
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              for (final s in TripStatus.values)
                ChoiceChip(
                  label: Text(_name(s)),
                  selected: _status == s,
                  onSelected: (_) => setState(() => _status = s),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _destCtrl,
                  decoration: const InputDecoration(
                    labelText: '目的地',
                    hintText: '如：北京、上海',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: () {
                  final v = _destCtrl.text.trim();
                  if (v.isEmpty) return;
                  setState(() {
                    _destinations.add(v);
                    _destCtrl.clear();
                  });
                },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          if (_destinations.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (var i = 0; i < _destinations.length; i++)
                  InputChip(
                    label: Text(_destinations[i]),
                    onDeleted: () => setState(() => _destinations.removeAt(i)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _budgetCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '预算（可选）',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 16),
          _MemoryPaletteSection(
            current: _memoryPalette,
            onChanged: (palette) => setState(() => _memoryPalette = palette),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _descCtrl,
            maxLines: 4,
            decoration: const InputDecoration(labelText: '描述'),
          ),
        ],
      ),
    );
  }

  String _name(TripStatus s) => switch (s) {
        TripStatus.planning => '计划中',
        TripStatus.ongoing => '进行中',
        TripStatus.finished => '已完成',
      };
}

class _MemoryPaletteSection extends StatelessWidget {
  const _MemoryPaletteSection({
    required this.current,
    required this.onChanged,
  });

  final TripMemoryPalette current;
  final ValueChanged<TripMemoryPalette> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.surface,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.palette_outlined,
                  color: colors.accentGraphic(current.primary),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  '回忆颜色',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                Text(
                  current.name,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '用于这趟旅行的路线、标签、行程卡片和分享海报。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final palette in TripMemoryPalette.presets)
                  _PaletteChoice(
                    palette: palette,
                    selected: palette.id == current.id,
                    onTap: () => onChanged(palette),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '自定义主色',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final palette in _customPalettes)
                  _CustomColorChoice(
                    palette: palette,
                    selected: palette.id == current.id,
                    onTap: () => onChanged(palette),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.softTint(current.primary, alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colors
                      .accentGraphic(current.primary)
                      .withValues(alpha: 0.32),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.photo_filter_outlined,
                    color: colors.accentGraphic(current.primary),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '从代表照片自动提取色调将在下一版接入，当前先用预设色盘验证体验。',
                      style: Theme.of(context).textTheme.bodySmall,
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

const _customPalettes = [
  TripMemoryPalette(
    id: 'custom_pine',
    name: '自选松绿',
    primaryValue: 0xFF4F7A67,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFEFF5F0,
    routeValue: 0xFF7DA9C4,
  ),
  TripMemoryPalette(
    id: 'custom_ocean',
    name: '自选海蓝',
    primaryValue: 0xFF4E86A6,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFEEF6FA,
    routeValue: 0xFF6B9080,
  ),
  TripMemoryPalette(
    id: 'custom_sunset',
    name: '自选暮橙',
    primaryValue: 0xFFD77954,
    secondaryValue: 0xFFE6B85C,
    surfaceValue: 0xFFFFF1E8,
    routeValue: 0xFF9AA6B2,
  ),
  TripMemoryPalette(
    id: 'custom_rose',
    name: '自选玫粉',
    primaryValue: 0xFFC96C85,
    secondaryValue: 0xFFE2C275,
    surfaceValue: 0xFFFFF1F4,
    routeValue: 0xFF7DA9C4,
  ),
  TripMemoryPalette(
    id: 'custom_lavender',
    name: '自选淡紫',
    primaryValue: 0xFF8C7AA9,
    secondaryValue: 0xFFD5C36B,
    surfaceValue: 0xFFF5F1FA,
    routeValue: 0xFF7DA9C4,
  ),
  TripMemoryPalette(
    id: 'custom_ink',
    name: '自选墨蓝',
    primaryValue: 0xFF3F526A,
    secondaryValue: 0xFFD5A76C,
    surfaceValue: 0xFFF0F2F5,
    routeValue: 0xFFE07A5F,
  ),
];

class _PaletteChoice extends StatelessWidget {
  const _PaletteChoice({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final TripMemoryPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.accentGraphic(palette.primary);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        width: 102,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected
              ? colors.softTint(palette.primary, alpha: 0.12)
              : colors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? accent : colors.outline,
            width: selected ? 1.4 : 0.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ColorDot(color: palette.primary),
                _ColorDot(color: palette.secondary),
                _ColorDot(color: palette.route),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              palette.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: selected ? accent : colors.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 16,
      height: 16,
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: colors.surface, width: 1.5),
      ),
    );
  }
}

class _CustomColorChoice extends StatelessWidget {
  const _CustomColorChoice({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final TripMemoryPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: palette.name,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: palette.primary,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? colors.onSurface : colors.surface,
              width: selected ? 2 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: palette.primary.withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: selected
              ? Icon(
                  Icons.check,
                  color: readableForeground(palette.primary),
                  size: 16,
                )
              : null,
        ),
      ),
    );
  }
}
