import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/trip_suggestion_review_service.dart';
import 'package:travel_mate/core/services/trip_suggestion_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory tempDirectory;
  late FootprintRepository footprintRepository;
  late TripRepository tripRepository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'trip_suggestion_commit_',
    );
    Hive.init(tempDirectory.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
    ]);
    footprintRepository = FootprintRepository(DatabaseService.instance);
    tripRepository = TripRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDirectory.delete(recursive: true);
  });

  test('suggestion and review are read-only; confirmation alone creates trip',
      () async {
    final footprints = [
      await footprintRepository.create(
        Footprint(
          id: 'dali',
          name: '大理',
          lat: 25.6065,
          lng: 100.2676,
          country: '中国',
          region: '云南',
          city: '大理',
          visitedAt: DateTime(2026, 2, 2),
        ),
      ),
      await footprintRepository.create(
        Footprint(
          id: 'lijiang',
          name: '丽江',
          lat: 26.8721,
          lng: 100.2299,
          country: '中国',
          region: '云南',
          city: '丽江',
          visitedAt: DateTime(2026, 2, 5),
        ),
      ),
    ];

    final suggestion =
        const TripSuggestionService().buildSuggestions(footprints).single;
    expect(tripRepository.getAll(), isEmpty);
    expect(
      footprintRepository.getAll().every((item) => item.tripId == null),
      isTrue,
    );

    final confirmation = const TripSuggestionReviewService().confirm(
      suggestion: suggestion,
      currentFootprints: footprints,
      selectedFootprintIds: suggestion.footprintIds,
      title: '云南旅行',
    );
    expect(tripRepository.getAll(), isEmpty);
    expect(
      footprintRepository.getAll().every((item) => item.tripId == null),
      isTrue,
    );

    final trip = await const TripSuggestionCommitService().createConfirmedTrip(
      confirmation: confirmation,
      tripRepository: tripRepository,
    );

    expect(tripRepository.getAll(), hasLength(1));
    expect(trip.title, '云南旅行');
    expect(trip.footprintIds.toSet(), {'dali', 'lijiang'});
    expect(
      footprintRepository.getAll().map((item) => item.tripId).toSet(),
      {trip.id},
    );
  });
}
