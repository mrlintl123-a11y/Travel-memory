import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:image/image.dart' as img;

import '../../data/models/photo.dart';

typedef LocalImageInspectionProgress = void Function(
  int current,
  int total,
  String fileName,
);

enum PhotoMetadataStatus {
  ready,
  missingGps,
  missingTakenAt,
  insufficientMetadata,
  unreadablePath,
  unsupportedFormat,
}

class LocalImageImportCandidate {
  const LocalImageImportCandidate({
    required this.path,
    required this.fileName,
    required this.source,
    required this.status,
    required this.reason,
    this.takenAt,
    this.lat,
    this.lng,
    this.width,
    this.height,
  });

  final String path;
  final String fileName;
  final PhotoSource source;
  final PhotoMetadataStatus status;
  final String reason;
  final DateTime? takenAt;
  final double? lat;
  final double? lng;
  final int? width;
  final int? height;

  bool get hasGps => lat != null && lng != null;
  bool get hasTakenAt => takenAt != null;
  bool get canCreateFootprint => status == PhotoMetadataStatus.ready;
}

class LocalImageImportService {
  const LocalImageImportService();

  static const imageTypeGroup = XTypeGroup(
    label: '图片',
    extensions: [
      'jpg',
      'jpeg',
      'png',
      'webp',
      'tif',
      'tiff',
      'heic',
      'heif',
      'gif',
      'bmp',
    ],
    mimeTypes: [
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/tiff',
      'image/heic',
      'image/heif',
      'image/gif',
      'image/bmp',
    ],
    uniformTypeIdentifiers: ['public.image'],
    webWildCards: ['image/*'],
  );

