import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/footprint.dart';
import '../models/trip.dart';

/// 行程仓库
class TripRepository {
  TripRepository(this._db);
  final DatabaseService _db;
  static const _uuid = Uuid();

  /// 全部行程
  List<Trip> getAll() {
    return _db.trips.values
        .map((e) => Trip.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => b.startDate.compareTo(a.startDate));
  }

  Trip? getById(String id) {
    final raw = _db.trips.get(id);
    if (raw == null) return null;
    return Trip.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  Future<Trip> create(Trip trip) async {
    return _db.runBusinessWrite(() async {
      final id = trip.id.isEmpty ? _uuid.v4() : trip.id;
      final newTrip = Trip(
        id: id,
        title: trip.title,
        startDate: trip.startDate,
        endDate: trip.endDate,
        cover: trip.cover,
        description: trip.description,
        status: trip.status,
        destinations: trip.destinations,
        footprintIds: trip.footprintIds,
        guideId: trip.guideId,
        budget: trip.budget,
        currency: trip.currency,
        memoryPalette: trip.memoryPalette,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await _db.trips.put(id, newTrip.toJson());
      return newTrip;
    });
  }

  Future<void> update(Trip trip) async {
    await _db.runBusinessWrite(
      () => _db.trips.put(trip.id, trip.copyWith().toJson()),
    );
  }

  Future<void> addFootprints(
    String tripId,
    Iterable<String> footprintIds,
  ) async {
    await _db.runBusinessWrite(
      () => _addFootprints(tripId, footprintIds),
    );
  }

  Future<void> _addFootprints(
    String tripId,
    Iterable<String> footprintIds,
  ) async {
    final trip = getById(tripId);
    if (trip == null) return;

    final merged = <String>{
      ...trip.footprintIds,
      ...footprintIds.where((id) => id.trim().isNotEmpty),
    }.toList();

    await _db.trips.put(
      tripId,
      trip.copyWith(footprintIds: merged).toJson(),
    );

    for (final footprintId in merged) {
      final raw = _db.footprints.get(footprintId);
      if (raw == null) continue;
      final footprint =
          Footprint.fromJson(Map<String, dynamic>.from(raw as Map));
      final previousTripId = footprint.tripId;
      if (previousTripId != null && previousTripId != tripId) {
        await _removeFootprintId(previousTripId, footprintId);
      }
      await _db.footprints.put(
        footprintId,
        footprint.copyWith(tripId: tripId).toJson(),
      );
      await _assignPhotosToTrip(footprint, tripId);
    }
  }

  Future<void> delete(String id) async {
    await _db.runBusinessWrite(() => _delete(id));
  }

  Future<void> _delete(String id) async {
    final trip = getById(id);
    final relatedFootprintIds = <String>{
      if (trip != null) ...trip.footprintIds,
      for (final footprint in _db.footprints.values
          .map((e) => Footprint.fromJson(Map<String, dynamic>.from(e as Map))))
        if (footprint.tripId == id) footprint.id,
    };

    for (final footprintId in relatedFootprintIds) {
      final raw = _db.footprints.get(footprintId);
      if (raw == null) continue;
      final data = Map<String, dynamic>.from(raw as Map);
      if (data['tripId'] == id) {
        data['tripId'] = null;
        await _db.footprints.put(footprintId, data);
      }
    }

    for (final raw in _db.photos.values) {
      final data = Map<String, dynamic>.from(raw as Map);
      if (data['tripId'] == id) {
        data['tripId'] = null;
        await _db.photos.put(data['id'] as String, data);
      }
    }

    await _db.trips.delete(id);
  }

  Future<void> _removeFootprintId(String tripId, String footprintId) async {
    final trip = getById(tripId);
    if (trip == null || !trip.footprintIds.contains(footprintId)) return;
    await _db.trips.put(
      tripId,
      trip
          .copyWith(
            footprintIds:
                trip.footprintIds.where((id) => id != footprintId).toList(),
          )
          .toJson(),
    );
  }

  Future<void> _assignPhotosToTrip(Footprint footprint, String tripId) async {
    final photoIds = footprint.photoIds.toSet();
    for (final raw in _db.photos.values) {
      final data = Map<String, dynamic>.from(raw as Map);
      final photoId = data['id'] as String?;
      final belongsToFootprint =
          photoId != null && photoIds.contains(photoId) ||
              data['footprintId'] == footprint.id;
      if (!belongsToFootprint) continue;
      data['tripId'] = tripId;
      await _db.photos.put(data['id'] as String, data);
    }
  }
}
