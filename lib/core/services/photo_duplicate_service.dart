import 'dart:io';

import '../../data/models/photo.dart';
import '../../data/repositories/photo_repository.dart';
import 'imported_photo_storage_service.dart';

enum PhotoDuplicateConfidence { strong, suspected }

class PhotoDuplicateGroup {
  const PhotoDuplicateGroup({
    required this.id,
    required this.photos,
    required this.confidence,
    required this.reasons,
    required this.recommendedKeepId,
  });

  final String id;
  final List<Photo> photos;
  final PhotoDuplicateConfidence confidence;
  final List<String> reasons;
  final String recommendedKeepId;
}

typedef DuplicateScanProgress = void Function(
  int current,
  int total,
  String fileName,
);

class PhotoDuplicateService {
  const PhotoDuplicateService({
    ImportedPhotoStorageService storage = const ImportedPhotoStorageService(),
  }) : _storage = storage;

  final ImportedPhotoStorageService _storage;

  Future<List<PhotoDuplicateGroup>> scan(
    PhotoRepository repository, {
    DuplicateScanProgress? onProgress,
  }) async {
    final photos = repository.getAll();
    final infos = <_PhotoScanInfo>[];
    for (var index = 0; index < photos.length; index++) {
      final photo = photos[index];
      onProgress?.call(index + 1, photos.length, _fileName(photo));
      final info = await _inspect(photo);
      infos.add(info);
      if ((photo.contentHash == null && info.contentHash != null) ||
          (photo.fileSize == null && info.fileSize != null)) {
        await repository.update(
          photo.copyWith(
            contentHash: info.contentHash,
            fileSize: info.fileSize,
          ),
        );
      }
    }

    final strong = _strongGroups(infos);
    final strongPhotoIds =
        strong.expand((group) => group.photos).map((photo) => photo.id).toSet();
    final remaining =
        infos.where((info) => !strongPhotoIds.contains(info.photo.id)).toList();
    final suspected = _suspectedGroups(remaining);
    return [...strong, ...suspected]..sort((a, b) {
        final confidence = a.confidence.index.compareTo(b.confidence.index);
        if (confidence != 0) return confidence;
        return b.photos.length.compareTo(a.photos.length);
      });
  }

  Future<_PhotoScanInfo> _inspect(Photo photo) async {
    final isPrivateCopy = await _storage.isPrivateCopyPath(photo.path);
    if (photo.path.startsWith('http://') || photo.path.startsWith('https://')) {
      return _PhotoScanInfo(
        photo: photo,
        pathExists: false,
        isPrivateCopy: isPrivateCopy,
      );
    }
    final file = File(photo.path);
    try {
      if (!await file.exists()) {
        return _PhotoScanInfo(
          photo: photo,
          pathExists: false,
          isPrivateCopy: isPrivateCopy,
        );
      }
      final stat = await file.stat();
      final contentHash = photo.contentHash ??
          await _storage
              .contentHashForFile(file)
              .timeout(const Duration(seconds: 30));
      return _PhotoScanInfo(
        photo: photo,
        pathExists: true,
        fileSize: photo.fileSize ?? stat.size,
        contentHash: contentHash,
        isPrivateCopy: isPrivateCopy,
      );
    } catch (_) {
      return _PhotoScanInfo(
        photo: photo,
        pathExists: false,
        fileSize: photo.fileSize,
        contentHash: photo.contentHash,
        isPrivateCopy: isPrivateCopy,
      );
    }
  }

  List<PhotoDuplicateGroup> _strongGroups(List<_PhotoScanInfo> infos) {
    final union = _UnionFind(infos.length);
    final keyOwner = <String, int>{};

    for (var index = 0; index < infos.length; index++) {
      final info = infos[index];
      for (final key in _strongKeys(info)) {
        final owner = keyOwner[key.key];
        if (owner == null) {
          keyOwner[key.key] = index;
        } else {
          union.join(owner, index);
        }
      }
    }

    return _buildGroups(
      infos,
      union,
      confidence: PhotoDuplicateConfidence.strong,
      reasonsForGroup: _strongReasonsForGroup,
    );
  }

