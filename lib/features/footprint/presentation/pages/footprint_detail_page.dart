import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../core/services/reverse_geocoding_service.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../data/models/photo.dart';
import '../../../../data/models/trip.dart';
import '../../../../shared/widgets/travel_image.dart';
import '../../../map/presentation/providers/map_providers.dart';
import '../../../share/presentation/widgets/poster_painter.dart';

/// 足迹详情
class FootprintDetailPage extends ConsumerStatefulWidget {
  const FootprintDetailPage({super.key, required this.footprintId});

  final String footprintId;

  @override
  ConsumerState<FootprintDetailPage> createState() =>
      _FootprintDetailPageState();
}

class _FootprintDetailPageState extends ConsumerState<FootprintDetailPage> {
  Future<void> _showTripPicker(Trip? currentTrip) async {
    final fp =
        ref.read(footprintRepositoryProvider).getById(widget.footprintId);
    if (fp == null) return;
    final trips = ref.read(tripRepositoryProvider).getAll();
    if (trips.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有行程，请先创建一个行程')),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.add_location_alt_outlined,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '加入行程',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final trip in trips)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    trip.id == currentTrip?.id
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: AppColors.primary,
                  ),
                  title: Text(trip.title),
                  subtitle: Text(
                    trip.id == currentTrip?.id
                        ? '已添加'
                        : AppDateUtils.formatTripRange(
                            trip.startDate,
                            trip.endDate,
                          ),
                  ),
                  onTap: trip.id == currentTrip?.id
                      ? null
                      : () async {
                          await ref
                              .read(tripRepositoryProvider)
                              .addFootprints(trip.id, [fp.id]);
                          ref.invalidate(tripRepositoryProvider);
                          ref.invalidate(footprintRepositoryProvider);
                          if (mounted) setState(() {});
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext);
                          }
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('已加入「${trip.title}」')),
                          );
                        },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _deleteFootprint() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除足迹'),
        content: const Text('删除后地图和足迹列表将不再显示该地点，行程中的关联也会被清理。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(footprintRepositoryProvider).delete(widget.footprintId);
    ref.invalidate(footprintRepositoryProvider);
    ref.invalidate(tripRepositoryProvider);
    ref.read(selectedFootprintIdProvider.notifier).state = null;
    if (!mounted) return;
    context.go(RouteNames.footprint);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('足迹已删除')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(footprintRepositoryProvider);
    final fp = repo.getById(widget.footprintId);

    if (fp == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('足迹不存在或已被删除')),
      );
    }
    final photoRepo = ref.watch(photoRepositoryProvider);
    final photos =
        fp.photoIds.map(photoRepo.getById).whereType<Photo>().toList();
    final firstPhoto = photos.isEmpty ? null : photos.first;
    final catalogItem = const FootprintCatalogService().buildItem(
      fp,
      linkedPhotos: photos,
    );
    final currentTrip = fp.tripId == null
        ? null
        : ref.watch(tripRepositoryProvider).getById(fp.tripId!);

    return Scaffold(
      appBar: AppBar(
        title: Text(catalogItem.displayTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.playlist_add_outlined),
            tooltip: '加入行程',
            onPressed: () => _showTripPicker(currentTrip),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '编辑足迹',
            onPressed: () async {
              await context.push(
                RouteNames.footprintCreate,
                extra: {'footprintId': fp.id},
              );
              if (!mounted) return;
              ref.invalidate(footprintRepositoryProvider);
              setState(() {});
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除足迹',
            onPressed: _deleteFootprint,
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              context.push(
                RouteNames.sharePreview,
                extra: FootprintPosterData(fp),
              );
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final metrics = FootprintDetailLayoutMetrics.resolve(
            viewportWidth: constraints.maxWidth,
            viewportHeight: constraints.maxHeight,
          );
          final preview = FootprintPhotoPreview(
            photo: firstPhoto,
            width: metrics.previewWidth,
            height: metrics.previewHeightFor(firstPhoto),
          );
          final information = _FootprintPrimaryInformation(
            title: catalogItem.displayTitle,
            location: catalogItem.location.pathLabel,
            isApproximate: catalogItem.location.isApproximate,
            nearbyCityName: catalogItem.location.nearbyCityName,
            nearbyCityDistanceKm: catalogItem.location.nearbyCityDistanceKm,
            time: fp.visitTime.label,
            latitude: fp.lat,
            longitude: fp.lng,
            note: fp.note,
            trip: currentTrip,
            onOpenMap: () {
              ref.read(selectedFootprintIdProvider.notifier).state = fp.id;
              context.go(RouteNames.map);
            },
            onEdit: () async {
              await context.push(
                RouteNames.footprintCreate,
                extra: {'footprintId': fp.id},
              );
              if (!mounted) return;
              ref.invalidate(footprintRepositoryProvider);
              setState(() {});
            },
            onAddToTrip: () => _showTripPicker(currentTrip),
          );

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              metrics.horizontalPadding,
              12,
              metrics.horizontalPadding,
              28,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: FootprintDetailLayoutMetrics.maxContentWidth,
                ),
                child: metrics.isWide
                    ? Row(
                        key: const Key('footprint-detail-wide-layout'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: metrics.previewWidth,
                            child: preview,
                          ),
                          SizedBox(width: metrics.columnGap),
                          Expanded(child: information),
                        ],
                      )
                    : Column(
                        key: const Key('footprint-detail-compact-layout'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(alignment: Alignment.center, child: preview),
                          const SizedBox(height: 20),
                          information,
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Responsive measurements shared by the footprint detail page and tests.
///
/// The page switches to a two-column layout only when the information column
/// can still keep a useful reading width. Content and photo dimensions are
/// capped so a large desktop window never stretches one image indefinitely.
@immutable
class FootprintDetailLayoutMetrics {
  const FootprintDetailLayoutMetrics._({
    required this.isWide,
    required this.horizontalPadding,
    required this.contentWidth,
    required this.previewWidth,
    required this.previewMaxHeight,
    required this.columnGap,
  });

  static const double wideBreakpoint = 900;
  static const double maxContentWidth = 1280;
  static const double maxPreviewWidth = 720;
  static const double maxWidePreviewHeight = 520;
  static const double maxCompactPreviewHeight = 420;
  static const double minimumInformationWidth = 360;
  static const double widePhotoFraction = 0.55;
  static const double wideInformationFraction = 0.45;

  final bool isWide;
  final double horizontalPadding;
  final double contentWidth;
  final double previewWidth;
  final double previewMaxHeight;
  final double columnGap;

  factory FootprintDetailLayoutMetrics.resolve({
    required double viewportWidth,
    required double viewportHeight,
  }) {
    final safeWidth = viewportWidth.isFinite ? math.max(0, viewportWidth) : 0.0;
    final safeHeight =
        viewportHeight.isFinite ? math.max(0, viewportHeight) : 700.0;
    final horizontalPadding = safeWidth >= 600 ? 24.0 : 16.0;
    final contentWidth = math.min(
      maxContentWidth,
      math.max(0.0, safeWidth - horizontalPadding * 2),
    );
    const wideGap = 28.0;
    final proposedInformationWidth =
        math.max(0.0, contentWidth - wideGap) * wideInformationFraction;
    final isWide = safeWidth >= wideBreakpoint &&
        proposedInformationWidth >= minimumInformationWidth;

    if (isWide) {
      final usableWidth = math.max(0.0, contentWidth - wideGap);
      return FootprintDetailLayoutMetrics._(
        isWide: true,
        horizontalPadding: horizontalPadding,
        contentWidth: contentWidth,
        previewWidth: math.min(
          maxPreviewWidth,
          usableWidth * widePhotoFraction,
        ),
        previewMaxHeight: math.min(
          maxWidePreviewHeight,
          math.max(280, safeHeight * 0.68),
        ),
        columnGap: wideGap,
      );
    }

    return FootprintDetailLayoutMetrics._(
      isWide: false,
      horizontalPadding: horizontalPadding,
      contentWidth: contentWidth,
      previewWidth: math.min(720.0, contentWidth),
      previewMaxHeight: math.min(
        maxCompactPreviewHeight,
        math.max(220, safeHeight * 0.46),
      ),
      columnGap: 0,
    );
  }

  /// Chooses a bounded preview height without inventing a crop for portrait or
  /// landscape photos. The image itself uses [BoxFit.contain].
  double previewHeightFor(Photo? photo) {
    final width = photo?.width;
    final height = photo?.height;
    final hasDimensions =
        width != null && height != null && width > 0 && height > 0;
    final aspectRatio = hasDimensions ? width / height : 4 / 3;
    final naturalHeight = previewWidth / aspectRatio;
    final minimumHeight = math.min(isWide ? 240.0 : 200.0, previewMaxHeight);
    return naturalHeight.clamp(minimumHeight, previewMaxHeight).toDouble();
  }
}

/// Bounded footprint photo preview with an explicit full-resolution viewer.
class FootprintPhotoPreview extends StatelessWidget {
  const FootprintPhotoPreview({
    super.key,
    required this.photo,
    required this.width,
    required this.height,
  });

  final Photo? photo;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final path = photo?.path;
    final url = path != null && path.startsWith('http') ? path : null;
    final isExternalUnavailable = photo?.isExternalUnavailable ?? false;
    final hasImageSource = path != null && path.trim().isNotEmpty;
    final canOpenViewer = photo != null && !isExternalUnavailable;
    final radius = BorderRadius.circular(14);

    final previewContent = Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: hasImageSource || isExternalUnavailable
              ? Padding(
                  padding: const EdgeInsets.all(8),
                  child: TravelImage(
                    filePath: path,
                    url: url,
                    externalPhotoUnavailable: isExternalUnavailable,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    borderRadius: BorderRadius.circular(8),
                  ),
                )
              : const _MapMemoryPlaceholder(),
        ),
        const Positioned(
          left: 12,
          bottom: 12,
          child: _PhotoPreviewBadge(
            icon: Icons.add_location_alt_outlined,
            label: '照片足迹',
          ),
        ),
        if (canOpenViewer)
          const Positioned(
            right: 12,
            top: 12,
            child: _PhotoPreviewBadge(
              icon: Icons.zoom_in_outlined,
              label: '查看大图',
            ),
          ),
      ],
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width, maxHeight: height),
      child: SizedBox(
        key: const Key('footprint-photo-preview'),
        width: width,
        height: height,
        child: Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: radius,
          child: !canOpenViewer
              ? previewContent
              : Semantics(
                  button: true,
                  label: '查看高清照片',
                  child: InkWell(
                    key: const Key('footprint-photo-viewer-entry'),
                    onTap: () => showFootprintPhotoViewer(context, photo!),
                    child: previewContent,
                  ),
                ),
        ),
      ),
    );
  }
}

