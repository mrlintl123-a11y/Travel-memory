import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/services/coordinate_transform_service.dart';
import '../../../../core/services/photo_map_point_selection.dart';
import '../../../../core/services/reverse_geocoding_service.dart';

Future<PhotoMapPointSelection?> showPhotoMapPickerDialog(
  BuildContext context, {
  double? initialLat,
  double? initialLng,
}) {
  return showDialog<PhotoMapPointSelection>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PhotoMapPickerDialog(
      initialLat: initialLat,
      initialLng: initialLng,
    ),
  );
}

/// Interactive map picker shared by imported-photo editing and import review.
class PhotoMapPickerDialog extends StatefulWidget {
  const PhotoMapPickerDialog({
    super.key,
    this.initialLat,
    this.initialLng,
    this.reverseGeocodingService,
    this.showMapTiles = true,
  });

  final double? initialLat;
  final double? initialLng;
  final ReverseGeocodingService? reverseGeocodingService;

  /// Tests and offline hosts may render the interactive map without fetching
  /// tiles. Point selection behaves identically.
  final bool showMapTiles;

  @override
  State<PhotoMapPickerDialog> createState() => _PhotoMapPickerDialogState();
}

class _PhotoMapPickerDialogState extends State<PhotoMapPickerDialog> {
  PhotoMapPointSelection? _selection;
  bool _resolving = false;
  String? _locationMessage;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (_isValid(widget.initialLat, widget.initialLng)) {
      _selection = PhotoMapPointSelection(
        lat: widget.initialLat!,
        lng: widget.initialLng!,
      );
      _locationMessage = '当前坐标已选中；也可以点击地图改选';
    }
  }

  bool _isValid(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    return const CoordinateTransformService().isValidCoordinate(lat, lng);
  }

  LatLng get _initialCenter {
    if (_isValid(widget.initialLat, widget.initialLng)) {
      return LatLng(widget.initialLat!, widget.initialLng!);
    }
    return const LatLng(20, 0);
  }

  Future<void> _select(LatLng point) async {
    final generation = ++_requestGeneration;
    final pending =
        PhotoMapPointSelection(lat: point.latitude, lng: point.longitude);
    setState(() {
      _selection = pending;
      _resolving = true;
      _locationMessage = '正在识别附近地点…';
    });

    try {
      final service =
          widget.reverseGeocodingService ?? defaultReverseGeocodingService();
      final result = await reverseGeocodeIfValid(
        service,
        lat: pending.lat,
        lng: pending.lng,
      );
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _selection = pending.copyWith(location: result);
        _resolving = false;
        _locationMessage = _locationLabel(result) ?? '未识别到地区，仍可保存此 GPS';
      });
    } on GeocodingServiceException catch (error) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _resolving = false;
        _locationMessage = '${error.message}；仍可保存此 GPS';
      });
    } catch (_) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _resolving = false;
        _locationMessage = '附近地点识别失败，仍可保存此 GPS';
      });
    }
  }

  void _confirm() {
    final selection = _selection;
    if (selection == null || !selection.isValid) return;
    Navigator.of(context).pop(
      selection.copyWith(confirmedAt: DateTime.now()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final center = _initialCenter;
    final selection = _selection;
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 720,
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '地图选点',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    key: const Key('photo-map-picker-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '取消',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '点击地图选择真实拍摄坐标。只有确认后才会写入照片。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SizedBox(
                  key: const Key('photo-map-picker-map'),
                  height: 360,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: FlutterMap(
                        options: MapOptions(
                          initialCenter: center,
                          initialZoom:
                              _isValid(widget.initialLat, widget.initialLng)
                                  ? 13
                                  : 2,
                          onTap: (_, point) => _select(point),
                        ),
                        children: [
                          if (widget.showMapTiles)
                            TileLayer(
                              urlTemplate:
                                  'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName:
                                  'com.travel.mate.travel_mate',
                            ),
                          if (selection != null)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: LatLng(selection.lat, selection.lng),
                                  width: 48,
                                  height: 48,
                                  child: const Icon(
                                    Icons.location_on,
                                    size: 44,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          if (widget.showMapTiles)
                            const RichAttributionWidget(
                              showFlutterMapAttribution: false,
                              attributions: [
                                TextSourceAttribution(
                                  'OpenStreetMap contributors',
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (selection == null)
                const Text('尚未选择坐标')
              else ...[
                SelectableText(
                  '${selection.lat.toStringAsFixed(6)}, '
                  '${selection.lng.toStringAsFixed(6)}',
                  key: const Key('photo-map-picker-coordinate'),
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_resolving) ...[
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        _locationMessage ?? '坐标已选择',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('photo-map-picker-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('photo-map-picker-confirm'),
                    onPressed: selection != null && selection.isValid
                        ? _confirm
                        : null,
                    icon: const Icon(Icons.check),
                    label: const Text('使用此坐标'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _locationLabel(ReverseGeocodingResult? result) {
    if (result == null) return null;
    final parts = <String?>[
      result.placeName,
      result.district,
      result.city,
      result.effectiveAdministrativeArea,
      result.country,
    ]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    return parts.isEmpty ? null : parts.join(' · ');
  }
}
