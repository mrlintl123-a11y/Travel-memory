import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/services/trip_suggestion_dismissal_store.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';

void main() {
  late Directory tempDirectory;
  late Box<dynamic> settings;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'trip_suggestion_dismissal_',
    );
    Hive.init(tempDirectory.path);
    settings = await Hive.openBox<dynamic>('settings');
  });

  tearDown(() async {
    await Hive.close();
    await tempDirectory.delete(recursive: true);
  });

  test('ignored suggestion IDs persist without trip or footprint content',
      () async {
    final store = TripSuggestionDismissalStore(settings);
    await store.ignore('trip-suggestion:a|b');
    await store.ignore('trip-suggestion:c|d');

    final reopenedView = TripSuggestionDismissalStore(settings);
    expect(reopenedView.ignoredIds, {
      'trip-suggestion:a|b',
      'trip-suggestion:c|d',
    });
    expect(
      settings.get(TripSuggestionDismissalStore.storageKey),
      isA<List<dynamic>>(),
    );
    expect(settings.keys, [TripSuggestionDismissalStore.storageKey]);
  });

  test('ignore is idempotent and restoreAll removes only suggestion state',
      () async {
    final store = TripSuggestionDismissalStore(settings);
    await settings.put('unrelated-setting', 'preserved');
    await store.ignore('same-id');
    await store.ignore('same-id');
    await store.ignore('   ');

    expect(store.ignoredIds, {'same-id'});

    await store.restoreAll();

    expect(store.ignoredIds, isEmpty);
    expect(settings.get('unrelated-setting'), 'preserved');
  });

  test('ignoring a suggestion does not modify trip or footprint data',
      () async {
    final trips = await Hive.openBox<dynamic>(StorageKeys.boxTrips);
    final footprints = await Hive.openBox<dynamic>(StorageKeys.boxFootprints);
    final trip = Trip(
      id: 'formal-trip',
      title: '正式行程',
      startDate: DateTime(2026, 1, 1),
      endDate: DateTime(2026, 1, 2),
      footprintIds: const ['formal-footprint'],
    );
    final footprint = Footprint(
      id: 'formal-footprint',
      name: '正式足迹',
      lat: 25.6,
      lng: 100.2,
      visitedAt: DateTime(2026, 1, 1),
      tripId: trip.id,
    );
    await trips.put(trip.id, trip.toJson());
    await footprints.put(footprint.id, footprint.toJson());
    final tripBefore = Map<String, dynamic>.from(trips.get(trip.id) as Map);
    final footprintBefore =
        Map<String, dynamic>.from(footprints.get(footprint.id) as Map);

    await TripSuggestionDismissalStore(settings).ignore('suggestion:test');

    expect(Map<String, dynamic>.from(trips.get(trip.id) as Map), tripBefore);
    expect(
      Map<String, dynamic>.from(footprints.get(footprint.id) as Map),
      footprintBefore,
    );
  });
}
