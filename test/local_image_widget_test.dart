import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:travel_mate/shared/widgets/local_image.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_image_widget_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('builds an Image widget for a readable local JPEG path', () async {
    final file = File('${tempDir.path}/photo.jpg');
    await file.writeAsBytes(_jpegBytes());

    final widget = buildLocalImage(
      path: file.path,
      fallback: const SizedBox.shrink(),
      width: 40,
      height: 40,
    );

    expect(widget, isA<Image>());
    expect((widget as Image).image, isA<FileImage>());
  });

  test('uses fallback only when the local file is missing', () {
    const fallback = SizedBox(key: Key('fallback'));

    final widget = buildLocalImage(
      path: '${tempDir.path}/does-not-exist.jpg',
      fallback: fallback,
      width: 40,
      height: 40,
    );

    expect(widget, same(fallback));
  });

  test('uses fallback before decoding bytes with an invalid JPEG header',
      () async {
    final file = File('${tempDir.path}/invalid.jpg');
    await file.writeAsBytes(const [0, 1, 2, 3, 4, 5]);
    const fallback = SizedBox(key: Key('invalid-header-fallback'));

    final widget = buildLocalImage(
      path: file.path,
      fallback: fallback,
      width: 40,
      height: 40,
    );

    expect(widget, same(fallback));
  });
}

Uint8List _jpegBytes() {
  final image = img.Image(width: 4, height: 4);
  for (final pixel in image) {
    pixel
      ..r = 32
      ..g = 96
      ..b = 160
      ..a = 255;
  }
  return Uint8List.fromList(img.encodeJpg(image));
}
