// ignore_for_file: prefer_const_constructors, prefer_const_declarations

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/guide.dart';
import '../../../../data/models/photo.dart';
import '../../../../data/models/trip.dart';

/// 海报模板枚举
enum PosterTemplate {
  /// 足迹：单点 + 详细信息
  footprintClassic,

  /// 行程：标题 + 城市 + 概览
  tripMap,

  /// 攻略：大标题 + 摘要 + 标签
  guideMinimal,
}

class PosterTemplateMeta {
  const PosterTemplateMeta({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.icon,
  });
  final PosterTemplate id;
  final String name;
  final String subtitle;
  final IconData icon;
}

const kPosterTemplates = <PosterTemplateMeta>[
  PosterTemplateMeta(
    id: PosterTemplate.footprintClassic,
    name: '足迹·经典',
    subtitle: '单点详细',
    icon: Icons.place_outlined,
  ),
  PosterTemplateMeta(
    id: PosterTemplate.tripMap,
    name: '行程·地图',
    subtitle: '城市轮廓',
    icon: Icons.map_outlined,
  ),
  PosterTemplateMeta(
    id: PosterTemplate.guideMinimal,
    name: '攻略·简约',
    subtitle: '杂志感',
    icon: Icons.menu_book_outlined,
  ),
];

/// 海报内容上下文
sealed class PosterData {
  const PosterData();
}

class FootprintPosterData extends PosterData {
  const FootprintPosterData(this.footprint);
  final Footprint footprint;
}

class TripPosterData extends PosterData {
  const TripPosterData(
    this.trip, {
    this.footprintCount = 0,
    this.photos = const [],
  });
  final Trip trip;
  final int footprintCount;
  final List<TripPosterPhoto> photos;
}

class TripPosterPhoto {
  const TripPosterPhoto({
    required this.id,
    required this.path,
    this.image,
  });

  factory TripPosterPhoto.fromPhoto(Photo photo) {
    return TripPosterPhoto(id: photo.id, path: photo.path);
  }

  final String id;
  final String path;
  final ui.Image? image;

  TripPosterPhoto copyWith({ui.Image? image}) {
    return TripPosterPhoto(
      id: id,
      path: path,
      image: image ?? this.image,
    );
  }
}

class GuidePosterData extends PosterData {
  const GuidePosterData(this.guide);
  final Guide guide;
}

/// 海报尺寸（9:16）
class PosterSize {
  static const double width = 750;
  static const double height = 1334;
}

/// 海报 Painter 工厂
class PosterPainter extends CustomPainter {
  PosterPainter({
    required this.data,
    required this.template,
  });

  final PosterData data;
  final PosterTemplate template;

  @override
  void paint(Canvas canvas, Size size) {
    switch (data) {
      case FootprintPosterData(:final footprint):
        switch (template) {
          case PosterTemplate.footprintClassic:
            _paintFootprintClassic(canvas, size, footprint);
          case PosterTemplate.tripMap:
            _paintTripMapFallback(canvas, size);
          case PosterTemplate.guideMinimal:
            _paintGuideMinimalFallback(canvas, size);
        }
      case TripPosterData(:final trip, :final footprintCount, :final photos):
        switch (template) {
          case PosterTemplate.tripMap:
            _paintTripMap(
              canvas,
              size,
              TripPosterData(
                trip,
                footprintCount: footprintCount,
                photos: photos,
              ),
            );
          case PosterTemplate.footprintClassic:
          case PosterTemplate.guideMinimal:
            _paintTripMapFallback(canvas, size);
        }
      case GuidePosterData(:final guide):
        switch (template) {
          case PosterTemplate.guideMinimal:
            _paintGuideMinimal(canvas, size, guide);
          case PosterTemplate.footprintClassic:
          case PosterTemplate.tripMap:
            _paintGuideMinimalFallback(canvas, size);
        }
    }

    // 通用：水印
    _paintWatermark(canvas, size);
  }

