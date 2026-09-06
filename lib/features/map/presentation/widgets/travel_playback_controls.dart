import 'package:flutter/material.dart';

import '../../../../core/services/travel_playback_models.dart';
import '../models/travel_playback_state.dart';
import 'travel_playback_disclaimer.dart';

class TravelPlaybackControls extends StatelessWidget {
  const TravelPlaybackControls({
    super.key,
    required this.state,
    required this.navigationCurrentId,
    required this.tripTitle,
    required this.onPrevious,
    required this.onTogglePlayback,
    required this.onNext,
    required this.onStop,
    required this.onSpeedChanged,
    required this.onClose,
  });

  final TravelPlaybackState state;
  final String? navigationCurrentId;
  final String tripTitle;
  final VoidCallback? onPrevious;
  final VoidCallback onTogglePlayback;
  final VoidCallback? onNext;
  final VoidCallback onStop;
  final ValueChanged<TravelPlaybackSpeed> onSpeedChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final compact = constraints.maxWidth < 560 || textScale > 1.25;
        final currentIndex =
            state.resolveCurrentPlaybackIndex(navigationCurrentId);
        final progress = currentIndex == null
            ? '— / ${state.playableCount}'
            : '${currentIndex + 1} / ${state.playableCount}';
        final status = _statusLabel(state.status);
        final preview = state.mapMode == TravelPlaybackMapMode.preview;
        final headerLabel = [
          tripTitle,
          if (preview) '预览回放',
          status,
        ].join(' · ');

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: '$headerLabel，进度 $progress',
                    child: ExcludeSemantics(
                      child: Text(
                        '$headerLabel    $progress',
                        key: const ValueKey('playback_status_progress'),
                        maxLines: compact ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const FocusTraversalOrder(
                  order: NumericFocusOrder(7),
                  child: TravelPlaybackDisclaimer(compact: true),
                ),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(6),
                  child: Semantics(
                    button: true,
                    label: '关闭足迹卡片',
                    child: ExcludeSemantics(
                      child: IconButton(
                        key: const ValueKey('playback_close'),
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        tooltip: '关闭',
                        onPressed: onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (currentIndex == null) ...[
              Text(
                '当前记录不参与回放',
                key: const ValueKey('playback_excluded_current'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
            ],
            Wrap(
              spacing: 4,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FocusTraversalOrder(
                  order: const NumericFocusOrder(1),
                  child: _PlaybackButton(
                    key: const ValueKey('playback_previous'),
                    compact: compact,
                    icon: Icons.skip_previous_outlined,
                    label: '上一条',
                    semanticsLabel: '上一条回放足迹',
                    onPressed: onPrevious,
                  ),
                ),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(2),
                  child: _PlaybackButton(
                    key: const ValueKey('playback_toggle'),
                    compact: compact,
                    primary: true,
                    icon: _toggleIcon(state.status),
                    label: _toggleLabel(state.status),
                    semanticsLabel: _toggleSemanticsLabel(state.status),
                    onPressed: onTogglePlayback,
                  ),
                ),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(3),
                  child: _PlaybackButton(
                    key: const ValueKey('playback_next'),
                    compact: compact,
                    icon: Icons.skip_next_outlined,
                    label: '下一条',
                    semanticsLabel: '下一条回放足迹',
                    onPressed: onNext,
                  ),
                ),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(4),
                  child: _PlaybackButton(
                    key: const ValueKey('playback_stop'),
                    compact: compact,
                    icon: Icons.stop_circle_outlined,
                    label: '停止',
                    semanticsLabel: '停止回放',
                    onPressed: onStop,
                  ),
                ),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(5),
                  child: _PlaybackSpeedMenu(
                    speed: state.speed,
                    compact: compact,
                    reduceMotion: state.reduceMotion,
                    onSelected: onSpeedChanged,
                  ),
                ),
              ],
            ),
            if (_pauseNotice(state.pauseReason) case final String notice) ...[
              const SizedBox(height: 4),
              Text(
                notice,
                key: const ValueKey('playback_pause_notice'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        );
      },
    );
  }

  static String _statusLabel(TravelPlaybackStatus status) => switch (status) {
        TravelPlaybackStatus.preparing => '准备中',
        TravelPlaybackStatus.playing => '回放中',
        TravelPlaybackStatus.paused => '已暂停',
        TravelPlaybackStatus.completed => '已完成',
        TravelPlaybackStatus.idle || TravelPlaybackStatus.disposed => '已停止',
      };

  static IconData _toggleIcon(TravelPlaybackStatus status) => switch (status) {
        TravelPlaybackStatus.preparing ||
        TravelPlaybackStatus.playing =>
          Icons.pause_circle_outline,
        TravelPlaybackStatus.paused => Icons.play_circle_outline,
        TravelPlaybackStatus.completed => Icons.replay_circle_filled_outlined,
        TravelPlaybackStatus.idle ||
        TravelPlaybackStatus.disposed =>
          Icons.play_circle_outline,
      };

  static String _toggleLabel(TravelPlaybackStatus status) => switch (status) {
        TravelPlaybackStatus.preparing || TravelPlaybackStatus.playing => '暂停',
        TravelPlaybackStatus.paused => '继续',
        TravelPlaybackStatus.completed => '重播',
        TravelPlaybackStatus.idle || TravelPlaybackStatus.disposed => '开始',
      };

  static String _toggleSemanticsLabel(TravelPlaybackStatus status) =>
      switch (status) {
        TravelPlaybackStatus.preparing ||
        TravelPlaybackStatus.playing =>
          '暂停回放',
        TravelPlaybackStatus.paused => '继续回放',
        TravelPlaybackStatus.completed => '重新回放',
        TravelPlaybackStatus.idle || TravelPlaybackStatus.disposed => '开始回放',
      };

  static String? _pauseNotice(TravelPlaybackPauseReason? reason) =>
      switch (reason) {
        TravelPlaybackPauseReason.dataChanged => '记录已更新，回放已暂停',
        TravelPlaybackPauseReason.cameraFailure => '地图定位未完成，回放已暂停',
        TravelPlaybackPauseReason.currentUnavailable => '当前记录已变化，回放已暂停',
        _ => null,
      };
}

class _PlaybackButton extends StatelessWidget {
  const _PlaybackButton({
    super.key,
    required this.compact,
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
    this.primary = false,
  });

