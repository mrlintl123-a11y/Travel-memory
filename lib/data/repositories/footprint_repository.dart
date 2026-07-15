import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/footprint.dart';
import '../models/flexible_time.dart';
import '../models/trip.dart';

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
    final tripRaw = _db.trips.get(tripId);
    final linkedIds = tripRaw == null
        ? const <String>{}
        : Trip.fromJson(Map<String, dynamic>.from(tripRaw as Map))
            .footprintIds
            .toSet();
    final list = getAll()
        .where((f) => f.tripId == tripId || linkedIds.contains(f.id))
        .toList();
    list.sort(
      (a, b) {
        final comparison = FlexibleTime.compare(a.visitTime, b.visitTime);
        return comparison != 0 ? comparison : a.id.compareTo(b.id);
      },
    );
    return list;
  }

  Future<Footprint> create(Footprint fp) async {
    return _db.runBusinessWrite(() async {
      final id = fp.id.isEmpty ? _uuid.v4() : fp.id;
      final newFp = Footprint(
        id: id,
        name: fp.name,
        lat: fp.lat,
        lng: fp.lng,
        address: fp.address,
        placeName: fp.placeName,
        city: fp.city,
        region: fp.region,
        country: fp.country,
        countryCode: fp.countryCode,
        administrativeArea: fp.administrativeArea,
        subAdministrativeArea: fp.subAdministrativeArea,
        district: fp.district,
        nearbyCityName: fp.nearbyCityName,
        nearbyCityDistanceKm: fp.nearbyCityDistanceKm,
        locationSource: fp.locationSource,
        geocodingStatus: fp.geocodingStatus,
        geocodedAt: fp.geocodedAt,
        geocodingProvider: fp.geocodingProvider,
        coordinateSystem: fp.coordinateSystem,
        type: fp.type,
        note: fp.note,
        photoIds: fp.photoIds,
        rating: fp.rating,
        visitedAt: fp.visitedAt,
        tripId: fp.tripId,
        createdAt: DateTime.now(),
        timePrecision: fp.timePrecision,
        visitedYear: fp.visitedYear,
        visitedMonth: fp.visitedMonth,
        visitedDay: fp.visitedDay,
      );
      await _db.footprints.put(id, newFp.toJson());
      return newFp;
    });
  }

  Future<void> update(Footprint fp) async {
    await _db.runBusinessWrite(
      () => _db.footprints.put(fp.id, fp.toJson()),
    );
  }

  Future<void> delete(String id) async {
    await _db.runBusinessWrite(() => _delete(id));
  }

  Future<void> _delete(String id) async {
    final footprint = getById(id);
    final photoIds = footprint?.photoIds.toSet() ?? const <String>{};

    for (final raw in _db.trips.values) {
      final trip = Trip.fromJson(Map<String, dynamic>.from(raw as Map));
      if (!trip.footprintIds.contains(id)) continue;
      await _db.trips.put(
        trip.id,
        trip
            .copyWith(
              footprintIds:
                  trip.footprintIds.where((item) => item != id).toList(),
            )
            .toJson(),
      );
    }

    for (final raw in _db.photos.values) {
      final data = Map<String, dynamic>.from(raw as Map);
      final photoId = data['id'] as String?;
      if (data['footprintId'] == id ||
          (photoId != null && photoIds.contains(photoId))) {
        data['footprintId'] = null;
        data['tripId'] = null;
        await _db.photos.put(data['id'] as String, data);
      }
    }

    await _db.footprints.delete(id);
  }
}
