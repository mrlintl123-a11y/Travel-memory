import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../core/services/footprint_navigation_models.dart';
import '../../../../data/models/flexible_time.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/photo.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../controllers/footprint_map_navigation_controller.dart';

/// Accessible, responsive information card for the one current Footprint.
class FootprintInfoCard extends StatelessWidget {
  const FootprintInfoCard({
    super.key,
    required this.footprint,
    required this.navigationResult,
    required this.linkedPhotos,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
    required this.onRetry,
    this.previousTitle,
    this.nextTitle,
    this.tripLabel,
    this.onReturnToCurrent,
    this.playbackHeader,
    this.onPlaybackToggle,
    this.onPlaybackStop,
    this.onPlaybackPrevious,
    this.onPlaybackNext,
  });

  final Footprint? footprint;
  final FootprintNavigationResult navigationResult;
  final List<Photo> linkedPhotos;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onClose;
  final VoidCallback onRetry;
  final String? previousTitle;
  final String? nextTitle;
  final String? tripLabel;
  final VoidCallback? onReturnToCurrent;
  final Widget? playbackHeader;
  final VoidCallback? onPlaybackToggle;
  final VoidCallback? onPlaybackStop;
  final VoidCallback? onPlaybackPrevious;
  final VoidCallback? onPlaybackNext;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fp = footprint;
    final index = navigationResult.currentIndex;
    final total = navigationResult.totalCount;
    final timeGroup = navigationResult.currentTimeGroup;
    final playbackMode = playbackHeader != null;
    final shortcutBindings = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.arrowLeft): playbackMode
          ? () => onPlaybackPrevious?.call()
          : () => onPrevious?.call(),
      const SingleActivator(LogicalKeyboardKey.arrowRight):
          playbackMode ? () => onPlaybackNext?.call() : () => onNext?.call(),
      if (playbackMode && onPlaybackToggle != null)
        const SingleActivator(LogicalKeyboardKey.space): onPlaybackToggle!,
      if (playbackMode && onPlaybackStop != null)
        const SingleActivator(LogicalKeyboardKey.escape): onPlaybackStop!,
    };

    if (index == null || total == 0) return const SizedBox.shrink();

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.58,
        ),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.outline),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(
                alpha: colors.brightness == Brightness.light ? 0.16 : 0.34,
              ),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: CallbackShortcuts(
          bindings: shortcutBindings,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Focus(
              canRequestFocus: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale = MediaQuery.textScalerOf(context).scale(1);
                    final compact =
                        constraints.maxWidth < 560 || textScale > 1.25;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        playbackHeader ??
                            _NavigationHeader(
                              compact: compact,
                              scopeLabel: navigationResult.scope.label,
                              index: index,
                              total: total,
                              timeGroup: timeGroup,
                              previousTitle: previousTitle,
                              nextTitle: nextTitle,
                              onPrevious: onPrevious,
                              onNext: onNext,
                              onClose: onClose,
                            ),
                        const SizedBox(height: 8),
                        Flexible(
                          fit: FlexFit.loose,
                          child: SingleChildScrollView(
                            child: fp == null
                                ? _UnavailableContent(
                                    onRetry: onRetry,
                                    onClose: onClose,
                                  )
                                : _FootprintContent(
                                    footprint: fp,
                                    linkedPhotos: linkedPhotos,
                                    tripLabel: tripLabel,
                                    scopeLabel: navigationResult.scope.label,
                                    compact: compact,
                                    onReturnToCurrent: onReturnToCurrent,
                                    onClose: onClose,
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationHeader extends StatelessWidget {
  const _NavigationHeader({
    required this.compact,
    required this.scopeLabel,
    required this.index,
    required this.total,
    required this.timeGroup,
    required this.previousTitle,
    required this.nextTitle,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final bool compact;
  final String scopeLabel;
  final int index;
  final int total;
  final FootprintNavigationTimeGroup? timeGroup;
  final String? previousTitle;
  final String? nextTitle;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final position = '${index + 1} / $total';
    final timeLabel = _timeGroupLabel(timeGroup);
    final announcement =
        '当前足迹，第 ${index + 1} 个，共 $total 个；范围：$scopeLabel；$timeLabel';
    final scope = _DebouncedNavigationSemantics(
      label: announcement,
      child: Text(
        '$scopeLabel · $position · $timeLabel',
        maxLines: compact ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
      ),
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusTraversalOrder(
          order: const NumericFocusOrder(1),
          child: _NavigationButton(
            compact: compact,
            icon: Icons.chevron_left,
            label: '上一条',
            semanticsLabel: onPrevious == null
                ? '上一个足迹，不可用；当前是第一项'
                : '上一个足迹，${previousTitle ?? '未命名足迹'}，'
                    '第 $index 个，共 $total 个',
            onPressed: onPrevious,
          ),
        ),
        const SizedBox(width: 4),
        FocusTraversalOrder(
          order: const NumericFocusOrder(2),
          child: _NavigationButton(
            compact: compact,
            icon: Icons.chevron_right,
            label: '下一条',
            semanticsLabel: onNext == null
                ? '下一个足迹，不可用；当前是最后一项'
                : '下一个足迹，${nextTitle ?? '未命名足迹'}，'
                    '第 ${index + 2} 个，共 $total 个',
            onPressed: onNext,
          ),
        ),
        const SizedBox(width: 4),
        FocusTraversalOrder(
          order: const NumericFocusOrder(5),
          child: Semantics(
            button: true,
            label: '关闭足迹信息卡',
            child: IconButton(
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
      ],
    );
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          scope,
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: buttons),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: scope),
        const SizedBox(width: 8),
        buttons,
      ],
    );
  }

  static String _timeGroupLabel(FootprintNavigationTimeGroup? group) {
    return switch (group) {
      FootprintNavigationTimeGroup.dated => '日期明确',
      FootprintNavigationTimeGroup.partialDate => '日期不完整',
      FootprintNavigationTimeGroup.unknown || null => '时间未知',
    };
  }
}

class _NavigationButton extends StatelessWidget {
  const _NavigationButton({
    required this.compact,
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
  });

  final bool compact;
  final IconData icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticsLabel,
      child: ExcludeSemantics(
        child: compact
            ? IconButton(
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                tooltip: label,
                onPressed: onPressed,
                icon: Icon(icon),
              )
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(label),
              ),
      ),
    );
  }
}

class _FootprintContent extends StatelessWidget {
  const _FootprintContent({
    required this.footprint,
    required this.linkedPhotos,
    required this.tripLabel,
    required this.scopeLabel,
    required this.compact,
    required this.onReturnToCurrent,
    required this.onClose,
  });

  final Footprint footprint;
  final List<Photo> linkedPhotos;
  final String? tripLabel;
  final String scopeLabel;
  final bool compact;
  final VoidCallback? onReturnToCurrent;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final firstPhoto = linkedPhotos.isEmpty ? null : linkedPhotos.first;
    final catalogItem = const FootprintCatalogService().buildItem(
      footprint,
      linkedPhotos: linkedPhotos,
    );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          catalogItem.displayTitle,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(color: colors.onSurface),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          [
            catalogItem.location.pathLabel,
            if (catalogItem.location.isApproximate) '近似地区',
            if (footprint.address?.trim().isNotEmpty == true)
              footprint.address!,
          ].join(' · '),
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: colors.onSurfaceVariant),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 6),
        Text(
          '范围：$scopeLabel',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          '所属行程：${tripLabel ?? '未分配或关系不明确'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (footprint.note?.trim().isNotEmpty == true) ...[
          const SizedBox(height: 6),
          Text(
            footprint.note!,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: colors.onSurface),
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _MetadataItem(
              icon: Icons.calendar_today_outlined,
              label: _honestTimeLabel(footprint),
            ),
            _MetadataItem(
              icon: Icons.photo_outlined,
              label: '${linkedPhotos.length} 张照片',
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (onReturnToCurrent != null)
              FocusTraversalOrder(
                order: const NumericFocusOrder(3),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: onReturnToCurrent,
                  icon: const Icon(Icons.my_location_outlined),
                  label: const Text('返回当前足迹'),
                ),
              ),
            FocusTraversalOrder(
              order: const NumericFocusOrder(4),
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () {
                  onClose();
                  context.push(
                    '${RouteNames.footprintDetail}/${footprint.id}',
                  );
                },
                child: const Text('查看详情'),
              ),
            ),
          ],
        ),
      ],
    );

    final preview = _FootprintPhotoPreview(
      type: footprint.type,
      filePath: firstPhoto?.path,
      hasGps: footprint.lat != 0 && footprint.lng != 0,
      compact: compact,
    );
    if (compact && MediaQuery.textScalerOf(context).scale(1) > 1.5) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          preview,
          const SizedBox(height: 8),
          content,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        preview,
        const SizedBox(width: 12),
        Expanded(child: content),
      ],
    );
  }

  String _honestTimeLabel(Footprint footprint) {
    final time = footprint.visitTime;
    return switch (time.precision) {
      TimePrecision.unknown => '时间未知',
      TimePrecision.year || TimePrecision.yearMonth => '${time.label} · 日期不完整',
      TimePrecision.date || TimePrecision.exact => time.label,
    };
  }
}