  final bool compact;
  final IconData icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final child = compact
        ? IconButton(
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            tooltip: label,
            onPressed: onPressed,
            icon: Icon(icon),
          )
        : primary
            ? FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(label),
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(label),
              );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticsLabel,
      child: ExcludeSemantics(child: child),
    );
  }
}

class _PlaybackSpeedMenu extends StatelessWidget {
  const _PlaybackSpeedMenu({
    required this.speed,
    required this.compact,
    required this.reduceMotion,
    required this.onSelected,
  });

  final TravelPlaybackSpeed speed;
  final bool compact;
  final bool reduceMotion;
  final ValueChanged<TravelPlaybackSpeed> onSelected;

  @override
  Widget build(BuildContext context) {
    final semanticsLabel =
        '回放速度，当前 ${speed.multiplier == 1 ? '1' : speed.multiplier} 倍';
    return Semantics(
      button: true,
      label: semanticsLabel,
      hint: reduceMotion ? '减少动态效果开启时会降低最快播放速度' : null,
      child: ExcludeSemantics(
        child: PopupMenuButton<TravelPlaybackSpeed>(
          key: const ValueKey('playback_speed'),
          constraints: const BoxConstraints(minWidth: 120),
          tooltip: reduceMotion ? '回放速度；减少动态效果开启时会降低最快播放速度' : '回放速度',
          onSelected: onSelected,
          itemBuilder: (context) => [
            for (final option in TravelPlaybackSpeed.values)
              CheckedPopupMenuItem<TravelPlaybackSpeed>(
                value: option,
                checked: option == speed,
                child: Semantics(
                  selected: option == speed,
                  label: '回放速度 ${option.label}',
                  child: ExcludeSemantics(child: Text(option.label)),
                ),
              ),
          ],
          child: SizedBox(
            width: compact ? 48 : 76,
            height: 48,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (compact)
                  const Icon(Icons.speed_outlined)
                else ...[
                  Text(speed.label),
                  const SizedBox(width: 2),
                  const Icon(Icons.arrow_drop_down),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
