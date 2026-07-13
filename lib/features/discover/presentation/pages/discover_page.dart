import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme_tokens.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/external_link_service.dart';
import '../../../../data/models/curated_guide.dart';

/// 发现页 - 热门目的地 / 精选攻略摘要
class DiscoverPage extends ConsumerWidget {
  const DiscoverPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adminSettings = ref.watch(adminSettingsRepositoryProvider).get();
    final guides =
        ref.watch(curatedGuideRepositoryProvider).getFeatured(adminSettings);

    return Scaffold(
      appBar: AppBar(title: const Text('发现')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('热门目的地', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          const _DestinationRail(),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  '精选攻略',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const _SourcePolicyChip(),
            ],
          ),
          const SizedBox(height: 10),
          if (guides.isEmpty)
            const _CuratedDisabled()
          else
            for (final guide in guides) ...[
              _CuratedGuideCard(guide: guide),
              const SizedBox(height: 12),
            ],
        ],
      ),
    );
  }
}

class _DestinationRail extends StatelessWidget {
  const _DestinationRail();

  static const _items = [
    ('大理', '环洱海与古城慢行', AppColors.info),
    ('京都', '寺社街巷与季节色', AppColors.accent),
    ('清迈', '市集寺庙与近郊自然', AppColors.primary),
    ('上海', '城市漫步与街区照片', AppColors.secondary),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 118,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, index) {
          final item = _items[index];
          return Container(
            width: 170,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.softTint(item.$3, alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.outline, width: 0.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MapMemoryMark(color: item.$3),
                const Spacer(),
                Text(
                  item.$1,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.$2,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CuratedGuideCard extends StatelessWidget {
  const _CuratedGuideCard({required this.guide});

  final CuratedGuide guide;

  Future<void> _openSource(BuildContext context) async {
    final opened = await ExternalLinkService.open(guide.sourceUrl);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(opened ? '已打开来源页面' : '已复制来源链接'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final coverColor = Color(guide.coverColorValue);
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _openSource(context),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _GuideCover(
                    color: coverColor,
                    destination: guide.destination,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _SourcePill(source: guide.source),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                guide.heatLabel,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          guide.title,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          guide.summary,
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _GuideMetaRow(
                icon: Icons.route_outlined,
                text: guide.routeHint,
              ),
              const SizedBox(height: 6),
              _GuideMetaRow(
                icon: Icons.calendar_month_outlined,
                text: '${guide.season} · ${guide.budgetHint}',
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in guide.tags)
                    Chip(
                      label: Text(tag),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _openSource(context),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('打开来源'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideCover extends StatelessWidget {
  const _GuideCover({
    required this.color,
    required this.destination,
  });

  final Color color;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.accentGraphic(color);
    return Container(
      width: 86,
      height: 106,
      decoration: BoxDecoration(
        color: colors.softTint(color, alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outline, width: 0.5),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _GuideCoverPainter(color: accent),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Text(
              destination,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideCoverPainter extends CustomPainter {
  const _GuideCoverPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final routePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(14, size.height - 28)
      ..cubicTo(26, 24, 54, 76, size.width - 16, 18);
    canvas.drawPath(path, routePaint);

    final dotPaint = Paint()..color = color;
    canvas.drawCircle(Offset(14, size.height - 28), 4, dotPaint);
    canvas.drawCircle(Offset(size.width - 16, 18), 4, dotPaint);
    canvas.drawCircle(Offset(size.width * 0.52, 48), 3, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _GuideCoverPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({required this.source});

  final GuideSource source;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        source.label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSecondaryContainer,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _GuideMetaRow extends StatelessWidget {
  const _GuideMetaRow({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 16, color: colors.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _SourcePolicyChip extends StatelessWidget {
  const _SourcePolicyChip();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: '仅展示自有摘要和来源外链',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '摘要 + 外链',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
    );
  }
}

class _CuratedDisabled extends StatelessWidget {
  const _CuratedDisabled();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(
              Icons.visibility_off_outlined,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '精选攻略摘要流已在维护模式中关闭。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapMemoryMark extends StatelessWidget {
  const _MapMemoryMark({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _Dot(color: color),
        const SizedBox(width: 5),
        Expanded(
          child: Container(
            height: 2,
            color: color.withValues(alpha: 0.36),
          ),
        ),
        const SizedBox(width: 5),
        _Dot(color: color),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