class _PhotoPreviewBadge extends StatelessWidget {
  const _PhotoPreviewBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: colors.primary, size: 16),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

/// Opens a full-window, zoomable viewer. Only the photo path/URL already owned
/// by Travel Mate is read; this action never uploads or rewrites the image.
Future<void> showFootprintPhotoViewer(BuildContext context, Photo photo) {
  return showDialog<void>(
    context: context,
    useSafeArea: false,
    barrierColor: Colors.black.withValues(alpha: 0.92),
    builder: (dialogContext) => _FootprintPhotoViewer(photo: photo),
  );
}

class _FootprintPhotoViewer extends StatelessWidget {
  const _FootprintPhotoViewer({required this.photo});

  final Photo photo;

  @override
  Widget build(BuildContext context) {
    final path = photo.path;
    final url = path.startsWith('http') ? path : null;
    return SizedBox.expand(
      key: const Key('footprint-photo-viewer'),
      child: Material(
        color: Colors.black,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  key: const Key('footprint-photo-interactive-viewer'),
                  minScale: 0.8,
                  maxScale: 5,
                  boundaryMargin: const EdgeInsets.all(80),
                  child: SizedBox.expand(
                    child: TravelImage(
                      filePath: path,
                      url: url,
                      externalPhotoUnavailable: photo.isExternalUnavailable,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton.filledTonal(
                  key: const Key('footprint-photo-viewer-close'),
                  tooltip: '关闭大图',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              Positioned(
                left: 20,
                bottom: 16,
                right: 20,
                child: IgnorePointer(
                  child: Text(
                    '拖动查看 · 双指或触控板缩放',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.82),
                        ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FootprintPrimaryInformation extends StatelessWidget {
  const _FootprintPrimaryInformation({
    required this.title,
    required this.location,
    required this.isApproximate,
    required this.nearbyCityName,
    required this.nearbyCityDistanceKm,
    required this.time,
    required this.latitude,
    required this.longitude,
    required this.note,
    required this.trip,
    required this.onOpenMap,
    required this.onEdit,
    required this.onAddToTrip,
  });

  final String title;
  final String location;
  final bool isApproximate;
  final String? nearbyCityName;
  final double? nearbyCityDistanceKm;
  final String time;
  final double latitude;
  final double longitude;
  final String? note;
  final Trip? trip;
  final VoidCallback onOpenMap;
  final VoidCallback onEdit;
  final VoidCallback onAddToTrip;

  @override
  Widget build(BuildContext context) {
    final nearbyDistance = nearbyCityDistanceKm;
    final nearbyLabel = nearbyCityName == null
        ? null
        : nearbyDistance == null
            ? '靠近$nearbyCityName'
            : const NearbyLocationPolicy().displayLabel(
                nearbyCityName!,
                nearbyDistance,
              );
    return Column(
      key: const Key('footprint-detail-primary-information'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _InfoChip(icon: Icons.location_on_outlined, text: location),
            if (isApproximate)
              const _InfoChip(
                icon: Icons.info_outline,
                text: '近似地区',
              ),
            _InfoChip(icon: Icons.calendar_today_outlined, text: time),
            _InfoChip(
              icon: Icons.route_outlined,
              text:
                  '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}',
            ),
            if (trip != null)
              _InfoChip(
                icon: Icons.photo_album_outlined,
                text: trip!.title,
              ),
          ],
        ),
        if (isApproximate) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                nearbyLabel == null
                    ? '该 GPS 位于没有明确行政区的区域；地图点仍显示原始拍摄位置。'
                    : '最近城市：$nearbyLabel'
                        '${nearbyDistance == null ? '' : ' · 距离约 ${nearbyDistance.round()} 公里'}。'
                        '这是近似地区，地图点仍显示原始拍摄位置。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('此刻笔记', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  note == null || note!.trim().isEmpty ? '还没有添加足迹描述' : note!,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: note == null || note!.trim().isEmpty
                            ? Theme.of(context).colorScheme.onSurfaceVariant
                            : null,
                      ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: onOpenMap,
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: const Text('在地图查看'),
            ),
            OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑足迹'),
            ),
            OutlinedButton.icon(
              onPressed: onAddToTrip,
              icon: const Icon(Icons.playlist_add_outlined),
              label: Text(trip == null ? '加入行程' : '更换行程'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _MiniMapCard(lat: latitude, lng: longitude),
      ],
    );
  }
}

class _MapMemoryPlaceholder extends StatelessWidget {
  const _MapMemoryPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CustomPaint(
        painter: _MemoryRoutePainter(),
        child: const Center(
          child: Icon(
            Icons.photo_album_outlined,
            size: 44,
            color: AppColors.primary,
          ),
        ),
      ),
    );
  }
}

class _MemoryRoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.18, size.height * 0.72)
      ..cubicTo(
        size.width * 0.3,
        size.height * 0.2,
        size.width * 0.7,
        size.height * 0.8,
        size.width * 0.84,
        size.height * 0.22,
      );
    final paint = Paint()
      ..color = AppColors.memoryRoute
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, paint);
    final dot = Paint()..color = AppColors.primary;
    canvas.drawCircle(Offset(size.width * 0.18, size.height * 0.72), 6, dot);
    canvas.drawCircle(Offset(size.width * 0.84, size.height * 0.22), 6, dot);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colors.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _MiniMapCard extends StatelessWidget {
  const _MiniMapCard({
    required this.lat,
    required this.lng,
  });

  final double lat;
  final double lng;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.public,
                color: AppColors.textOnPrimary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '已在地图上留下一个圆点：${lat.toStringAsFixed(5)}, '
                '${lng.toStringAsFixed(5)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