class _MetadataItem extends StatelessWidget {
  const _MetadataItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _UnavailableContent extends StatelessWidget {
  const _UnavailableContent({
    required this.onRetry,
    required this.onClose,
  });

  final VoidCallback onRetry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.sync_problem_outlined, color: AppColors.error),
        const SizedBox(width: 10),
        const Expanded(child: Text('足迹信息暂不可用，导航范围与当前位置已保留。')),
        TextButton(onPressed: onRetry, child: const Text('重试')),
        TextButton(onPressed: onClose, child: const Text('关闭')),
      ],
    );
  }
}

class _DebouncedNavigationSemantics extends StatefulWidget {
  const _DebouncedNavigationSemantics({
    required this.label,
    required this.child,
  });

  final String label;
  final Widget child;

  @override
  State<_DebouncedNavigationSemantics> createState() =>
      _DebouncedNavigationSemanticsState();
}

class _DebouncedNavigationSemanticsState
    extends State<_DebouncedNavigationSemantics> {
  Timer? _timer;
  late String _announcedLabel;

  @override
  void initState() {
    super.initState();
    _announcedLabel = widget.label;
  }

  @override
  void didUpdateWidget(covariant _DebouncedNavigationSemantics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.label == widget.label) return;
    _timer?.cancel();
    _timer = Timer(
      FootprintMapNavigationController.semanticsDebounceDuration,
      () {
        if (mounted) setState(() => _announcedLabel = widget.label);
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: _announcedLabel,
      child: ExcludeSemantics(child: widget.child),
    );
  }
}

