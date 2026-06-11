import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';

/// 通用空状态视图
class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.action,
    this.accentColor = AppColors.primary,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? action;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _EmptyMemoryIllustration(
              icon: icon ?? Icons.map_outlined,
              accentColor: accentColor,
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: action!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyMemoryIllustration extends StatelessWidget {
  const _EmptyMemoryIllustration({
    required this.icon,
    required this.accentColor,
  });

  final IconData icon;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 148,
      height: 118,
      child: CustomPaint(
        painter: _EmptyMemoryPainter(accentColor: accentColor),
        child: Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.divider, width: 0.7),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(icon, size: 34, color: accentColor),
          ),
        ),
      ),
    );
  }
}

class _EmptyMemoryPainter extends CustomPainter {
  const _EmptyMemoryPainter({required this.accentColor});

  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paperPaint = Paint()..color = AppColors.paper;
    final borderPaint = Paint()
      ..color = AppColors.divider.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final routePaint = Paint()
      ..color = AppColors.memoryRoute.withValues(alpha: 0.42)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final accentPaint = Paint()..color = accentColor.withValues(alpha: 0.82);
    final warmPaint = Paint()
      ..color = AppColors.memoryPhotoBadge.withValues(alpha: 0.78);

    final leftPhoto = RRect.fromRectAndRadius(
      const Rect.fromLTWH(8, 18, 48, 58),
      const Radius.circular(8),
    );
    final rightPhoto = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width - 54, 30, 46, 54),
      const Radius.circular(8),
    );
    canvas.drawRRect(leftPhoto, paperPaint);
    canvas.drawRRect(rightPhoto, paperPaint);
    canvas.drawRRect(leftPhoto, borderPaint);
    canvas.drawRRect(rightPhoto, borderPaint);

    final path = Path()
      ..moveTo(24, size.height - 28)
      ..cubicTo(
        size.width * 0.34,
        size.height - 6,
        size.width * 0.58,
        18,
        size.width - 24,
        48,
      );
    canvas.drawPath(path, routePaint);

    canvas.drawCircle(Offset(24, size.height - 28), 4.5, accentPaint);
    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.32),
      3.5,
      warmPaint,
    );
    canvas.drawCircle(Offset(size.width - 24, 48), 4.5, accentPaint);
  }

  @override
  bool shouldRepaint(covariant _EmptyMemoryPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor;
}
