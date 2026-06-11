import 'dart:io';

import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

/// 分享服务 - 支持文本/图片/链接
class ShareService {
  ShareService._();
  static final ShareService instance = ShareService._();

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
  }

  /// 分享文本
  Future<void> shareText(String text, {String? subject}) {
    return Share.share(text, subject: subject);
  }

  /// 分享图片
  Future<void> shareImage(File file, {String? text}) {
    return Share.shareXFiles(
      [XFile(file.path)],
      text: text,
    );
  }

  /// 分享多图
  Future<void> shareImages(List<File> files, {String? text}) {
    return Share.shareXFiles(
      files.map((e) => XFile(e.path)).toList(),
      text: text,
    );
  }

  /// 生成长图保存到相册
  Future<bool> saveImageToGallery(File file) async {
    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) return false;
      }
      await Gal.putImage(file.path, album: '足迹');
      return true;
    } catch (_) {
      return false;
    }
  }
}