class _FootprintPhotoPreview extends StatelessWidget {
  const _FootprintPhotoPreview({
    required this.type,
    required this.filePath,
    required this.hasGps,
    required this.compact,
  });

  final FootprintType type;
  final String? filePath;
  final bool hasGps;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = compact ? 64.0 : 76.0;
    final url =
        filePath != null && filePath!.startsWith('http') ? filePath : null;
    final color = switch (type) {
      FootprintType.attraction => colors.primary,
      FootprintType.restaurant => colors.secondary,
      FootprintType.hotel => AppColors.info,
      FootprintType.transport => AppColors.info,
      FootprintType.other => colors.tertiary,
    };
    return Stack(
      children: [
        Container(
          width: size,
          height: size + 10,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.outline, width: 0.5),
          ),
          child: filePath?.isNotEmpty == true || url != null
              ? TravelImage(
                  filePath: filePath,
                  url: url,
                  width: size,
                  height: size + 10,
                  borderRadius: BorderRadius.circular(8),
                )
              : Icon(_iconOf(type), color: color, size: 26),
        ),
        if (hasGps) const Positioned(right: 6, bottom: 6, child: _GpsDot()),
      ],
    );
  }

  IconData _iconOf(FootprintType type) => switch (type) {
        FootprintType.attraction => Icons.place_outlined,
        FootprintType.restaurant => Icons.restaurant_outlined,
        FootprintType.hotel => Icons.hotel_outlined,
        FootprintType.transport => Icons.directions_bus_outlined,
        FootprintType.other => Icons.bookmark_outline,
      };
}

class _GpsDot extends StatelessWidget {
  const _GpsDot();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.location_on,
        size: 12,
        color: colors.onSecondaryContainer,
      ),
    );
  }
}