  List<String> _strongReasonsForGroup(List<_PhotoScanInfo> infos) {
    final reasons = <String>[];
    bool hasRepeated(Iterable<String?> values) {
      final seen = <String>{};
      for (final value in values) {
        if (value == null || value.isEmpty) continue;
        if (!seen.add(value)) return true;
      }
      return false;
    }

    if (hasRepeated(infos.map((info) => info.contentHash))) {
      reasons.add('照片内容哈希完全相同');
    }
    if (hasRepeated(infos.map((info) => info.photo.assetId))) {
      reasons.add('系统相册 assetId 相同');
    }
    if (hasRepeated(
      infos.map((info) => info.isPrivateCopy ? info.photo.path : null),
    )) {
      reasons.add('App 私有副本路径相同');
    }
    final sourceKeys = infos.map((info) {
      final photo = info.photo;
      if (info.contentHash != null ||
          photo.sourcePath == null ||
          info.fileSize == null ||
          photo.sourceModifiedAt == null) {
        return null;
      }
      return '${photo.sourcePath}:${info.fileSize}:'
          '${photo.sourceModifiedAt!.millisecondsSinceEpoch}';
    });
    if (hasRepeated(sourceKeys)) {
      reasons.add('来源路径、文件大小和修改时间相同');
    }
    return reasons.isEmpty ? const ['稳定照片标识一致'] : reasons;
  }

  Iterable<_DuplicateKey> _strongKeys(_PhotoScanInfo info) sync* {
    final photo = info.photo;
    final hash = info.contentHash?.trim();
    if (hash != null && hash.isNotEmpty) {
      yield _DuplicateKey('hash:$hash');
    }
    final assetId = photo.assetId?.trim();
    if (assetId != null && assetId.isNotEmpty) {
      yield _DuplicateKey('asset:$assetId');
    }
    if (info.isPrivateCopy && photo.path.trim().isNotEmpty) {
      yield _DuplicateKey('privatePath:${photo.path}');
    }
    final sourcePath = photo.sourcePath?.trim();
    if (hash == null &&
        sourcePath != null &&
        sourcePath.isNotEmpty &&
        info.fileSize != null &&
        photo.sourceModifiedAt != null) {
      yield _DuplicateKey(
        'source:$sourcePath:${info.fileSize}:'
        '${photo.sourceModifiedAt!.millisecondsSinceEpoch}',
      );
    }
  }

  List<PhotoDuplicateGroup> _suspectedGroups(List<_PhotoScanInfo> infos) {
    final union = _UnionFind(infos.length);
    for (var first = 0; first < infos.length; first++) {
      for (var second = first + 1; second < infos.length; second++) {
        final reasons = _suspectedReasons(infos[first], infos[second]);
        if (reasons.length < 3) continue;
        union.join(first, second);
      }
    }
    return _buildGroups(
      infos,
      union,
      confidence: PhotoDuplicateConfidence.suspected,
      reasonsForGroup: _suspectedReasonsForGroup,
    );
  }

  List<String> _suspectedReasonsForGroup(List<_PhotoScanInfo> infos) {
    final reasons = <String>{};
    for (var first = 0; first < infos.length; first++) {
      for (var second = first + 1; second < infos.length; second++) {
        final pairReasons = _suspectedReasons(infos[first], infos[second]);
        if (pairReasons.length >= 3) reasons.addAll(pairReasons);
      }
    }
    return reasons.isEmpty ? const ['多项照片元数据接近'] : reasons.toList();
  }

  List<String> _suspectedReasons(_PhotoScanInfo a, _PhotoScanInfo b) {
    final reasons = <String>[];
    if (_normalizedFileName(a.photo) == _normalizedFileName(b.photo)) {
      reasons.add('文件名相似');
    }
    final firstTime = a.photo.takenAt;
    final secondTime = b.photo.takenAt;
    if (firstTime != null &&
        secondTime != null &&
        firstTime.difference(secondTime).abs() <= const Duration(seconds: 5)) {
      reasons.add('拍摄时间非常接近');
    }
    if (a.photo.width != null &&
        a.photo.height != null &&
        a.photo.width == b.photo.width &&
        a.photo.height == b.photo.height) {
      reasons.add('图片尺寸相同');
    }
    final firstSize = a.fileSize;
    final secondSize = b.fileSize;
    if (firstSize != null && secondSize != null) {
      final maxSize = firstSize > secondSize ? firstSize : secondSize;
      if (maxSize > 0 && (firstSize - secondSize).abs() / maxSize <= 0.03) {
        reasons.add('文件大小接近');
      }
    }
    if (a.photo.hasGps && b.photo.hasGps) {
      final latDiff = (a.photo.lat! - b.photo.lat!).abs();
      final lngDiff = (a.photo.lng! - b.photo.lng!).abs();
      if (latDiff <= 0.0005 && lngDiff <= 0.0005) {
        reasons.add('GPS 坐标接近');
      }
    }
    return reasons;
  }

