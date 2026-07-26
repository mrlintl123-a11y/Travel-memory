import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/trip.dart';
import 'relationship_mutation_store.dart';

/// 行程仓库
class TripRepository {
  TripRepository(
    this._db, {
    RelationshipMutationHook? onRelationshipMutation,
  }) : _relationships = RelationshipMutationStore(
          _db,
          onMutation: onRelationshipMutation,
        );

  final DatabaseService _db;
  final RelationshipMutationStore _relationships;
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
    return _db.runCompositeBusinessWrite(() async {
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
      return _relationships.putTrip(newTrip);
    });
  }

  Future<void> update(Trip trip) async {
    await _db.runCompositeBusinessWrite(
      () => _relationships.putTrip(trip.copyWith()),
    );
  }

  Future<void> addFootprints(
    String tripId,
    Iterable<String> footprintIds,
  ) async {
    await _db.runCompositeBusinessWrite(
      () async {
        final trip = getById(tripId);
        if (trip == null) {
          throw StateError('Trip($tripId) does not exist.');
        }
        await _relationships.putTrip(
          trip.copyWith(
            footprintIds: <String>{
              ...trip.footprintIds,
              ...footprintIds.where((id) => id.trim().isNotEmpty),
            }.toList(),
          ),
        );
      },
    );
  }

  Future<void> delete(String id) async {
    await _db.runCompositeBusinessWrite(
      () => _relationships.deleteTrip(id),
    );
  }
}
