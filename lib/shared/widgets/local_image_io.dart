import 'dart:io';

import 'package:flutter/material.dart';

Widget buildLocalImage({
  required String path,
  required Widget fallback,
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
}) {
  final normalizedPath = path.trim();
  if (normalizedPath.isEmpty || normalizedPath.startsWith('http')) {
    return fallback;
  }
  try {
    final file = File(normalizedPath);
    if (!file.existsSync() || !_hasPlausibleImageHeader(file)) return fallback;
    return Image.file(
      file,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, __, ___) => fallback,
    );
  } catch (_) {
    return fallback;
  }
}

bool _hasPlausibleImageHeader(File file) {
  final lowerPath = file.path.toLowerCase();
  final knownExtension = lowerPath.endsWith('.jpg') ||
      lowerPath.endsWith('.jpeg') ||
      lowerPath.endsWith('.png') ||
      lowerPath.endsWith('.gif') ||
      lowerPath.endsWith('.webp') ||
      lowerPath.endsWith('.bmp');
  if (!knownExtension) return file.lengthSync() > 0;

  final reader = file.openSync();
  try {
    final fileLength = reader.lengthSync();
    if (fileLength == 0) return false;
    final bytes = reader.readSync(fileLength < 12 ? fileLength : 12);
    if (lowerPath.endsWith('.jpg') || lowerPath.endsWith('.jpeg')) {
      return bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
    }
    if (lowerPath.endsWith('.png')) {
      const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
      return _startsWith(bytes, signature);
    }
    if (lowerPath.endsWith('.gif')) {
      return _startsWith(bytes, const [0x47, 0x49, 0x46, 0x38]) &&
          bytes.length >= 6 &&
          bytes[5] == 0x61;
    }
    if (lowerPath.endsWith('.webp')) {
      return _startsWith(bytes, const [0x52, 0x49, 0x46, 0x46]) &&
          bytes.length >= 12 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50;
    }
    return _startsWith(bytes, const [0x42, 0x4d]);
  } finally {
    reader.closeSync();
  }
}

bool _startsWith(List<int> bytes, List<int> signature) {
  if (bytes.length < signature.length) return false;
  for (var index = 0; index < signature.length; index++) {
    if (bytes[index] != signature[index]) return false;
  }
  return true;
}
