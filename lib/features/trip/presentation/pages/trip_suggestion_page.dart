import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/trip_suggestion_dismissal_store.dart';
import '../../../../core/services/trip_suggestion_review_service.dart';
import '../../../../core/services/trip_suggestion_service.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/trip.dart';
import '../../../../shared/widgets/empty_view.dart';

/// Reviews local trip suggestions. This page never creates a trip until the
/// user selects footprints and taps the explicit confirmation action.
class TripSuggestionPage extends ConsumerStatefulWidget {
  const TripSuggestionPage({super.key});

  @override
  ConsumerState<TripSuggestionPage> createState() => _TripSuggestionPageState();
}

class _TripSuggestionPageState extends ConsumerState<TripSuggestionPage> {
  static const _suggestionService = TripSuggestionService();
  static const _commitService = TripSuggestionCommitService();

  late final TripSuggestionDismissalStore _dismissalStore;
  Set<String> _ignoredIds = <String>{};
  String? _creatingSuggestionId;

  @override
  void initState() {
    super.initState();
    _dismissalStore = TripSuggestionDismissalStore(
      ref.read(databaseServiceProvider).settings,
    );
    _ignoredIds = _dismissalStore.ignoredIds;
  }

  Future<void> _ignore(TripSuggestion suggestion) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('忽略这条旅行建议？'),
        content: Text(
          '将隐藏“${suggestion.defaultTitle}”。不会删除或修改其中的照片、足迹和已有行程，之后可在本页恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('忽略建议'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _dismissalStore.ignore(suggestion.id);
    if (!mounted) return;
    setState(() => _ignoredIds = _dismissalStore.ignoredIds);
  }

