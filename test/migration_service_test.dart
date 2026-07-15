import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/migration_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';

void main() {
  late Directory tempDirectory;
  late Box<dynamic> metadataBox;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'travel_mate_migration_',
    );
    Hive.init(tempDirectory.path);
    metadataBox = await Hive.openBox<dynamic>(StorageKeys.boxMetadata);
  });

  tearDown(() async {
    await Hive.close();
    await tempDirectory.delete(recursive: true);
  });

  test('Schema 0 migrates to Schema 1 and stores global metadata', () async {
    final settingsBox = await Hive.openBox<dynamic>(StorageKeys.boxSettings);
    final result = await MigrationService(
      metadataBox: metadataBox,
      clock: () => DateTime.utc(2026, 7, 15, 3),
    ).migrate();

    expect(result.isSuccess, isTrue);
    expect(result.fromVersion, 0);
    expect(result.schemaVersion, 1);
    expect(result.didMigrate, isTrue);
    expect(
      metadataBox.get(StorageKeys.metadataDataSchemaVersion),
      MigrationService.currentDataSchemaVersion,
    );
    expect(
      metadataBox.get(StorageKeys.metadataBackupFormatVersion),
      MigrationService.currentBackupFormatVersion,
    );
    expect(
      metadataBox.get(StorageKeys.metadataMigrationStatus),
      MigrationStatus.completed.storedValue,
    );

    final lastMigration = Map<String, dynamic>.from(
      metadataBox.get(StorageKeys.metadataLastMigration) as Map,
    );
    expect(lastMigration['fromVersion'], 0);
    expect(lastMigration['targetVersion'], 1);
    expect(lastMigration['lastCompletedVersion'], 1);
    expect(lastMigration['status'], MigrationStatus.completed.storedValue);
    expect(lastMigration['completedAt'], isNotNull);
    expect(settingsBox.containsKey('dataSchemaVersion'), isFalse);
    expect(settingsBox.containsKey('migrationStatus'), isFalse);
  });

  test('a completed migration can be executed repeatedly', () async {
    var actionCount = 0;
    final service = MigrationService(
      metadataBox: metadataBox,
      migrations: [
        SchemaMigration(
          id: 'test-schema-0-to-1',
          fromVersion: 0,
          toVersion: 1,
          action: () async {
            actionCount++;
          },
        ),
      ],
    );

    final first = await service.migrate();
    final firstRecord = Map<dynamic, dynamic>.from(
      metadataBox.get(StorageKeys.metadataLastMigration) as Map,
    );
    final second = await service.migrate();

    expect(first.isSuccess, isTrue);
    expect(first.didMigrate, isTrue);
    expect(second.isSuccess, isTrue);
    expect(second.didMigrate, isFalse);
    expect(actionCount, 1);
    expect(
      metadataBox.get(StorageKeys.metadataDataSchemaVersion),
      MigrationService.currentDataSchemaVersion,
    );
    expect(
      metadataBox.get(StorageKeys.metadataLastMigration),
      equals(firstRecord),
    );
  });

  test(
    'a failed migration keeps its version and can recover on retry',
    () async {
      final legacyBox = await Hive.openBox<dynamic>(StorageKeys.boxTrips);
      await legacyBox.put('legacy-trip', {'id': 'legacy-trip'});
      var attempts = 0;
      final service = MigrationService(
        metadataBox: metadataBox,
        migrations: [
          SchemaMigration(
            id: 'recoverable-schema-0-to-1',
            fromVersion: 0,
            toVersion: 1,
            action: () async {
              attempts++;
              await legacyBox.put('migration-marker', 'prepared');
              if (attempts == 1) throw StateError('injected migration failure');
            },
          ),
        ],
      );

      final failed = await service.migrate();

      expect(failed.isSuccess, isFalse);
      expect(failed.failureStatusPersisted, isTrue);
      expect(
        metadataBox.get(StorageKeys.metadataDataSchemaVersion),
        0,
      );
      expect(
        metadataBox.get(StorageKeys.metadataBackupFormatVersion),
        MigrationService.currentBackupFormatVersion,
      );
      expect(
        metadataBox.get(StorageKeys.metadataMigrationStatus),
        MigrationStatus.failed.storedValue,
      );
      expect(legacyBox.get('legacy-trip'), {'id': 'legacy-trip'});
      expect(legacyBox.get('migration-marker'), 'prepared');

      final failureRecord = Map<String, dynamic>.from(
        metadataBox.get(StorageKeys.metadataLastMigration) as Map,
      );
      expect(failureRecord['status'], MigrationStatus.failed.storedValue);
      expect(failureRecord['error'], contains('injected migration failure'));

      final recovered = await service.migrate();

      expect(recovered.isSuccess, isTrue);
      expect(recovered.didMigrate, isTrue);
      expect(attempts, 2);
      expect(
        metadataBox.get(StorageKeys.metadataDataSchemaVersion),
        MigrationService.currentDataSchemaVersion,
      );
      expect(
        metadataBox.get(StorageKeys.metadataMigrationStatus),
        MigrationStatus.completed.storedValue,
      );
      expect(legacyBox.get('legacy-trip'), {'id': 'legacy-trip'});
    },
  );

  group('abnormal data schema versions', () {
    for (final invalidVersion in <Object>[-1, '1', 2]) {
      test(
        '$invalidVersion blocks migration without replacing the value',
        () async {
          await metadataBox.put(
            StorageKeys.metadataDataSchemaVersion,
            invalidVersion,
          );

          final result = await MigrationService(
            metadataBox: metadataBox,
          ).migrate();

          expect(result.isSuccess, isFalse);
          expect(
            metadataBox.get(StorageKeys.metadataDataSchemaVersion),
            invalidVersion,
          );
          expect(
            metadataBox.get(StorageKeys.metadataMigrationStatus),
            MigrationStatus.failed.storedValue,
          );
          final record = Map<String, dynamic>.from(
            metadataBox.get(StorageKeys.metadataLastMigration) as Map,
          );
          expect(record['status'], MigrationStatus.failed.storedValue);
          expect(record['error'], contains('DataSchemaVersionException'));
        },
      );
    }
  });

  test(
    'v0.3 business records remain readable and byte-for-field unchanged',
    () async {
      final tripsBox = await Hive.openBox<dynamic>(StorageKeys.boxTrips);
      final footprintsBox = await Hive.openBox<dynamic>(
        StorageKeys.boxFootprints,
      );
      final photosBox = await Hive.openBox<dynamic>(StorageKeys.boxPhotos);

      final legacyTrip = <String, dynamic>{
        'id': 'trip-v03',
        'title': '杭州旧数据',
        'startDate': '2025-04-02T00:00:00.000',
        'endDate': '2025-04-04T00:00:00.000',
        'status': 'finished',
        'destinations': ['杭州'],
        'footprintIds': ['footprint-v03'],
        'currency': 'CNY',
      };
      final legacyFootprint = <String, dynamic>{
        'id': 'footprint-v03',
        'name': '西湖',
        'lat': 30.242842,
        'lng': 120.151506,
        'address': '杭州市西湖区',
        'placeName': '西湖风景名胜区',
        'city': '杭州',
        'country': '中国',
        'countryCode': 'CN',
        'locationSource': 'reverseGeocoded',
        'geocodingStatus': 'success',
        'geocodingProvider': 'legacy-provider',
        'coordinateSystem': 'wgs84',
        'type': 'attraction',
        'photoIds': ['photo-v03'],
        'tripId': 'trip-v03',
        'timePrecision': 'date',
        'visitedYear': 2025,
        'visitedMonth': 4,
        'visitedDay': 3,
      };
      final legacyPhoto = <String, dynamic>{
        'id': 'photo-v03',
        'path': '/legacy/west-lake.jpg',
        'lat': 30.242901,
        'lng': 120.151601,
        'source': 'gallery',
        'footprintId': 'footprint-v03',
        'tripId': 'trip-v03',
        'locationSource': 'systemAsset',
        'locationName': '西湖',
        'locationCity': '杭州',
        'locationCountry': '中国',
        'locationAddress': '杭州市西湖区',
        'locationCountryCode': 'CN',
        'geocodingStatus': 'success',
        'geocodingProvider': 'legacy-provider',
        'coordinateSystem': 'wgs84',
        'timePrecision': 'yearMonth',
        'takenYear': 2025,
        'takenMonth': 4,
      };
      await tripsBox.put('trip-v03', legacyTrip);
      await footprintsBox.put('footprint-v03', legacyFootprint);
      await photosBox.put('photo-v03', legacyPhoto);

      final result = await MigrationService(metadataBox: metadataBox).migrate();

      final trip = TripRepository(DatabaseService.instance).getById('trip-v03');
      final footprint = FootprintRepository(
        DatabaseService.instance,
      ).getById('footprint-v03');
      final photo = PhotoRepository(
        DatabaseService.instance,
      ).getById('photo-v03');

      expect(result.isSuccess, isTrue);
      expect(trip?.title, '杭州旧数据');
      expect(footprint?.lat, 30.242842);
      expect(footprint?.lng, 120.151506);
      expect(footprint?.placeName, '西湖风景名胜区');
      expect(footprint?.visitTime.precision, TimePrecision.date);
      expect(footprint?.visitTime.label, '2025年4月3日');
      expect(photo?.lat, 30.242901);
      expect(photo?.lng, 120.151601);
      expect(photo?.locationName, '西湖');
      expect(photo?.captureTime.precision, TimePrecision.yearMonth);
      expect(photo?.captureTime.label, '2025年4月');
      expect(tripsBox.get('trip-v03'), equals(legacyTrip));
      expect(footprintsBox.get('footprint-v03'), equals(legacyFootprint));
      expect(photosBox.get('photo-v03'), equals(legacyPhoto));
    },
  );
}
