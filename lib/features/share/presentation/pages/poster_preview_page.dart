import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/services/share_service.dart';
import '../widgets/poster_painter.dart';

/// 海报预览页 - 接收 PosterData + 当前选中模板
class PosterPreviewPage extends ConsumerStatefulWidget {
  const PosterPreviewPage({
    super.key,
    required this.data,
    this.initialTemplate = PosterTemplate.footprintClassic,
  });

  final PosterData data;
  final PosterTemplate initialTemplate;

  @override
  ConsumerState<PosterPreviewPage> createState() => _PosterPreviewPageState();
}

class _PosterPreviewPageState extends ConsumerState<PosterPreviewPage> {
  final _globalKey = GlobalKey();
  late PosterTemplate _template;
  late PosterData _paintData;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _template = widget.initialTemplate;
    _paintData = widget.data;
    _resolveTripPhotos();
  }

  @override
  void didUpdateWidget(covariant PosterPreviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data == widget.data) return;
    _disposePosterImages(_paintData);
    _paintData = widget.data;
    _resolveTripPhotos();
  }

  @override
  void dispose() {
    _disposePosterImages(_paintData);
    super.dispose();
  }

  Future<void> _resolveTripPhotos() async {
    final data = widget.data;
    if (data is! TripPosterData || data.photos.isEmpty) return;
    final decoded = <TripPosterPhoto>[];
    for (final photo in data.photos.take(6)) {
      final image = await _loadPosterPhoto(photo.path);
      if (!mounted) {
        image?.dispose();
        return;
      }
      decoded.add(image == null ? photo : photo.copyWith(image: image));
    }
    if (!mounted) return;
    _disposePosterImages(_paintData);
    setState(() {
      _paintData = TripPosterData(
        data.trip,
        footprintCount: data.footprintCount,
        photos: decoded,
      );
    });
  }

  Future<ui.Image?> _loadPosterPhoto(String path) async {
    if (path.trim().isEmpty || path.startsWith('http')) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      return _decodeImage(await file.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<ui.Image> _decodeImage(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  void _disposePosterImages(PosterData data) {
    if (data is! TripPosterData) return;
    for (final photo in data.photos) {
      photo.image?.dispose();
    }
  }

  /// 把 RepaintBoundary 渲染成 PNG File
  Future<File?> _captureImage() async {
    try {
      final boundary = _globalKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final image = await boundary.toImage(
        pixelRatio: PosterSize.width / 375, // 缩放到目标宽度
      );
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/travel_poster_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(byteData.buffer.asUint8List());
      return file;
    } catch (e) {
      debugPrint('生成海报失败: $e');
      return null;
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final file = await _captureImage();
      if (file == null) {
        _toast('生成失败');
        return;
      }
      final ok = await ShareService.instance.saveImageToGallery(file);
      _toast(ok ? '已保存到相册' : '保存失败');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    setState(() => _saving = true);
    try {
      final file = await _captureImage();
      if (file == null) {
        _toast('生成失败');
        return;
      }
      await ShareService.instance.shareImage(file, text: '我的旅行 · 足迹');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('生成海报'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
      body: Column(
        children: [
          // 海报预览
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: AspectRatio(
                  aspectRatio: PosterSize.width / PosterSize.height,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 14,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: RepaintBoundary(
                      key: _globalKey,
                      child: CustomPaint(
                        painter: PosterPainter(
                          data: _paintData,
                          template: _template,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 模板选择
          _TemplateSelector(
            current: _template,
            data: _paintData,
            onChanged: (t) => setState(() => _template = t),
          ),

          // 底部操作
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('保存到相册'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _share,
                      icon: const Icon(Icons.share),
                      label: const Text('分享'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TemplateSelector extends StatelessWidget {
  const _TemplateSelector({
    required this.current,
    required this.data,
    required this.onChanged,
  });

  final PosterTemplate current;
  final PosterData data;
  final ValueChanged<PosterTemplate> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 100,
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kPosterTemplates.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) {
          final tpl = kPosterTemplates[i];
          final selected = tpl.id == current;
          return GestureDetector(
            onTap: () => onChanged(tpl.id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 96,
              decoration: BoxDecoration(
                color: selected ? AppColors.primaryLight : AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selected ? AppColors.primary : AppColors.divider,
                  width: selected ? 1.5 : 0.5,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    tpl.icon,
                    color:
                        selected ? AppColors.primary : AppColors.textSecondary,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tpl.name,
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          selected ? AppColors.primary : AppColors.textPrimary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  Text(
                    tpl.subtitle,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// 防止 Gal 报错时未使用
// ignore: unused_element
typedef _EnsureImport = Gal;
