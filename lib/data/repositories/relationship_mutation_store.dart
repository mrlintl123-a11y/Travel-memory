import '../../core/services/database_service.dart';
import '../models/footprint.dart';
import '../models/photo.dart';
import '../models/trip.dart';

enum RelationshipMutationStage {
  tripPrimaryWritten,
  footprintPrimaryWritten,
  photoPrimaryWritten,
}

typedef RelationshipMutationHook = Future<void> Function(
  RelationshipMutationStage stage,
);

/// Raw multi-box relationship mutations used only behind repository APIs.
///
/// Callers must wrap these operations in
/// [DatabaseService.runCompositeBusinessWrite]. The optional hook exists for
/// deterministic concurrency and compensation tests; it never bypasses the
/// coordinator.
class RelationshipMutationStore {
  const RelationshipMutationStore(this._db, {this.onMutation});

  final DatabaseService _db;
  final RelationshipMutationHook? onMutation;

  Future<Trip> putTrip(Trip trip) async {
    final footprintIds = _unique(trip.footprintIds);
    for (final footprintId in footprintIds) {
      if (_db.footprints.get(footprintId) == null) {
        throw StateError(
          'Trip(${trip.id}) references missing Footprint($footprintId).',
        );
      }
    }
    final normalized = trip.copyWith(footprintIds: footprintIds);
    await _db.trips.put(normalized.id, normalized.toJson());
    await onMutation?.call(RelationshipMutationStage.tripPrimaryWritten);

    for (final raw in _db.footprints.values.toList()) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      if (footprint.tripId == normalized.id &&
          !footprintIds.contains(footprint.id)) {
        await _setFootprintTrip(footprint.id, null);
      }
    }