  List<PhotoDuplicateGroup> _buildGroups(
    List<_PhotoScanInfo> infos,
    _UnionFind union, {
    required PhotoDuplicateConfidence confidence,
    required List<String> Function(List<_PhotoScanInfo>) reasonsForGroup,
  }) {
    final buckets = <int, List<_PhotoScanInfo>>{};
    for (var index = 0; index < infos.length; index++) {
      buckets.putIfAbsent(union.root(index), () => []).add(infos[index]);
    }
    final groups = <PhotoDuplicateGroup>[];
    for (final bucket in buckets.values.where((items) => items.length > 1)) {
      final sorted = [...bucket]..sort(_compareKeepPriority);
      final ids = sorted.map((info) => info.photo.id).toList()..sort();
      groups.add(
        PhotoDuplicateGroup(
          id: '${confidence.name}:${ids.join(':')}',
          photos: sorted.map((info) => info.photo).toList(),
          confidence: confidence,
          reasons: reasonsForGroup(bucket),
          recommendedKeepId: sorted.first.photo.id,
        ),
      );
    }
    return groups;
  }

  int _compareKeepPriority(_PhotoScanInfo a, _PhotoScanInfo b) {
    int compareBool(bool first, bool second) =>
        (second ? 1 : 0).compareTo(first ? 1 : 0);

    var result = compareBool(a.photo.hasGps, b.photo.hasGps);
    if (result != 0) return result;
    result = b.photo.captureTime.precision.index.compareTo(
      a.photo.captureTime.precision.index,
    );
    if (result != 0) return result;
    result = compareBool(_isAssociated(a.photo), _isAssociated(b.photo));
    if (result != 0) return result;
    result = compareBool(a.pathExists, b.pathExists);
    if (result != 0) return result;
    final aPixels = (a.photo.width ?? 0) * (a.photo.height ?? 0);
    final bPixels = (b.photo.width ?? 0) * (b.photo.height ?? 0);
    result = bPixels.compareTo(aPixels);
    if (result != 0) return result;
    // Legacy records predate importedAt, so treat a missing value as older.
    final aImported = a.photo.importedAt?.millisecondsSinceEpoch ?? 0;
    final bImported = b.photo.importedAt?.millisecondsSinceEpoch ?? 0;
    result = aImported.compareTo(bImported);
    if (result != 0) return result;
    return a.photo.id.compareTo(b.photo.id);
  }

  bool _isAssociated(Photo photo) =>
      photo.footprintId != null || photo.tripId != null;

  String _normalizedFileName(Photo photo) {
    final raw = photo.originalFileName ?? _fileName(photo);
    final slash = raw.lastIndexOf('/');
    final name = slash < 0 ? raw : raw.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return stem
        .toLowerCase()
        .replaceAll(RegExp(r'-[0-9a-f]{20}$'), '')
        .replaceAll(RegExp(r'\s*\(\d+\)$'), '')
        .replaceAll(RegExp(r'[-_ ]?(copy|副本)$'), '')
        .replaceAll(RegExp(r'[^a-z0-9\u3400-\u9fff]+'), '');
  }

  String _fileName(Photo photo) {
    final path = photo.path;
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }
}

class _PhotoScanInfo {
  const _PhotoScanInfo({
    required this.photo,
    required this.pathExists,
    required this.isPrivateCopy,
    this.fileSize,
    this.contentHash,
  });

  final Photo photo;
  final bool pathExists;
  final bool isPrivateCopy;
  final int? fileSize;
  final String? contentHash;
}

class _DuplicateKey {
  const _DuplicateKey(this.key);

  final String key;
}

class _UnionFind {
  _UnionFind(int length) : _parents = List.generate(length, (index) => index);

  final List<int> _parents;

  int root(int value) {
    if (_parents[value] != value) {
      _parents[value] = root(_parents[value]);
    }
    return _parents[value];
  }

  void join(int first, int second) {
    final firstRoot = root(first);
    final secondRoot = root(second);
    if (firstRoot != secondRoot) _parents[secondRoot] = firstRoot;
  }
}
