import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import 'local_image.dart';

/// 通用图片组件，支持本地文件和网络图片
class TravelImage extends StatelessWidget {
  const TravelImage({
    super.key,
    this.filePath,
    this.url,
    this.assetPath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.externalPhotoUnavailable = false,
  });

  final String? filePath;
  final String? url;
  final String? assetPath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;

  /// The backup intentionally retained only the photo record because the
  /// original file lived outside app-managed storage.
  ///
  /// This takes precedence over every supplied source so stale external paths
  /// are never opened after restore.
  final bool externalPhotoUnavailable;

  @override
  Widget build(BuildContext context) {
    final normalizedUrl = url?.trim();
    final normalizedFilePath = filePath?.trim();
    final normalizedAssetPath = assetPath?.trim();

    Widget child;
    if (externalPhotoUnavailable) {
      child = _memoryPlaceholder(
        context,
        kind: _PlaceholderKind.externalUnavailable,
      );
    } else if (normalizedUrl != null && normalizedUrl.isNotEmpty) {
      final placeholder = _memoryPlaceholder(
        context,
        kind: _PlaceholderKind.networkUnavailable,
      );
      child = CachedNetworkImage(
        imageUrl: normalizedUrl,
        width: width,
        height: height,
        fit: fit,
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
      );
    } else if (normalizedFilePath != null && normalizedFilePath.isNotEmpty) {
      final placeholder = _memoryPlaceholder(
        context,
        kind: _PlaceholderKind.localUnavailable,
      );
      child = buildLocalImage(
        path: normalizedFilePath,
        fallback: placeholder,
        width: width,
        height: height,
        fit: fit,
      );
    } else if (normalizedAssetPath != null && normalizedAssetPath.isNotEmpty) {
      final placeholder = _memoryPlaceholder(
        context,
        kind: _PlaceholderKind.assetUnavailable,
      );
      child = Image.asset(
        normalizedAssetPath,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) => placeholder,
      );
    } else {
      child = _memoryPlaceholder(context, kind: _PlaceholderKind.noSource);
    }

    if (borderRadius != null) {
      child = ClipRRect(borderRadius: borderRadius!, child: child);
    }
    return child;
  }

  Widget _memoryPlaceholder(
    BuildContext context, {
    required _PlaceholderKind kind,
  }) {
    return Semantics(
      key: ValueKey('travel-image-placeholder-${kind.name}'),
      container: true,
      image: true,
      label: kind.semanticLabel,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: AppColors.surfaceAlt),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showTitle =
                  constraints.maxWidth >= 108 && constraints.maxHeight >= 72;
              final showSubtitle =
                  constraints.maxWidth >= 190 && constraints.maxHeight >= 132;
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        kind.icon,
                        size: showTitle ? 28 : 22,
                        color: AppColors.textTertiary,
                      ),
                      if (showTitle) ...[
                        const SizedBox(height: 6),
                        Text(
                          kind.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                      if (showSubtitle) ...[
                        const SizedBox(height: 3),
                        Text(
                          kind.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppColors.textTertiary),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

enum _PlaceholderKind {
  noSource,
  externalUnavailable,
  localUnavailable,
  networkUnavailable,
  assetUnavailable;

  String get title => switch (this) {
    _PlaceholderKind.noSource => '暂无照片',
    _PlaceholderKind.externalUnavailable => '原照片不可用',
    _PlaceholderKind.localUnavailable => '照片无法读取',
    _PlaceholderKind.networkUnavailable => '图片加载失败',
    _PlaceholderKind.assetUnavailable => '图片资源不可用',
  };

  String get subtitle => switch (this) {
    _PlaceholderKind.externalUnavailable => '请重新关联或重新导入',
    _PlaceholderKind.localUnavailable => '本地文件缺失或格式损坏',
    _PlaceholderKind.networkUnavailable => '请稍后重试',
    _PlaceholderKind.assetUnavailable => '资源未找到',
    _PlaceholderKind.noSource => '尚未提供图片',
  };

  String get semanticLabel => switch (this) {
    _PlaceholderKind.externalUnavailable => '原照片不可用。外部照片未包含在备份中，请重新关联或重新导入。',
    _PlaceholderKind.localUnavailable => '照片无法读取。本地照片文件缺失、不可读取或格式损坏。',
    _PlaceholderKind.networkUnavailable => '网络图片加载失败，请稍后重试。',
    _PlaceholderKind.assetUnavailable => '图片资源不可用。',
    _PlaceholderKind.noSource => '暂无照片。',
  };

  IconData get icon => switch (this) {
    _PlaceholderKind.externalUnavailable => Icons.link_off_outlined,
    _PlaceholderKind.localUnavailable => Icons.broken_image_outlined,
    _PlaceholderKind.networkUnavailable => Icons.cloud_off_outlined,
    _PlaceholderKind.assetUnavailable => Icons.hide_image_outlined,
    _PlaceholderKind.noSource => Icons.image_outlined,
  };
}
