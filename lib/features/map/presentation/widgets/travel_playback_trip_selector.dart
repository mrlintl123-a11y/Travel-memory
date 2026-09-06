import 'package:flutter/material.dart';

class TravelPlaybackTripOption {
  const TravelPlaybackTripOption({
    required this.tripId,
    required this.title,
    required this.playableCount,
    required this.excludedCount,
    required this.enabled,
  });

  final String tripId;
  final String title;
  final int playableCount;
  final int excludedCount;
  final bool enabled;
}

Future<String?> showTravelPlaybackTripSelector({
  required BuildContext context,
  required List<TravelPlaybackTripOption> options,
}) {
  final narrow = MediaQuery.sizeOf(context).width < 600;
  if (narrow) {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.72,
        child: TravelPlaybackTripSelector(options: options),
      ),
    );
  }
  return showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
        child: TravelPlaybackTripSelector(options: options),
      ),
    ),
  );
}

class TravelPlaybackTripSelector extends StatelessWidget {
  const TravelPlaybackTripSelector({
    super.key,
    required this.options,
  });

  final List<TravelPlaybackTripOption> options;

  @override
  Widget build(BuildContext context) {
    final hasPlayable = options.any((option) => option.enabled);
    final hasExcluded = options.any((option) => option.excludedCount > 0);
    var assignedAutofocus = false;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '选择回放行程',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  constraints:
                      const BoxConstraints.tightFor(width: 48, height: 48),
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (!hasPlayable) ...[
              const Text(
                '没有可回放的行程。行程至少需要 2 条有日期和位置的足迹。',
                key: ValueKey('playback_no_eligible_trip'),
              ),
              const SizedBox(height: 8),
            ],
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: options.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final option = options[index];
                  final autofocus = option.enabled && !assignedAutofocus;
                  if (autofocus) assignedAutofocus = true;
                  return _TripOptionTile(
                    option: option,
                    autofocus: autofocus,
                    onSelected: () => Navigator.pop(context, option.tripId),
                  );
                },
              ),
            ),
            if (hasExcluded) ...[
              const SizedBox(height: 8),
              const Text(
                '部分仅记录年份、月份或未知时间的足迹不会自动参与回放，但仍可手动查看。',
                key: ValueKey('playback_excluded_hint'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TripOptionTile extends StatelessWidget {
  const _TripOptionTile({
    required this.option,
    required this.autofocus,
    required this.onSelected,
  });

  final TravelPlaybackTripOption option;
  final bool autofocus;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final countLabel = option.excludedCount == 0
        ? '${option.playableCount} 个可回放'
        : '${option.playableCount} 个可回放 · ${option.excludedCount} 个不参与';
    final semanticsLabel = option.playableCount < 2
        ? '${option.title}，只有 ${option.playableCount} 个可回放记录，无法开始回放'
        : '${option.title}，${option.playableCount} 个可回放记录，'
            '${option.excludedCount} 个记录不参与回放';
    return Semantics(
      button: true,
      enabled: option.enabled,
      label: semanticsLabel,
      child: ExcludeSemantics(
        child: ListTile(
          key: ValueKey('playback_trip_${option.tripId}'),
          autofocus: autofocus,
          enabled: option.enabled,
          minVerticalPadding: 12,
          title: Text(
            option.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            option.playableCount < 2
                ? '$countLabel · 至少需要 2 个可回放记录'
                : countLabel,
          ),
          trailing: const Icon(Icons.play_circle_outline),
          onTap: option.enabled ? onSelected : null,
        ),
      ),
    );
  }
}
