import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/footprint.dart';
import '../models/photo.dart';

/// 照片仓库
class PhotoRepository {
  PhotoRepository(this._db);
  final DatabaseService _db;
  static const _uuid = Uuid();

  List<Photo> getAll() {
    return _db.photos.values
        .map((e) => Photo.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Photo? getById(String id) {
    final raw = _db.photos.get(id);
    if (raw == null) return null;
    return Photo.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  List<Photo> getByFootprint(String footprintId) {
    return getAll().where((p) => p.footprintId == footprintId).toList();
  }

  /// 携带 GPS 信息的照片，用于导入时聚合打点
  List<Photo> getGpsPhotos() => getAll().where((p) => p.hasGps).toList();

  Future<Photo> create(Photo photo) async {
    final id = photo.id.isEmpty ? _uuid.v4() : photo.id;
    final newPhoto = Photo(
      id: id,
      path: photo.path,
      lat: photo.lat,
      lng: photo.lng,
      takenAt: photo.takenAt,
      width: photo.width,
      height: photo.height,
      source: photo.source,
      footprintId: photo.footprintId,
      tripId: photo.tripId,
      note: photo.note,
    );
    await _db.photos.put(id, newPhoto.toJson());
    return newPhoto;
  }

  Future<void> update(Photo photo) async {
    await _db.photos.put(photo.id, photo.toJson());
  }

  Future<void> delete(String id) async {
    for (final raw in _db.footprints.values) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      if (!footprint.photoIds.contains(id)) continue;
      await _db.footprints.put(
        footprint.id,
        footprint
            .copyWith(
              photoIds:
                  footprint.photoIds.where((photoId) => photoId != id).toList(),
            )
            .toJson(),
      );
    }
    await _db.photos.delete(id);
  }

  Future<void> deleteMany(Iterable<String> ids) async {
    for (final id in ids) {
      await delete(id);
    }
  }
}