    for (final footprintId in footprintIds) {
      await _removeFootprintFromOtherTrips(
        footprintId,
        exceptTripId: normalized.id,
      );
      await _setFootprintTrip(footprintId, normalized.id);
    }
    return normalized;
  }

  Future<Footprint> putFootprint(Footprint footprint) async {
    final photoIds = _unique(footprint.photoIds);
    final tripId = _cleanReference(footprint.tripId);
    if (tripId != null && _db.trips.get(tripId) == null) {
      throw StateError(
        'Footprint(${footprint.id}) references missing Trip($tripId).',
      );
    }
    for (final photoId in photoIds) {
      if (_db.photos.get(photoId) == null) {
        throw StateError(
          'Footprint(${footprint.id}) references missing Photo($photoId).',
        );
      }
    }

    final data = footprint.toJson()
      ..['tripId'] = tripId
      ..['photoIds'] = photoIds;
    await _db.footprints.put(footprint.id, data);
    await onMutation?.call(RelationshipMutationStage.footprintPrimaryWritten);

    await _reconcileFootprintTrip(footprint.id, tripId);

    for (final raw in _db.photos.values.toList()) {
      final photoData = Map<String, dynamic>.from(raw as Map);
      final photoId = photoData['id'] as String?;
      if (photoId == null) continue;
      final belongs = photoIds.contains(photoId);
      if (belongs) {
        final previousFootprintId = photoData['footprintId'] as String?;
        if (previousFootprintId != null &&
            previousFootprintId != footprint.id) {
          await _removePhotoFromFootprint(previousFootprintId, photoId);
        }
        photoData
          ..['footprintId'] = footprint.id
          ..['tripId'] = tripId;
        await _db.photos.put(photoId, photoData);
      } else if (photoData['footprintId'] == footprint.id) {
        photoData
          ..['footprintId'] = null
          ..['tripId'] = null;
        await _db.photos.put(photoId, photoData);
      }
    }

    return Footprint.fromJson(
      Map<String, dynamic>.from(_db.footprints.get(footprint.id) as Map),
    );
  }

  Future<Photo> putPhoto(Photo photo) async {
    final footprintId = _cleanReference(photo.footprintId);
    final requestedTripId = _cleanReference(photo.tripId);
    String? tripId = requestedTripId;
    if (footprintId != null) {
      final raw = _db.footprints.get(footprintId);
      if (raw == null) {
        throw StateError(
          'Photo(${photo.id}) references missing Footprint($footprintId).',
        );
      }
      tripId = Map<String, dynamic>.from(raw as Map)['tripId'] as String?;
    } else if (tripId != null && _db.trips.get(tripId) == null) {
      throw StateError(
        'Photo(${photo.id}) references missing Trip($tripId).',
      );
    }

    final data = photo.toJson()
      ..['footprintId'] = footprintId
      ..['tripId'] = tripId;
    await _db.photos.put(photo.id, data);
    await onMutation?.call(RelationshipMutationStage.photoPrimaryWritten);

    for (final raw in _db.footprints.values.toList()) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      final contains = footprint.photoIds.contains(photo.id);
      if (footprint.id == footprintId && !contains) {
        await _db.footprints.put(
          footprint.id,
          footprint
              .copyWith(photoIds: [...footprint.photoIds, photo.id]).toJson(),
        );
      } else if (footprint.id != footprintId && contains) {
        await _removePhotoFromFootprint(footprint.id, photo.id);
      }
    }

    return Photo.fromJson(
      Map<String, dynamic>.from(_db.photos.get(photo.id) as Map),
    );
  }

  Future<Photo> movePhoto(String photoId, String? footprintId) async {
    final raw = _db.photos.get(photoId);
    if (raw == null) throw StateError('Photo($photoId) does not exist.');
    final data = Map<String, dynamic>.from(raw as Map)
      ..['footprintId'] = _cleanReference(footprintId)
      ..['tripId'] = null;
    return putPhoto(Photo.fromJson(data));
  }

  Future<void> deleteTrip(String id) async {
    for (final raw in _db.footprints.values.toList()) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      if (footprint.tripId == id) await _setFootprintTrip(footprint.id, null);
    }
    for (final raw in _db.photos.values.toList()) {
      final data = Map<String, dynamic>.from(raw as Map);
      if (data['tripId'] != id) continue;
      data['tripId'] = null;
      await _db.photos.put(data['id'] as String, data);
    }
    await _db.trips.delete(id);
  }

  Future<void> deleteFootprint(String id) async {
    final stored = _db.footprints.get(id);
    final listedPhotoIds = stored == null
        ? const <String>{}
        : Footprint.fromJson(
            Map<String, dynamic>.from(stored as Map),
          ).photoIds.toSet();
    await _removeFootprintFromOtherTrips(id);
    for (final raw in _db.photos.values.toList()) {
      final data = Map<String, dynamic>.from(raw as Map);
      final footprintId = data['footprintId'] as String?;
      final isReverseLinked = footprintId == id;
      final isStaleForwardOnly =
          footprintId == null && listedPhotoIds.contains(data['id'] as String?);
      if (!isReverseLinked && !isStaleForwardOnly) continue;
      data
        ..['footprintId'] = null
        ..['tripId'] = null;
      await _db.photos.put(data['id'] as String, data);
    }
    await _db.footprints.delete(id);
  }

  Future<void> deletePhotoRecord(String id) async {
    for (final raw in _db.footprints.values.toList()) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      if (footprint.photoIds.contains(id)) {
        await _removePhotoFromFootprint(footprint.id, id);
      }
    }
    await _db.photos.delete(id);
  }

  Future<void> _reconcileFootprintTrip(
    String footprintId,
    String? tripId,
  ) async {
    await _removeFootprintFromOtherTrips(
      footprintId,
      exceptTripId: tripId,
    );
    if (tripId == null) return;
    final trip = _trip(tripId)!;
    if (trip.footprintIds.contains(footprintId)) return;
    await _db.trips.put(
      tripId,
      trip.copyWith(footprintIds: [...trip.footprintIds, footprintId]).toJson(),
    );
  }

  Future<void> _setFootprintTrip(String footprintId, String? tripId) async {
    final raw = _db.footprints.get(footprintId);
    if (raw == null) return;
    final data = Map<String, dynamic>.from(raw as Map)..['tripId'] = tripId;
    await _db.footprints.put(footprintId, data);
    for (final photoRaw in _db.photos.values.toList()) {
      final photoData = Map<String, dynamic>.from(photoRaw as Map);
      if (photoData['footprintId'] != footprintId) continue;
      photoData['tripId'] = tripId;
      await _db.photos.put(photoData['id'] as String, photoData);
    }
  }

  Future<void> _removeFootprintFromOtherTrips(
    String footprintId, {
    String? exceptTripId,
  }) async {
    for (final raw in _db.trips.values.toList()) {
      final trip = Trip.fromJson(Map<String, dynamic>.from(raw as Map));
      if (trip.id == exceptTripId || !trip.footprintIds.contains(footprintId)) {
        continue;
      }
      await _db.trips.put(
        trip.id,
        trip
            .copyWith(
              footprintIds: trip.footprintIds
                  .where((candidate) => candidate != footprintId)
                  .toList(),
            )
            .toJson(),
      );
    }
  }

  Future<void> _removePhotoFromFootprint(
    String footprintId,
    String photoId,
  ) async {
    final raw = _db.footprints.get(footprintId);
    if (raw == null) return;
    final footprint = Footprint.fromJson(
      Map<String, dynamic>.from(raw as Map),
    );
    if (!footprint.photoIds.contains(photoId)) return;
    await _db.footprints.put(
      footprintId,
      footprint
          .copyWith(
            photoIds: footprint.photoIds
                .where((candidate) => candidate != photoId)
                .toList(),
          )
          .toJson(),
    );
  }

  Trip? _trip(String id) {
    final raw = _db.trips.get(id);
    return raw == null
        ? null
        : Trip.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  List<String> _unique(Iterable<String> values) {
    return <String>{
      for (final value in values)
        if (value.trim().isNotEmpty) value.trim(),
    }.toList();
  }

  String? _cleanReference(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }
}
