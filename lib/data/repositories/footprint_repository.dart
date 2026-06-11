import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/footprint.dart';

/// 足迹仓库
class FootprintRepository {
  FootprintRepository(this._db);
  final DatabaseService _db;
  static const _uuid = Uuid();

  List<Footprint> getAll() {
    return _db.footprints.values
        .map((e) => Footprint.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Footprint? getById(String id) {
    final raw = _db.footprints.get(id);
    if (raw == null) return null;
    return Footprint.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  /// 按行程筛选
  List<Footprint> getByTrip(String tripId) {
    return getAll().where((f) => f.tripId == tripId).toList();
  }

  Future<Footprint> create(Footprint fp) async {
    final id = fp.id.isEmpty ? _uuid.v4() : fp.id;
    final newFp = Footprint(
      id: id,
      name: fp.name,
      lat: fp.lat,
      lng: fp.lng,
      address: fp.address,
      city: fp.city,
      country: fp.country,
      type: fp.type,
      note: fp.note,
      photoIds: fp.photoIds,
      rating: fp.rating,
      visitedAt: fp.visitedAt,
      tripId: fp.tripId,
      createdAt: DateTime.now(),
    );
    await _db.footprints.put(id, newFp.toJson());
    return newFp;
  }

  Future<void> update(Footprint fp) async {
    await _db.footprints.put(fp.id, fp.toJson());
  }

  Future<void> delete(String id) async {
    await _db.footprints.delete(id);
  }
}