  Future<void> _restoreIgnored() async {
    await _dismissalStore.restoreAll();
    if (!mounted) return;
    setState(() => _ignoredIds = <String>{});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复忽略的旅行建议')),
    );
  }

  Future<void> _review(
    TripSuggestion suggestion,
    List<Footprint> footprints,
    List<Trip> trips,
  ) async {
    final confirmation = await showDialog<TripSuggestionConfirmation>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _TripSuggestionReviewDialog(
        suggestion: suggestion,
        footprints: footprints,
        existingTrips: trips,
      ),
    );
    if (confirmation == null || !mounted) return;
    await _createTrip(suggestion, confirmation);
  }

  Future<void> _createTrip(
    TripSuggestion suggestion,
    TripSuggestionConfirmation confirmation,
  ) async {
    if (_creatingSuggestionId != null) return;
    setState(() => _creatingSuggestionId = suggestion.id);
    try {
      final repository = ref.read(tripRepositoryProvider);
      final created = await _commitService.createConfirmedTrip(
        confirmation: confirmation,
        tripRepository: repository,
      );
      await _dismissalStore.ignore(suggestion.id);
      ref.invalidate(tripRepositoryProvider);
      ref.invalidate(footprintRepositoryProvider);
      ref.invalidate(photoRepositoryProvider);
      if (!mounted) return;
      setState(() {
        _ignoredIds = _dismissalStore.ignoredIds;
        _creatingSuggestionId = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已创建“${confirmation.title}”，并关联 ${confirmation.footprintIds.length} 个足迹',
          ),
        ),
      );
      await context.push('${RouteNames.tripDetail}/${created.id}');
    } catch (error) {
      if (!mounted) return;
      setState(() => _creatingSuggestionId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('创建行程失败：$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final trips = ref.watch(tripRepositoryProvider).getAll();
    final allSuggestions = _suggestionService.buildSuggestions(
      footprints,
      existingTrips: trips,
    );
    final suggestions = allSuggestions
        .where((item) => !_ignoredIds.contains(item.id))
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('旅行建议'),
        actions: [
          if (_ignoredIds.isNotEmpty)
            IconButton(
              onPressed: _creatingSuggestionId == null ? _restoreIgnored : null,
              tooltip: '恢复忽略的建议',
              icon: const Icon(Icons.restore),
            ),
        ],
      ),
      body: suggestions.isEmpty
          ? EmptyView(
              icon: Icons.auto_awesome_outlined,
              title: allSuggestions.isEmpty ? '暂未发现旅行建议' : '旅行建议已全部忽略',
              subtitle: allSuggestions.isEmpty
                  ? '至少需要 2 个时间接近、GPS 距离合理且尚未加入行程的足迹。仅年份和时间未知记录不会被自动归组。'
                  : '忽略建议不会修改任何足迹；需要时可以恢复后重新整理。',
              action: allSuggestions.isEmpty
                  ? null
                  : OutlinedButton.icon(
                      onPressed: _restoreIgnored,
                      icon: const Icon(Icons.restore),
                      label: const Text('恢复忽略的建议'),
                    ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const _SuggestionPrivacyNotice(),
                const SizedBox(height: 12),
                for (final suggestion in suggestions) ...[
                  _SuggestionCard(
                    suggestion: suggestion,
                    creating: _creatingSuggestionId == suggestion.id,
                    disabled: _creatingSuggestionId != null,
                    onIgnore: () => _ignore(suggestion),
                    onReview: () => _review(suggestion, footprints, trips),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }
}

class _SuggestionPrivacyNotice extends StatelessWidget {
  const _SuggestionPrivacyNotice();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.privacy_tip_outlined),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '建议仅在本机根据真实旅行时间、GPS 距离和已保存地区生成。不会上传照片，也不会自动创建或修改正式行程。',
            ),
          ),
        ],
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.suggestion,
    required this.creating,
    required this.disabled,
    required this.onIgnore,
    required this.onReview,
  });

  final TripSuggestion suggestion;
  final bool creating;
  final bool disabled;
  final VoidCallback onIgnore;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.route_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        suggestion.defaultTitle,
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${suggestion.footprintIds.length} 个足迹 · ${suggestion.timeLabel}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (suggestion.placeSequence.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                suggestion.placeSequence.join(' → '),
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
            if (suggestion.unorderedPlaces.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.calendar_view_month_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '仅知年月，未推断顺序：${suggestion.unorderedPlaces.join('、')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            if (suggestion.reasons.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                suggestion.reasons.first,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: disabled ? null : onIgnore,
                  child: const Text('忽略'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: disabled ? null : onReview,
                  icon: creating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.tune),
                  label: Text(creating ? '正在创建' : '查看和整理'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TripSuggestionReviewDialog extends StatefulWidget {
  const _TripSuggestionReviewDialog({
    required this.suggestion,
    required this.footprints,
    required this.existingTrips,
  });

  final TripSuggestion suggestion;
  final List<Footprint> footprints;
  final List<Trip> existingTrips;

  @override
  State<_TripSuggestionReviewDialog> createState() =>
      _TripSuggestionReviewDialogState();
}

class _TripSuggestionReviewDialogState
    extends State<_TripSuggestionReviewDialog> {
  static const _reviewService = TripSuggestionReviewService();

  late final TextEditingController _titleController;
  late final Set<String> _selectedIds;
  DateTimeRange? _explicitRange;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(
      text: widget.suggestion.defaultTitle,
    );
    _selectedIds = widget.suggestion.footprintIds.toSet();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  List<Footprint> get _selectedFootprints {
    return widget.footprints
        .where((item) => _selectedIds.contains(item.id))
        .toList(growable: false);
  }

  bool get _requiresExplicitRange =>
      _reviewService.requiresExplicitDateRange(_selectedFootprints);

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: _explicitRange,
      helpText: '确认真实行程日期',
      saveText: '使用此日期范围',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _explicitRange = picked;
      _errorText = null;
    });
  }

  void _confirm() {
    try {
      final confirmation = _reviewService.confirm(
        suggestion: widget.suggestion,
        currentFootprints: widget.footprints,
        selectedFootprintIds: _selectedIds,
        title: _titleController.text,
        existingTrips: widget.existingTrips,
        explicitStartDate: _explicitRange?.start,
        explicitEndDate: _explicitRange?.end,
      );
      Navigator.of(context).pop(confirmation);
    } on TripSuggestionReviewException catch (error) {
      setState(() => _errorText = error.error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final byId = <String, Footprint>{
      for (final footprint in widget.footprints) footprint.id: footprint,
    };
    final candidates = widget.suggestion.footprintIds
        .map((id) => byId[id])
        .whereType<Footprint>()
        .toList(growable: false);
    final knownRange = _knownDateRange(_selectedFootprints);

    return AlertDialog(
      title: const Text('整理旅行建议'),
      content: SizedBox(
        width: 640,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: '行程名称',
                    hintText: '例如：云南旅行',
                  ),
                  onChanged: (_) => setState(() => _errorText = null),
                ),
                const SizedBox(height: 16),
                Text(
                  '选择足迹（${_selectedIds.length} / ${candidates.length}）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final footprint in candidates)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _selectedIds.contains(footprint.id),
                    onChanged: (selected) {
                      setState(() {
                        if (selected ?? false) {
                          _selectedIds.add(footprint.id);
                        } else {
                          _selectedIds.remove(footprint.id);
                        }
                        _errorText = null;
                      });
                    },
                    title: Text(_displayName(footprint)),
                    subtitle: Text(_footprintSubtitle(footprint)),
                    secondary: Icon(
                      footprint.visitTime.precision == TimePrecision.yearMonth
                          ? Icons.calendar_view_month_outlined
                          : Icons.schedule_outlined,
                    ),
                  ),
                const Divider(height: 24),
                Text('行程日期', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (_requiresExplicitRange) ...[
                  Text(
                    '所选足迹包含仅年月记录。Travel Mate 不会用某月 1 日或导入时间代替，请由你确认真实日期范围。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _pickDateRange,
                    icon: const Icon(Icons.date_range_outlined),
                    label: Text(
                      _explicitRange == null
                          ? '选择真实日期范围（必填）'
                          : '${_formatDate(_explicitRange!.start)} → ${_formatDate(_explicitRange!.end)}',
                    ),
                  ),
                ] else if (knownRange != null)
                  Text(
                    '根据所选足迹的真实日期：${_formatDate(knownRange.start)} → ${_formatDate(knownRange.end)}',
                  )
                else
                  const Text('所选足迹没有可确认的真实日期'),
                if (_errorText != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: _confirm,
          icon: const Icon(Icons.check),
          label: const Text('确认创建行程'),
        ),
      ],
    );
  }

  DateTimeRange? _knownDateRange(Iterable<Footprint> selected) {
    final list = selected.where((item) {
      return item.visitTime.precision == TimePrecision.date ||
          item.visitTime.precision == TimePrecision.exact;
    }).toList()
      ..sort((a, b) => _knownDate(a).compareTo(_knownDate(b)));
    if (list.isEmpty) return null;
    return DateTimeRange(
      start: _knownDate(list.first),
      end: _knownDate(list.last),
    );
  }

  DateTime _knownDate(Footprint footprint) {
    final time = footprint.visitTime;
    if (time.precision == TimePrecision.exact) {
      final exact = time.exact!;
      return DateTime(exact.year, exact.month, exact.day);
    }
    return DateTime(time.year!, time.month!, time.day!);
  }

  String _displayName(Footprint footprint) {
    final name = footprint.name.trim();
    if (name.isNotEmpty &&
        name != '照片足迹' &&
        !RegExp(r'^旅行照片\s*\d+$').hasMatch(name)) {
      return name;
    }
    if (footprint.placeName?.trim().isNotEmpty ?? false) {
      return footprint.placeName!.trim();
    }
    return footprint.city?.trim().isNotEmpty == true
        ? footprint.city!.trim()
        : '未命名足迹';
  }

  String _footprintSubtitle(Footprint footprint) {
    final locations = <String>{
      if (footprint.country?.trim().isNotEmpty ?? false)
        footprint.country!.trim(),
      if ((footprint.administrativeArea ?? footprint.region)
              ?.trim()
              .isNotEmpty ??
          false)
        (footprint.administrativeArea ?? footprint.region)!.trim(),
      if (footprint.city?.trim().isNotEmpty ?? false) footprint.city!.trim(),
    }.join(' · ');
    final orderStatus = footprint.visitTime.precision == TimePrecision.yearMonth
        ? '仅年月，未推断顺序'
        : '按真实日期排序';
    return [
      if (locations.isNotEmpty) locations,
      footprint.visitTime.label,
      orderStatus,
    ].join(' · ');
  }

  String _formatDate(DateTime value) {
    String twoDigits(int part) => part.toString().padLeft(2, '0');
    return '${value.year}-${twoDigits(value.month)}-${twoDigits(value.day)}';
  }
}