  static const _folderImageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'tif',
    'tiff',
    'heic',
    'heif',
    'gif',
    'bmp',
  };

  static const _metadataReadableExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'tif',
    'tiff',
  };

  Future<List<LocalImageImportCandidate>> pickImageFiles({
    LocalImageInspectionProgress? onProgress,
  }) async {
    final files = await openFiles(
      acceptedTypeGroups: const [imageTypeGroup],
      confirmButtonText: '选择',
    );
    return inspectPaths(
      files.map((file) => file.path),
      source: PhotoSource.localFile,
      onProgress: onProgress,
    );
  }

  Future<List<LocalImageImportCandidate>> pickImageFolder({
    LocalImageInspectionProgress? onProgress,
  }) async {
    final folderPath = await getDirectoryPath(confirmButtonText: '选择文件夹');
    if (folderPath == null || folderPath.trim().isEmpty) return const [];

    final paths = <String>[];
    try {
      await for (final entity in Directory(
        folderPath,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File && _isFolderImagePath(entity.path)) {
          paths.add(entity.path);
        }
      }
    } on FileSystemException {
      return [
        LocalImageImportCandidate(
          path: folderPath,
          fileName: _fileName(folderPath),
          source: PhotoSource.localFolder,
          status: PhotoMetadataStatus.unreadablePath,
          reason: '文件夹无法读取，可能已被移动、外接硬盘已断开或 iCloud Drive 尚未下载。',
        ),
      ];
    }

    paths.sort();
    return inspectPaths(
      paths,
      source: PhotoSource.localFolder,
      onProgress: onProgress,
    );
  }

  Future<List<LocalImageImportCandidate>> inspectPaths(
    Iterable<String> paths, {
    required PhotoSource source,
    LocalImageInspectionProgress? onProgress,
  }) async {
    final uniquePaths = <String>{};
    final candidates = <LocalImageImportCandidate>[];
    final pathList = paths.toList();
    for (final rawPath in pathList) {
      final path = rawPath.trim();
      if (path.isEmpty || !uniquePaths.add(path)) continue;
      onProgress?.call(candidates.length + 1, pathList.length, _fileName(path));
      candidates.add(await inspectPath(path, source: source));
    }
    return candidates;
  }

  Future<LocalImageImportCandidate> inspectPath(
    String path, {
    required PhotoSource source,
  }) async {
    final fileName = _fileName(path);

    if (_looksLikeICloudPlaceholder(path)) {
      return LocalImageImportCandidate(
        path: path,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unreadablePath,
        reason: 'iCloud Drive 文件尚未下载到本机，请在 Finder 中先下载后再导入。',
      );
    }

    try {
      final file = File(path);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) {
        return LocalImageImportCandidate(
          path: path,
          fileName: fileName,
          source: source,
          status: PhotoMetadataStatus.unreadablePath,
          reason: '路径不是可读取的图片文件。',
        );
      }

      final extension = _extension(path);
      if (!_metadataReadableExtensions.contains(extension)) {
        return LocalImageImportCandidate(
          path: path,
          fileName: fileName,
          source: source,
          status: PhotoMetadataStatus.unsupportedFormat,
          reason: '格式暂不支持解析 EXIF，请使用 JPG、PNG、WebP 或 TIFF 图片。',
        );
      }

      final bytes = await file.readAsBytes();
      return inspectBytes(
        bytes,
        path: path,
        fileName: fileName,
        source: source,
      );
    } on FileSystemException {
      return LocalImageImportCandidate(
        path: path,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unreadablePath,
        reason: '文件无法读取，可能已被移动、外接硬盘已断开或 iCloud Drive 尚未下载。',
      );
    } on _UnsupportedImageFormatException catch (error) {
      return LocalImageImportCandidate(
        path: path,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unsupportedFormat,
        reason: error.message,
      );
    } catch (_) {
      return LocalImageImportCandidate(
        path: path,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unsupportedFormat,
        reason: '无法解析该图片的元数据，请确认文件格式未损坏。',
      );
    }
  }

  Future<bool> isReadableFile(String path) async {
    try {
      if (_looksLikeICloudPlaceholder(path)) return false;
      final file = File(path);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return false;
      await file.openRead(0, 1).drain<void>();
      return true;
    } catch (_) {
      return false;
    }
  }

  LocalImageImportCandidate inspectBytes(
    Uint8List bytes, {
    required String fileName,
    required PhotoSource source,
    String? path,
  }) {
    final candidatePath = path ?? fileName;
    final extension = _extension(fileName);

    if (!_metadataReadableExtensions.contains(extension)) {
      return LocalImageImportCandidate(
        path: candidatePath,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unsupportedFormat,
        reason: '格式暂不支持解析 EXIF，请使用 JPG、PNG、WebP 或 TIFF 图片。',
      );
    }

    if (bytes.isEmpty) {
      return LocalImageImportCandidate(
        path: candidatePath,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unreadablePath,
        reason: '文件为空或无法读取，可能是 iCloud Drive 文件尚未下载。',
      );
    }

    try {
      final metadata = _parseMetadata(candidatePath, extension, bytes);
      return _candidateFromMetadata(
        path: candidatePath,
        fileName: fileName,
        source: source,
        metadata: metadata,
      );
    } on _UnsupportedImageFormatException catch (error) {
      return LocalImageImportCandidate(
        path: candidatePath,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unsupportedFormat,
        reason: error.message,
      );
    } catch (_) {
      return LocalImageImportCandidate(
        path: candidatePath,
        fileName: fileName,
        source: source,
        status: PhotoMetadataStatus.unsupportedFormat,
        reason: '无法解析该图片的元数据，请确认文件格式未损坏。',
      );
    }
  }

  LocalImageImportCandidate _candidateFromMetadata({
    required String path,
    required String fileName,
    required PhotoSource source,
    required _ParsedLocalImageMetadata metadata,
  }) {
    final hasGps = metadata.lat != null && metadata.lng != null;
    final hasTakenAt = metadata.takenAt != null;

    final status = switch ((hasGps, hasTakenAt)) {
      (true, true) => PhotoMetadataStatus.ready,
      (false, true) => PhotoMetadataStatus.missingGps,
      (true, false) => PhotoMetadataStatus.missingTakenAt,
      (false, false) => PhotoMetadataStatus.insufficientMetadata,
    };

    return LocalImageImportCandidate(
      path: path,
      fileName: fileName,
      source: source,
      status: status,
      reason: _reasonFor(status),
      takenAt: metadata.takenAt,
      lat: metadata.lat,
      lng: metadata.lng,
      width: metadata.width,
      height: metadata.height,
    );
  }

  _ParsedLocalImageMetadata _parseMetadata(
    String path,
    String extension,
    Uint8List bytes,
  ) {
    if (extension == 'jpg' || extension == 'jpeg') {
      if (!_hasJpegMagic(bytes)) {
        throw const _UnsupportedImageFormatException('无法解析 JPEG 文件，请确认文件未损坏。');
      }
      final exif = img.decodeJpgExif(bytes);
      if (exif == null || exif.isEmpty) {
        return const _ParsedLocalImageMetadata();
      }
      return _metadataFromExif(exif);
    }

    final image = switch (extension) {
      'png' => img.decodePng(bytes),
      'webp' => img.decodeWebP(bytes),
      'tif' || 'tiff' => img.decodeTiff(bytes),
      _ => null,
    };

    if (image == null) {
      throw const _UnsupportedImageFormatException('无法解析该图片格式或文件已损坏。');
    }
    return _metadataFromExif(
      image.exif,
      width: image.width,
      height: image.height,
    );
  }

  _ParsedLocalImageMetadata _metadataFromExif(
    img.ExifData exif, {
    int? width,
    int? height,
  }) {
    final lat = _gpsCoordinate(
      exif,
      coordinateTag: 0x0002,
      refTag: 0x0001,
      positiveRef: 'N',
      negativeRef: 'S',
      maxAbs: 90,
    );
    final lng = _gpsCoordinate(
      exif,
      coordinateTag: 0x0004,
      refTag: 0x0003,
      positiveRef: 'E',
      negativeRef: 'W',
      maxAbs: 180,
    );
    final hasZeroCoordinate = lat == 0 && lng == 0;

    return _ParsedLocalImageMetadata(
      lat: hasZeroCoordinate ? null : lat,
      lng: hasZeroCoordinate ? null : lng,
      takenAt: _takenAtFromExif(exif),
      width: _intTag(exif, const [0xA002, 0x0100]) ?? width,
      height: _intTag(exif, const [0xA003, 0x0101]) ?? height,
    );
  }

  DateTime? _takenAtFromExif(img.ExifData exif) {
    return _parseExifDateTime(
          _tagString(exif, 0x9003),
          offset: _tagString(exif, 0x9011),
        ) ??
        _parseExifDateTime(
          _tagString(exif, 0x9004),
          offset: _tagString(exif, 0x9012),
        ) ??
        _parseGpsDateTime(exif) ??
        _parseExifDateTime(
          _tagString(exif, 0x0132),
          offset: _tagString(exif, 0x9010),
        );
  }

  DateTime? _parseExifDateTime(String? value, {String? offset}) {
    final text = value?.replaceAll('\u0000', '').trim();
    if (text == null || text.isEmpty || text.startsWith('0000')) return null;
    final match = RegExp(
      r'^(\d{4})[:\-](\d{2})[:\-](\d{2})[ T](\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(text);
    if (match == null) return null;

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    final cleanOffset = offset?.trim();

    if (cleanOffset != null &&
        RegExp(r'^[+\-]\d{2}:\d{2}$').hasMatch(cleanOffset)) {
      final iso = '${_four(year)}-${_two(month)}-${_two(day)}T'
          '${_two(hour)}:${_two(minute)}:${_two(second)}$cleanOffset';
      return DateTime.parse(iso).toLocal();
    }

    return DateTime(year, month, day, hour, minute, second);
  }

  DateTime? _parseGpsDateTime(img.ExifData exif) {
    final dateText = _tagString(exif, 0x001D);
    final timeValue = _findTag(exif, 0x0007);
    if (dateText == null || timeValue == null || timeValue.length < 3) {
      return null;
    }

    final dateMatch = RegExp(
      r'^(\d{4})[:\-](\d{2})[:\-](\d{2})$',
    ).firstMatch(dateText.trim());
    if (dateMatch == null) return null;

    final year = int.parse(dateMatch.group(1)!);
    final month = int.parse(dateMatch.group(2)!);
    final day = int.parse(dateMatch.group(3)!);
    final hour = timeValue.toRational(0).toDouble().round();
    final minute = timeValue.toRational(1).toDouble().round();
    final secondsWithFraction = timeValue.toRational(2).toDouble();
    final second = secondsWithFraction.floor();
    final millisecond = ((secondsWithFraction - second) * 1000).round();

    return DateTime.utc(
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
    ).toLocal();
  }

  double? _gpsCoordinate(
    img.ExifData exif, {
    required int coordinateTag,
    required int refTag,
    required String positiveRef,
    required String negativeRef,
    required double maxAbs,
  }) {
    final value = _findTag(exif, coordinateTag);
    final ref = _tagString(exif, refTag)?.toUpperCase();
    if (value == null || ref == null || ref.isEmpty) return null;
    if (ref != positiveRef && ref != negativeRef) return null;

    final coordinate = _coordinateFromValue(value);
    if (coordinate == null || coordinate.isNaN || coordinate.isInfinite) {
      return null;
    }

    final signed = ref == negativeRef ? -coordinate.abs() : coordinate.abs();
    if (signed.abs() > maxAbs) return null;
    return signed;
  }

  double? _coordinateFromValue(img.IfdValue value) {
    if (value.length >= 3) {
      final degrees = value.toRational(0).toDouble();
      final minutes = value.toRational(1).toDouble();
      final seconds = value.toRational(2).toDouble();
      return degrees + minutes / 60 + seconds / 3600;
    }
    if (value.length == 1) return value.toDouble();
    return null;
  }

  int? _intTag(img.ExifData exif, List<int> tags) {
    for (final tag in tags) {
      final value = _findTag(exif, tag);
      final number = value?.toInt();
      if (number != null && number > 0) return number;
    }
    return null;
  }

  String? _tagString(img.ExifData exif, int tag) {
    final text = _findTag(
      exif,
      tag,
    )?.toString().replaceAll('\u0000', '').trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  img.IfdValue? _findTag(img.ExifData exif, int tag) {
    for (final directory in exif.directories.values) {
      if (directory.containsKey(tag)) return directory[tag];
      for (final subDirectory in directory.sub.directories.values) {
        if (subDirectory.containsKey(tag)) return subDirectory[tag];
      }
    }
    return null;
  }

  static bool _hasJpegMagic(Uint8List bytes) {
    return bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  }

  static bool _isFolderImagePath(String path) {
    return _folderImageExtensions.contains(_extension(path)) ||
        _looksLikeICloudPlaceholder(path);
  }

  static bool _looksLikeICloudPlaceholder(String path) {
    return path.toLowerCase().endsWith('.icloud');
  }

  static String _extension(String path) {
    final name = _fileName(path).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1);
  }

  static String _fileName(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }

  static String _reasonFor(PhotoMetadataStatus status) {
    return switch (status) {
      PhotoMetadataStatus.ready => '包含 GPS 和拍摄时间，可生成足迹。',
      PhotoMetadataStatus.missingGps => '缺少 GPS 定位信息，不会生成足迹。',
      PhotoMetadataStatus.missingTakenAt => '缺少拍摄时间，不会生成足迹。',
      PhotoMetadataStatus.insufficientMetadata => '未读取到 GPS 和拍摄时间，不会生成足迹。',
      PhotoMetadataStatus.unreadablePath => '文件路径不可读。',
      PhotoMetadataStatus.unsupportedFormat => '格式暂不支持解析 EXIF。',
    };
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
  static String _four(int value) => value.toString().padLeft(4, '0');
}

class _ParsedLocalImageMetadata {
  const _ParsedLocalImageMetadata({
    this.takenAt,
    this.lat,
    this.lng,
    this.width,
    this.height,
  });

  final DateTime? takenAt;
  final double? lat;
  final double? lng;
  final int? width;
  final int? height;
}

class _UnsupportedImageFormatException implements Exception {
  const _UnsupportedImageFormatException(this.message);

  final String message;
}
