import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/footprint.dart';
import '../models/flexible_time.dart';
import '../models/trip.dart';
import 'relationship_mutation_store.dart';

/// 足迹仓库
class FootprintRepository {
  FootprintRepository(
    this._db, {
    RelationshipMutationHook? onRelationshipMutation,
  }) : _relationships = RelationshipMutationStore(
          _db,
          onMutation: onRelationshipMutation,
        );

  final DatabaseService _db;
  final RelationshipMutationStore _relationships;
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
    return _db.runCompositeBusinessWrite(() async {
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
      return _relationships.putFootprint(newFp);
    });
  }

  Future<void> update(Footprint fp) async {
    await _db.runCompositeBusinessWrite(
      () => _relationships.putFootprint(fp),
    );
  }

  Future<void> delete(String id) async {
    await _db.runCompositeBusinessWrite(
      () => _relationships.deleteFootprint(id),
    );
  }
}
