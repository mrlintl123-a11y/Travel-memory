import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../widgets/poster_painter.dart';

class PosterPreviewPage extends StatelessWidget {
  const PosterPreviewPage({
    super.key,
    required this.data,
    this.initialTemplate = PosterTemplate.footprintClassic,
  });

  final PosterData data;
  final PosterTemplate initialTemplate;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('生成海报')),
      body: EmptyView(
        icon: Icons.ios_share_outlined,
        title: 'Web 预览暂不支持生成海报',
        subtitle: '海报保存和系统分享依赖本地文件能力，请在 macOS 端体验。',
        action: FilledButton.icon(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.arrow_back),
          label: const Text('返回'),
        ),
      ),
    );
  }
}
