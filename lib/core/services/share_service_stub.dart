import 'dart:io';

import 'package:flutter/foundation.dart';

/// Web 预览模式下的分享服务占位实现。
class ShareService {
  ShareService._();
  static final ShareService instance = ShareService._();

  Future<void> init() async {}

  Future<void> shareText(String text, {String? subject}) async {
    debugPrint('Web preview share text: $text');
  }

  Future<void> shareImage(File file, {String? text}) async {
    debugPrint('Web preview share image: ${file.path}');
  }

  Future<void> shareImages(List<File> files, {String? text}) async {
    debugPrint('Web preview share images: ${files.length}');
  }

  Future<bool> saveImageToGallery(File file) async => false;
}
