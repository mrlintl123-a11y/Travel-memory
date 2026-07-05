import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../widgets/poster_painter.dart';
import 'poster_preview_page_route.dart';

/// 分享入口页
/// - 有 PosterData：直接渲染 [PosterPreviewPage]
/// - 无数据：显示引导
class SharePreviewPage extends StatelessWidget {
  const SharePreviewPage({super.key, this.data});

  final PosterData? data;

  @override
  Widget build(BuildContext context) {
    if (data != null) {
      return PosterPreviewPage(
        data: data!,
        initialTemplate: _templateFor(data!),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('分享')),
      body: const _NoDataGuide(),
    );
  }

  PosterTemplate _templateFor(PosterData data) {
    return switch (data) {
      FootprintPosterData() => PosterTemplate.footprintClassic,
      TripPosterData() => PosterTemplate.tripMap,
      GuidePosterData() => PosterTemplate.guideMinimal,
    };
  }
}

class _NoDataGuide extends StatelessWidget {
  const _NoDataGuide();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Column(
            children: [
              Icon(
                Icons.tips_and_updates_outlined,
                color: AppColors.primary,
                size: 32,
              ),
              SizedBox(height: 12),
              Text(
                '从具体内容生成分享卡片',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 8),
              Text(
                '打开任意足迹 / 行程 / 攻略详情页\n点击右上角的「分享」按钮即可生成精美海报',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _PreviewCard(
          icon: Icons.place_outlined,
          title: '足迹·经典',
          desc: '单点详细 · 适合分享去过的一个地方',
          color: AppColors.primary,
        ),
        const _PreviewCard(
          icon: Icons.map_outlined,
          title: '行程·地图',
          desc: '标题 + 城市 + 概览 · 适合分享一次完整旅行',
          color: AppColors.secondary,
        ),
        const _PreviewCard(
          icon: Icons.menu_book_outlined,
          title: '攻略·简约',
          desc: '大标题 + 摘要 + 标签 · 适合分享一篇游记',
          color: AppColors.accent,
        ),
      ],
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.icon,
    required this.title,
    required this.desc,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String desc;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color),
        ),
        title: Text(title),
        subtitle: Text(desc),
      ),
    );
  }
}
