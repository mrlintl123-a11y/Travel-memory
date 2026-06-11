import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../core/constants/app_constants.dart';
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
  });

  final String? filePath;
  final String? url;
  final String? assetPath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: width,
      height: height,
      color: AppColors.surfaceAlt,
      alignment: Alignment.center,
      child: const Icon(
        Icons.image_outlined,
        color: AppColors.textTertiary,
      ),
    );

    Widget child;
    if (url != null && url!.isNotEmpty) {
      child = CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        fit: fit,
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
      );
    } else if (filePath != null && filePath!.isNotEmpty) {
      child = buildLocalImage(
        path: filePath!,
        fallback: placeholder,
        width: width,
        height: height,
        fit: fit,
      );
    } else if (assetPath != null && assetPath!.isNotEmpty) {
      child = Image.asset(
        assetPath!,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) => Image.asset(
          AppConstants.placeholderImage,
          width: width,
          height: height,
          fit: fit,
        ),
      );
    } else {
      child = Image.asset(
        AppConstants.placeholderImage,
        width: width,
        height: height,
        fit: fit,
      );
    }

    if (borderRadius != null) {
      child = ClipRRect(borderRadius: borderRadius!, child: child);
    }
    return child;
  }
}