  // ===== 通用装饰 =====

  void _paintBackground(Canvas canvas, Size size, List<Color> colors) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        colors,
      );
    canvas.drawRect(rect, paint);
  }

  void _paintCard(
    Canvas canvas,
    Offset offset,
    Size cardSize, {
    Color color = Colors.white,
    double radius = 24,
  }) {
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(offset.dx, offset.dy, cardSize.width, cardSize.height),
      Radius.circular(radius),
    );
    canvas.drawRRect(rect, Paint()..color = color);
  }

  TextPainter _text(
    String text, {
    required double size,
    FontWeight weight = FontWeight.w400,
    Color color = Colors.black,
    double? maxWidth,
    int maxLines = 1,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          fontWeight: weight,
          color: color,
          fontFamily: 'PingFang SC',
        ),
      ),
      textAlign: TextAlign.left,
      maxLines: maxLines,
      ellipsis: '…',
      textDirection: ui.TextDirection.ltr,
    )..layout(maxWidth: maxWidth ?? double.infinity);
  }

  void _paintWatermark(Canvas canvas, Size size) {
    final tp = _text(
      '足迹 · Travel Mate',
      size: 12,
      color: Colors.black.withValues(alpha: 0.35),
    );
    tp.paint(canvas, Offset(size.width - tp.width - 20, size.height - 28));
  }

  // ===== 模板 1：足迹·经典 =====

  void _paintFootprintClassic(
    Canvas canvas,
    Size size,
    Footprint fp,
  ) {
    _paintBackground(
      canvas,
      size,
      const [AppColors.primaryLight, AppColors.primary],
    );

    // 顶部大圆
    final bigCircle = Paint()..color = Colors.white.withValues(alpha: 0.18);
    canvas.drawCircle(
      Offset(size.width / 2, -size.width * 0.2),
      size.width * 0.9,
      bigCircle,
    );

    // 中心：圆心 + 罗盘
    final center = Offset(size.width / 2, size.height * 0.32);
    _paintCompass(canvas, center, size.width * 0.22);

    // 卡片
    const cardW = 660.0;
    const cardH = 600.0;
    const cardX = (PosterSize.width - cardW) / 2;
    const cardY = 580.0;
    _paintCard(canvas, const Offset(cardX, cardY), const Size(cardW, cardH));

    // 类型小标
    final typeName = _typeName(fp.type);
    final typePaint = _text(
      typeName,
      size: 22,
      weight: FontWeight.w600,
      color: AppColors.primary,
    );
    typePaint.paint(canvas, Offset(cardX + 40, cardY + 40));

    // 标题（大）
    final nameTp = _text(
      fp.name,
      size: 56,
      weight: FontWeight.w700,
      color: AppColors.textPrimary,
      maxWidth: cardW - 80,
      maxLines: 2,
    );
    nameTp.paint(canvas, Offset(cardX + 40, cardY + 90));

    // 地址
    if (fp.address != null || fp.city != null) {
      final addr = [fp.city, fp.address].whereType<String>().join(' · ');
      final addrTp = _text(
        addr,
        size: 22,
        color: AppColors.textSecondary,
        maxWidth: cardW - 80,
      );
      addrTp.paint(canvas, Offset(cardX + 40, cardY + 220));
    }

    // 分隔线
    canvas.drawLine(
      Offset(cardX + 40, cardY + 290),
      Offset(cardX + cardW - 40, cardY + 290),
      Paint()
        ..color = AppColors.divider
        ..strokeWidth = 1,
    );

    // 笔记
    if (fp.note != null && fp.note!.isNotEmpty) {
      final noteTp = _text(
        fp.note!,
        size: 24,
        color: AppColors.textPrimary,
        maxWidth: cardW - 80,
        maxLines: 4,
      );
      noteTp.paint(canvas, Offset(cardX + 40, cardY + 320));
    }

    // 底部信息
    final ymd = fp.visitedAt != null
        ? DateFormat('yyyy.MM.dd').format(fp.visitedAt!)
        : DateFormat('yyyy.MM.dd').format(DateTime.now());
    final dateTp = _text(
      '📅 $ymd',
      size: 20,
      color: AppColors.textSecondary,
    );
    dateTp.paint(canvas, Offset(cardX + 40, cardY + cardH - 60));
  }

  // ===== 模板 2：行程·地图 =====

  void _paintTripMap(
    Canvas canvas,
    Size size,
    TripPosterData data,
  ) {
    final trip = data.trip;
    final footprintCount = data.footprintCount;
    final palette = trip.memoryPalette;
    _paintBackground(
      canvas,
      size,
      [palette.surface, AppColors.posterPaper],
    );

    _paintTripPhotoCollage(canvas, trip, data.photos);

    // 地图路线
    final routePaint = Paint()
      ..color = palette.route
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final route = Path()
      ..moveTo(96, 380)
      ..cubicTo(230, 260, 420, 430, 610, 300);
    canvas.drawPath(route, routePaint);
    final routeDot = Paint()..color = palette.primary;
    canvas.drawCircle(const Offset(96, 380), 12, routeDot);
    canvas.drawCircle(const Offset(610, 300), 12, routeDot);
    canvas.drawCircle(const Offset(360, 350), 9, routeDot);

    // 顶部状态 + 标题
    final statusName = _statusName(trip.status);
    final statusBg = Paint()..color = palette.primary;
    final statusRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(50, 450, 160, 48),
      const Radius.circular(24),
    );
    canvas.drawRRect(statusRRect, statusBg);
    final statusTp = _text(
      statusName,
      size: 20,
      weight: FontWeight.w600,
      color: Colors.white,
    );
    statusTp.paint(canvas, Offset(50 + (160 - statusTp.width) / 2, 463));

    // 大标题
    final titleTp = _text(
      trip.title,
      size: 58,
      weight: FontWeight.w800,
      color: AppColors.textPrimary,
      maxWidth: size.width - 100,
      maxLines: 2,
    );
    titleTp.paint(canvas, const Offset(50, 525));

    // 日期范围
    final dateStr = _formatRange(trip.startDate, trip.endDate);
    final dateTp = _text(
      dateStr,
      size: 26,
      color: AppColors.textSecondary,
    );
    dateTp.paint(canvas, const Offset(50, 660));

    // 卡片
    const cardW = 660.0;
    const cardH = 500.0;
    const cardX = (PosterSize.width - cardW) / 2;
    const cardY = 740.0;
    _paintCard(
      canvas,
      const Offset(cardX, cardY),
      const Size(cardW, cardH),
      radius: 18,
    );

    // 统计
    final statBoxWidth = cardW / 3;
    final stats = [
      ('天数', '${trip.days}'),
      ('足迹', '$footprintCount'),
      ('预算', trip.budget != null ? '¥${trip.budget!.toInt()}' : '—'),
    ];
    for (var i = 0; i < stats.length; i++) {
      final cx = cardX + statBoxWidth * i + statBoxWidth / 2;
      // 数字
      final numTp = _text(
        stats[i].$2,
        size: 56,
        weight: FontWeight.w800,
        color: palette.primary,
      );
      numTp.paint(canvas, Offset(cx - numTp.width / 2, cardY + 80));
      // 标签
      final lblTp = _text(
        stats[i].$1,
        size: 22,
        color: AppColors.textSecondary,
      );
      lblTp.paint(canvas, Offset(cx - lblTp.width / 2, cardY + 160));
    }

    // 分隔线
    canvas.drawLine(
      Offset(cardX + 40, cardY + 240),
      Offset(cardX + cardW - 40, cardY + 240),
      Paint()
        ..color = AppColors.divider
        ..strokeWidth = 1,
    );

    // 目的地
    if (trip.destinations.isNotEmpty) {
      final lblTp = _text(
        '目的地',
        size: 22,
        weight: FontWeight.w600,
        color: AppColors.textSecondary,
      );
      lblTp.paint(canvas, Offset(cardX + 40, cardY + 270));

      // 简单 chip 列表（一行）
      double x = cardX + 40;
      final y = cardY + 320;
      for (final d in trip.destinations.take(5)) {
        final chipTp = _text(d, size: 26, color: AppColors.textPrimary);
        final w = chipTp.width + 40;
        _paintCard(
          canvas,
          Offset(x, y),
          Size(w, 50),
          color: palette.surface,
          radius: 25,
        );
        chipTp.paint(canvas, Offset(x + 20, y + 12));
        x += w + 12;
        if (x + w > cardX + cardW) break;
      }
    }

    // 描述
    if (trip.description != null && trip.description!.isNotEmpty) {
      final descTp = _text(
        trip.description!,
        size: 22,
        color: AppColors.textSecondary,
        maxWidth: cardW - 80,
        maxLines: 3,
      );
      descTp.paint(canvas, Offset(cardX + 40, cardY + 410));
    }
  }

  void _paintTripPhotoCollage(
    Canvas canvas,
    Trip trip,
    List<TripPosterPhoto> photos,
  ) {
    final palette = trip.memoryPalette;
    final decoded = photos
        .where((photo) => photo.image != null)
        .take(6)
        .toList(growable: false);
    if (decoded.isEmpty) {
      _paintTripCollageFallback(canvas, trip);
      return;
    }

    final rects = _tripCollageRects(decoded.length);
    for (var i = 0; i < rects.length; i++) {
      _paintPosterImage(canvas, decoded[i].image!, rects[i]);
      canvas.drawRRect(
        rects[i],
        Paint()
          ..color = Colors.white.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    final countBadge = RRect.fromRectAndRadius(
      const Rect.fromLTWH(560, 344, 90, 36),
      const Radius.circular(18),
    );
    canvas.drawRRect(
      countBadge,
      Paint()..color = palette.primary.withValues(alpha: 0.88),
    );
    final badgeTp = _text(
      '${decoded.length} 张',
      size: 18,
      weight: FontWeight.w600,
      color: Colors.white,
    );
    badgeTp.paint(
      canvas,
      Offset(
        countBadge.outerRect.center.dx - badgeTp.width / 2,
        countBadge.outerRect.center.dy - badgeTp.height / 2,
      ),
    );
  }

  List<RRect> _tripCollageRects(int count) {
    RRect rrect(double x, double y, double w, double h) {
      return RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, w, h),
        const Radius.circular(18),
      );
    }

    if (count == 1) {
      return [rrect(48, 70, 654, 320)];
    }
    if (count == 2) {
      return [
        rrect(48, 70, 400, 320),
        rrect(464, 70, 238, 320),
      ];
    }
    if (count == 3) {
      return [
        rrect(48, 70, 390, 320),
        rrect(454, 70, 248, 152),
        rrect(454, 238, 248, 152),
      ];
    }
    if (count == 4) {
      return [
        rrect(48, 70, 319, 154),
        rrect(383, 70, 319, 154),
        rrect(48, 240, 319, 150),
        rrect(383, 240, 319, 150),
      ];
    }
    return [
      rrect(48, 70, 374, 320),
      rrect(438, 70, 126, 96),
      rrect(576, 70, 126, 96),
      rrect(438, 182, 126, 96),
      rrect(576, 182, 126, 96),
      rrect(438, 294, 264, 96),
    ].take(count).toList();
  }

  void _paintPosterImage(Canvas canvas, ui.Image image, RRect rrect) {
    canvas.save();
    canvas.clipRRect(rrect);
    paintImage(
      canvas: canvas,
      rect: rrect.outerRect,
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
    );
    canvas.restore();
  }

  void _paintTripCollageFallback(Canvas canvas, Trip trip) {
    final palette = trip.memoryPalette;
    final base = RRect.fromRectAndRadius(
      const Rect.fromLTWH(48, 70, 654, 320),
      const Radius.circular(18),
    );
    canvas.drawRRect(base, Paint()..color = Colors.white);
    canvas.drawRRect(
      base,
      Paint()
        ..color = palette.primary.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final colorBlocks = [
      (palette.primary, const Rect.fromLTWH(70, 92, 180, 124)),
      (palette.secondary, const Rect.fromLTWH(270, 104, 140, 92)),
      (palette.route, const Rect.fromLTWH(430, 92, 248, 118)),
      (palette.surface, const Rect.fromLTWH(84, 238, 260, 118)),
      (AppColors.posterPaper, const Rect.fromLTWH(368, 238, 302, 118)),
    ];
    for (final item in colorBlocks) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(item.$2, const Radius.circular(16)),
        Paint()..color = item.$1.withValues(alpha: 0.82),
      );
    }

    final routePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.78)
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final memoryRoute = Path()
      ..moveTo(112, 300)
      ..cubicTo(220, 172, 372, 332, 624, 144);
    canvas.drawPath(memoryRoute, routePaint);
    final dotPaint = Paint()..color = Colors.white;
    canvas.drawCircle(const Offset(112, 300), 10, dotPaint);
    canvas.drawCircle(const Offset(624, 144), 10, dotPaint);
    canvas.drawCircle(const Offset(372, 246), 8, dotPaint);

    final label = trip.destinations.isEmpty
        ? _formatRange(trip.startDate, trip.endDate)
        : trip.destinations.take(3).join(' · ');
    final labelTp = _text(
      label,
      size: 24,
      weight: FontWeight.w700,
      color: AppColors.textPrimary,
      maxWidth: 540,
    );
    _paintCard(
      canvas,
      const Offset(82, 324),
      Size(labelTp.width + 42, 48),
      color: Colors.white.withValues(alpha: 0.88),
      radius: 24,
    );
    labelTp.paint(canvas, const Offset(103, 334));
  }

  void _paintTripMapFallback(Canvas canvas, Size size) {
    _paintBackground(
      canvas,
      size,
      const [AppColors.surfaceAlt, AppColors.divider],
    );
    final tp = _text(
      '请使用「行程·地图」模板',
      size: 28,
      color: AppColors.textSecondary,
    );
    tp.paint(canvas, Offset(50, 100));
  }

  // ===== 模板 3：攻略·简约 =====

  void _paintGuideMinimal(
    Canvas canvas,
    Size size,
    Guide guide,
  ) {
    _paintBackground(
      canvas,
      size,
      const [AppColors.background, Color(0xFFEEF1EB)],
    );

    // 顶部品牌色条
    final band = Paint()..color = AppColors.primary;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, 8), band);

    // 分类标签
    if (guide.destination != null) {
      final tag = Paint()..color = AppColors.primary;
      const tagW = 220.0;
      const tagH = 50.0;
      const tagX = 60.0;
      const tagY = 80.0;
      final rrect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(tagX, tagY, tagW, tagH),
        const Radius.circular(25),
      );
      canvas.drawRRect(rrect, tag);
      final tagTp = _text(
        guide.destination!,
        size: 22,
        weight: FontWeight.w600,
        color: Colors.white,
      );
      tagTp.paint(canvas, Offset(tagX + (tagW - tagTp.width) / 2, tagY + 13));
    }

    // 大标题（多行）
    final titleTp = _text(
      guide.title,
      size: 72,
      weight: FontWeight.w800,
      color: AppColors.textPrimary,
      maxWidth: size.width - 120,
      maxLines: 3,
    );
    titleTp.paint(canvas, Offset(60, 180));

    // 分隔线
    canvas.drawLine(
      const Offset(60, 800),
      Offset(size.width - 60, 800),
      Paint()
        ..color = AppColors.divider
        ..strokeWidth = 1,
    );

    // 摘要
    final summary = _summarize(guide.content, 140);
    final summaryTp = _text(
      summary,
      size: 28,
      color: AppColors.textSecondary,
      maxWidth: size.width - 120,
      maxLines: 5,
    );
    summaryTp.paint(canvas, const Offset(60, 850));

    // 标签
    if (guide.tags.isNotEmpty) {
      double x = 60;
      final y = 1100;
      for (final t in guide.tags.take(4)) {
        final chipTp = _text('#$t', size: 22, color: AppColors.primary);
        final w = chipTp.width + 32;
        _paintCard(
          canvas,
          Offset(x, y.toDouble()),
          Size(w, 44),
          color: AppColors.primaryLight,
          radius: 22,
        );
        chipTp.paint(canvas, Offset(x + 16, y + 11));
        x += w + 10;
        if (x + w > size.width - 60) break;
      }
    }

    // 底部作者/统计
    final meta = '${guide.author ?? '我'}  ·  ${guide.viewCount} 阅读  ·  '
        '${guide.likeCount} 收藏';
    final metaTp = _text(
      meta,
      size: 20,
      color: AppColors.textTertiary,
    );
    metaTp.paint(
      canvas,
      Offset(60, size.height - 80),
    );
  }

  void _paintGuideMinimalFallback(Canvas canvas, Size size) {
    _paintBackground(
      canvas,
      size,
      const [AppColors.surfaceAlt, AppColors.divider],
    );
    final tp = _text(
      '请使用「攻略·简约」模板',
      size: 28,
      color: AppColors.textSecondary,
    );
    tp.paint(canvas, Offset(50, 100));
  }

  // ===== 工具方法 =====

  /// 罗盘装饰
  void _paintCompass(Canvas canvas, Offset center, double radius) {
    // 外圈
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.primaryDark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    // 刻度
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      canvas.drawLine(
        Offset(
          center.dx + (radius - 14) * math.cos(angle),
          center.dy + (radius - 14) * math.sin(angle),
        ),
        Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        ),
        Paint()
          ..color = AppColors.primaryDark.withValues(alpha: 0.5)
          ..strokeWidth = 2,
      );
    }
    // 内圈 + 中心
    canvas.drawCircle(
      center,
      radius * 0.5,
      Paint()..color = AppColors.secondary,
    );
    // 指针
    final needle = Path()
      ..moveTo(center.dx, center.dy - radius * 0.7)
      ..lineTo(center.dx + 10, center.dy)
      ..lineTo(center.dx, center.dy + radius * 0.7)
      ..lineTo(center.dx - 10, center.dy)
      ..close();
    canvas.drawPath(
      needle,
      Paint()..color = AppColors.primaryDark,
    );
    canvas.drawCircle(center, 8, Paint()..color = Colors.white);
  }

  String _typeName(FootprintType t) => switch (t) {
        FootprintType.attraction => '景点',
        FootprintType.restaurant => '美食',
        FootprintType.hotel => '住宿',
        FootprintType.transport => '交通',
        FootprintType.other => '其他',
      };

  String _statusName(TripStatus s) => switch (s) {
        TripStatus.planning => '计划中',
        TripStatus.ongoing => '进行中',
        TripStatus.finished => '已完成',
      };

  String _formatRange(DateTime s, DateTime e) {
    final f = DateFormat('MM.dd');
    if (s.year == e.year) {
      return '${DateFormat('yyyy.').format(s)}${f.format(s)} - ${f.format(e)}';
    }
    return '${DateFormat('yyyy.MM.dd').format(s)} - '
        '${DateFormat('yyyy.MM.dd').format(e)}';
  }

  String _summarize(String content, int maxLen) {
    final cleaned = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.length <= maxLen) return cleaned;
    return '${cleaned.substring(0, maxLen)}…';
  }

  @override
  bool shouldRepaint(covariant PosterPainter old) =>
      old.data != data || old.template != template;
}
