import 'dart:io';

import 'package:flutter/material.dart';

Widget buildLocalImage({
  required String path,
  required Widget fallback,
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
}) {
  if (path.isEmpty || path.startsWith('http') || !File(path).existsSync()) {
    return fallback;
  }
  return Image.file(
    File(path),
    width: width,
    height: height,
    fit: fit,
    errorBuilder: (_, __, ___) => fallback,
  );
}
