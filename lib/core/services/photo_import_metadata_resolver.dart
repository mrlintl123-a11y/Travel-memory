import 'dart:typed_data';

import '../../data/models/photo.dart';
import 'local_image_import_service.dart';

typedef PhotoGps = ({double lat, double lng});

class PhotoImportMetadataResult {
  const PhotoImportMetadataResult({
    this.lat,
    this.lng,
    this.takenAt,
    this.width,
    this.height,
    this.warning,
  });

  final double? lat;
  final double? lng;
  final DateTime? takenAt;
  final int? width;
  final int? height;
  final String? warning;

  bool get hasGps => lat != null && lng != null;
}

class PhotoImportMetadataResolver {
  const PhotoImportMetadataResolver({
    LocalImageImportService localImportService =
        const LocalImageImportService(),
  }) : _localImportService = localImportService;

  final LocalImageImportService _localImportService;

  Future<PhotoImportMetadataResult> resolve({
    required String fileName,
    PhotoGps? embeddedGps,
    Future<PhotoGps?> Function()? asyncGpsLoader,
    Future<bool?> Function()? originLocallyAvailableLoader,
    Future<LocalImageImportCandidate?> Function()? originMetadataLoader,
    Future<Uint8List?> Function()? originBytesLoader,
    DateTime? fallbackTakenAt,
    int? fallbackWidth,
    int? fallbackHeight,
    PhotoSource source = PhotoSource.gallery,
  }) async {
    var gps = _validGps(embeddedGps?.lat, embeddedGps?.lng);
    if (gps == null && asyncGpsLoader != null) {
      gps = _validGpsFromRecord(await _tryLoad(asyncGpsLoader));
    }

    LocalImageImportCandidate? metadata;
    String? metadataWarning;

    if (originMetadataLoader != null) {
      final candidate = await _tryLoad(originMetadataLoader);
      if (candidate != null) {
        if (candidate.status == PhotoMetadataStatus.unreadablePath) {
          metadataWarning = candidate.reason;
        } else if (candidate.status != PhotoMetadataStatus.unsupportedFormat) {
          metadata = candidate;
        }
      }
    }

    if ((metadata == null || !metadata.hasGps) && originBytesLoader != null) {
      final bytes = await _tryLoad(originBytesLoader);
      if (bytes != null) {
        final candidate = _localImportService.inspectBytes(
          bytes,
          fileName: fileName,
          source: source,
        );
        if (candidate.status != PhotoMetadataStatus.unsupportedFormat) {
          metadata = _preferRicherMetadata(metadata, candidate);
        }
      }
    }

    gps ??= _validGps(metadata?.lat, metadata?.lng);
    final originLocallyAvailable = originLocallyAvailableLoader == null
        ? null
        : await _tryLoad(originLocallyAvailableLoader);

    return PhotoImportMetadataResult(
      lat: gps?.lat,
      lng: gps?.lng,
      takenAt: metadata?.takenAt ?? _validTakenAt(fallbackTakenAt),
      width: metadata?.width ?? fallbackWidth,
      height: metadata?.height ?? fallbackHeight,
      warning: gps == null
          ? _gpsWarning(
              fileName: fileName,
              originLocallyAvailable: originLocallyAvailable,
              metadataWarning: metadataWarning,
            )
          : null,
    );
  }

  LocalImageImportCandidate _preferRicherMetadata(
    LocalImageImportCandidate? current,
    LocalImageImportCandidate next,
  ) {
    if (current == null) return next;
    if (!current.hasGps && next.hasGps) return next;
    if (!current.hasTakenAt && next.hasTakenAt) return next;
    return current;
  }

  PhotoGps? _validGpsFromRecord(PhotoGps? gps) {
    return _validGps(gps?.lat, gps?.lng);
  }

  PhotoGps? _validGps(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    if (lat == 0 && lng == 0) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return (lat: lat, lng: lng);
  }

  DateTime? _validTakenAt(DateTime? value) {
    if (value == null || value.millisecondsSinceEpoch <= 0) return null;
    return value;
  }

  String? _gpsWarning({
    required String fileName,
    required bool? originLocallyAvailable,
    required String? metadataWarning,
  }) {
    if (originLocallyAvailable == false) {
      return '$fileName 的 iCloud 原图尚未下载，未能读取原图 GPS。请在系统照片中先下载原图后重新导入。';
    }
    if (metadataWarning != null && metadataWarning.trim().isNotEmpty) {
      return '$fileName 的原图无法读取：$metadataWarning';
    }
    if (_isHeic(fileName)) {
      return '$fileName 未从系统相册获得 GPS；HEIC 原图 EXIF 当前无法直接解析，请确认照片包含定位且原图已下载。';
    }
    return null;
  }

  bool _isHeic(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.heic') || lower.endsWith('.heif');
  }

  Future<T?> _tryLoad<T>(Future<T?> Function() loader) async {
    try {
      return await loader();
    } catch (_) {
      return null;
    }
  }
}
