import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:travel_mate/core/constants/storage_keys.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/footprint_reverse_geocoding_batch_service.dart';
import 'package:travel_mate/core/services/reverse_geocoding_service.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/location_metadata.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';

void main() {
  late Directory tempDir;
  late FootprintRepository footprintRepository;
  late PhotoRepository photoRepository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('footprint_geocoding_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
    ]);
    footprintRepository = FootprintRepository(DatabaseService.instance);
    photoRepository = PhotoRepository(DatabaseService.instance);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  const yunnanResult = ReverseGeocodingResult(
    placeName: '丽江古城',
    address: '云南省丽江市古城区',
    country: '中国',
    countryCode: 'CN',
    administrativeArea: '云南省',
    subAdministrativeArea: '丽江市',
    city: '丽江市',
    district: '古城区',
    provider: 'fake-provider',
    coordinateSystem: CoordinateReferenceSystem.wgs84,
  );

  test('enriches footprint and linked photo without overwriting manual fields',
      () async {
    final photo = await photoRepository.create(
      Photo(
        id: 'photo-manual',
        path: '/tmp/photo.jpg',
        lat: 26.872108,
        lng: 100.233025,
        footprintId: 'footprint-1',
        locationName: '用户保留的地点名',
        locationSource: PhotoLocationSource.manual,
      ),
    );
    final footprint = await footprintRepository.create(
      Footprint(
        id: 'footprint-1',
        name: '用户保留的足迹标题',
        lat: 26.872108,
        lng: 100.233025,
        photoIds: [photo.id],
      ),
    );
    final geocodedAt = DateTime.utc(2026, 7, 11, 8);
    final fake = _FakeReverseGeocodingService((_, __) async => yunnanResult);
    final progress = <FootprintGeocodingProgress>[];
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      clock: () => geocodedAt,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
      photoRepository: photoRepository,
      onProgress: progress.add,
    );

    expect(result.success, 1);
    expect(result.failed, 0);
    expect(result.skipped, 0);
    expect(fake.calls, 1);
    expect(progress.single.current, 1);
    expect(progress.single.total, 1);
    expect(progress.single.fraction, 1);

    final storedFootprint = footprintRepository.getById(footprint.id)!;
    expect(storedFootprint.name, '用户保留的足迹标题');
    expect(storedFootprint.placeName, '丽江古城');
    expect(storedFootprint.country, '中国');
    expect(storedFootprint.countryCode, 'CN');
    expect(storedFootprint.administrativeArea, '云南省');
    expect(storedFootprint.subAdministrativeArea, '丽江市');
    expect(storedFootprint.city, '丽江市');
    expect(storedFootprint.district, '古城区');
    expect(storedFootprint.locationSource, PhotoLocationSource.reverseGeocoded);
    expect(storedFootprint.geocodingStatus, GeocodingStatus.success);
    expect(storedFootprint.geocodedAt, geocodedAt);
    expect(storedFootprint.geocodingProvider, 'fake-provider');
    expect(storedFootprint.lat, 26.872108);
    expect(storedFootprint.lng, 100.233025);

    final storedPhoto = photoRepository.getById(photo.id)!;
    expect(storedPhoto.locationName, '用户保留的地点名');
    expect(storedPhoto.locationSource, PhotoLocationSource.manual);
    expect(storedPhoto.locationCountry, '中国');
    expect(storedPhoto.locationAdministrativeArea, '云南省');
    expect(storedPhoto.locationCity, '丽江市');
    expect(storedPhoto.locationDistrict, '古城区');
    expect(storedPhoto.geocodingStatus, GeocodingStatus.success);
    expect(storedPhoto.geocodedAt, geocodedAt);
  });

  test('skips invalid GPS and already structured locations', () async {
    final fake = _FakeReverseGeocodingService((_, __) async => yunnanResult);
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
    );
    final invalid = Footprint(
      id: 'invalid',
      name: '无定位',
      lat: 0,
      lng: 0,
    );
    final structured = Footprint(
      id: 'structured',
      name: '东京塔',
      lat: 35.658581,
      lng: 139.745438,
      country: '日本',
      city: '东京',
      locationSource: PhotoLocationSource.geocoded,
    );

    final result = await service.run(
      footprints: [invalid, structured],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 0);
    expect(result.failed, 0);
    expect(result.skipped, 2);
    expect(fake.calls, 0);
    expect(
      result.skips.map((skip) => skip.reason),
      [
        FootprintGeocodingSkipReason.invalidCoordinates,
        FootprintGeocodingSkipReason.alreadyStructured,
      ],
    );
  });

  test('country-only metadata is enriched instead of treated as complete',
      () async {
    final fake = _FakeReverseGeocodingService((_, __) async => yunnanResult);
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
    );
    final partial = await footprintRepository.create(
      Footprint(
        id: 'country-only',
        name: '照片足迹',
        lat: 26.872108,
        lng: 100.233025,
        country: '用户填写的中国',
        locationSource: PhotoLocationSource.manual,
      ),
    );

    final result = await service.run(
      footprints: [partial],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 1);
    expect(fake.calls, 1);
    final stored = footprintRepository.getById(partial.id)!;
    expect(stored.country, '用户填写的中国');
    expect(stored.administrativeArea, '云南省');
    expect(stored.city, '丽江市');
    expect(stored.locationSource, PhotoLocationSource.manual);
  });

  test('a name-only reverse result is not reported as a region success',
      () async {
    final footprint = await footprintRepository.create(
      Footprint(
        id: 'name-only-result',
        name: '照片足迹',
        lat: 25,
        lng: 100,
      ),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: _FakeReverseGeocodingService(
        (_, __) async => const ReverseGeocodingResult(
          placeName: '附近地点',
          address: '一段未结构化地址',
          provider: 'partial-provider',
        ),
      ),
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 0);
    expect(result.failed, 1);
    expect(result.failures.single.kind, GeocodingFailureKind.noResult);
    final stored = footprintRepository.getById(footprint.id)!;
    expect(stored.lat, 25);
    expect(stored.lng, 100);
    expect(stored.placeName, isNull);
  });

  test('does not copy one footprint result to a linked photo elsewhere',
      () async {
    final nearbyPhoto = await photoRepository.create(
      Photo(
        id: 'photo-same-coordinate',
        path: '/tmp/same.jpg',
        lat: 26.872108,
        lng: 100.233025,
        footprintId: 'mixed-footprint',
      ),
    );
    final distantPhoto = await photoRepository.create(
      Photo(
        id: 'photo-different-coordinate',
        path: '/tmp/different.jpg',
        lat: 39.916345,
        lng: 116.397155,
        footprintId: 'mixed-footprint',
      ),
    );
    final footprint = await footprintRepository.create(
      Footprint(
        id: 'mixed-footprint',
        name: '照片足迹',
        lat: 26.872108,
        lng: 100.233025,
        photoIds: [nearbyPhoto.id, distantPhoto.id],
      ),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService:
          _FakeReverseGeocodingService((_, __) async => yunnanResult),
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
      photoRepository: photoRepository,
    );

    expect(result.success, 1);
    expect(
      photoRepository.getById(nearbyPhoto.id)!.locationAdministrativeArea,
      '云南省',
    );
    final untouched = photoRepository.getById(distantPhoto.id)!;
    expect(untouched.locationAdministrativeArea, isNull);
    expect(untouched.locationCountry, isNull);
    expect(untouched.geocodingStatus, GeocodingStatus.notRequested);
  });

  test('nearby coordinates share cache and avoid duplicate requests', () async {
    final fake = _FakeReverseGeocodingService((_, __) async => yunnanResult);
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      cacheCoordinatePrecision: 4,
    );
    final footprints = [
      Footprint(
        id: 'near-1',
        name: '照片足迹',
        lat: 26.872108,
        lng: 100.233025,
      ),
      Footprint(
        id: 'near-2',
        name: '照片足迹',
        lat: 26.872119,
        lng: 100.233031,
      ),
    ];

    final result = await service.run(
      footprints: footprints,
      footprintRepository: footprintRepository,
    );

    expect(result.success, 2);
    expect(result.cacheHits, 1);
    expect(fake.calls, 1);
    expect(service.cacheSize, 1);
  });

  test('throttles sequential non-cached requests', () async {
    final fake = _FakeReverseGeocodingService((_, __) async => yunnanResult);
    final delays = <Duration>[];
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: const Duration(milliseconds: 350),
      delay: (duration) async => delays.add(duration),
    );

    await service.run(
      footprints: [
        Footprint(id: 'first', name: '一', lat: 25, lng: 100),
        Footprint(id: 'second', name: '二', lat: 26, lng: 101),
      ],
      footprintRepository: footprintRepository,
    );

    expect(fake.calls, 2);
    expect(delays, [const Duration(milliseconds: 350)]);
  });

  test('no result and network errors retain GPS and can be retried', () async {
    var request = 0;
    final fake = _FakeReverseGeocodingService((_, __) async {
      request++;
      if (request == 1) return null;
      throw StateError('network unavailable');
    });
    final first = await footprintRepository.create(
      Footprint(id: 'no-result', name: '一', lat: 25, lng: 100),
    );
    final second = await footprintRepository.create(
      Footprint(id: 'network-error', name: '二', lat: 26, lng: 101),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [first, second],
      footprintRepository: footprintRepository,
    );

    expect(result.failed, 2);
    expect(result.canRetry, isTrue);
    expect(result.failures, hasLength(2));
    expect(footprintRepository.getById(first.id)!.lat, 25);
    expect(footprintRepository.getById(first.id)!.lng, 100);
    expect(
      footprintRepository.getById(first.id)!.geocodingStatus,
      GeocodingStatus.failed,
    );
    expect(
      footprintRepository.getById(second.id)!.geocodingStatus,
      GeocodingStatus.failed,
    );
  });

  test('timeout records failure and keeps processing state recoverable',
      () async {
    final fake = _FakeReverseGeocodingService(
      (_, __) => Completer<ReverseGeocodingResult?>().future,
    );
    final footprint = await footprintRepository.create(
      Footprint(id: 'timeout', name: '超时', lat: 25, lng: 100),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      requestTimeout: const Duration(milliseconds: 5),
      minimumRequestInterval: Duration.zero,
      initialRetryDelay: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
    );

    expect(result.failed, 1);
    expect(result.failures.single.timedOut, isTrue);
    expect(result.failures.single.canRetry, isTrue);
    expect(result.failures.single.attemptCount, 3);
    expect(
      footprintRepository.getById(footprint.id)!.geocodingStatus,
      GeocodingStatus.failed,
    );
  });

  test('unavailable implementation records unavailable without deleting data',
      () async {
    final footprint = await footprintRepository.create(
      Footprint(id: 'unavailable', name: '待识别', lat: 25, lng: 100),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: const UnavailableReverseGeocodingService(),
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
    );

    expect(result.failed, 1);
    expect(result.canRetry, isFalse);
    final stored = footprintRepository.getById(footprint.id)!;
    expect(stored.lat, 25);
    expect(stored.lng, 100);
    expect(stored.geocodingStatus, GeocodingStatus.unavailable);
  });

  test('retry-failed mode retries failures but skips untouched records',
      () async {
    var fail = true;
    final fake = _FakeReverseGeocodingService((_, __) async {
      if (fail) throw StateError('temporary');
      return yunnanResult;
    });
    final failedFootprint = await footprintRepository.create(
      Footprint(id: 'retry', name: '待重试', lat: 25, lng: 100),
    );
    final untouched = await footprintRepository.create(
      Footprint(id: 'untouched', name: '未请求', lat: 26, lng: 101),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
    );

    await service.run(
      footprints: [failedFootprint],
      footprintRepository: footprintRepository,
    );
    fail = false;
    final result = await service.run(
      footprints: [
        footprintRepository.getById(failedFootprint.id)!,
        untouched,
      ],
      footprintRepository: footprintRepository,
      retryFailedOnly: true,
    );

    expect(result.success, 1);
    expect(result.skipped, 1);
    expect(result.skips.single.reason, FootprintGeocodingSkipReason.notFailed);
    expect(
      footprintRepository.getById(failedFootprint.id)!.geocodingStatus,
      GeocodingStatus.success,
    );
  });

  test('inventory separates no GPS, invalid GPS, pending and unknown failure',
      () {
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: const UnavailableReverseGeocodingService(),
      minimumRequestInterval: Duration.zero,
    );
    final inventory = service.diagnose(
      [
        Footprint(id: 'invalid', name: '损坏 GPS', lat: 0, lng: 0),
        Footprint(id: 'pending', name: '待识别', lat: 25, lng: 100),
        Footprint(
          id: 'failed',
          name: '上次失败',
          lat: 26,
          lng: 101,
          geocodingStatus: GeocodingStatus.failed,
        ),
        Footprint(
          id: 'structured',
          name: '已识别',
          lat: 35,
          lng: 139,
          country: '日本',
          city: '东京',
        ),
      ],
      photos: [
        Photo(id: 'missing', path: '/tmp/no-gps.jpg'),
      ],
    );

    expect(inventory.totalPending, 4);
    expect(inventory.noGps, 1);
    expect(inventory.invalidGps, 1);
    expect(inventory.validGpsPending, 1);
    expect(inventory.serviceFailures, 0);
    expect(inventory.previousFailuresUnknown, 1);
    expect(inventory.coordinateSystemIssues, 0);
    expect(
      inventory.details
          .firstWhere((detail) => detail.footprintId == 'missing')
          .message,
      '照片没有 GPS，可手动补充地点',
    );
    expect(
      inventory.details
          .firstWhere((detail) => detail.footprintId == 'pending')
          .message,
      'GPS 有效，地区尚未识别',
    );
  });

  test('batch diagnostics count invalid, no-result and service errors',
      () async {
    final fake = _FakeReverseGeocodingService((lat, _) async {
      if (lat == 25) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.noResult,
        );
      }
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.network,
      );
    });
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      maxRequestAttempts: 1,
    );

    final result = await service.run(
      footprints: [
        Footprint(id: 'missing', name: '无 GPS', lat: 0, lng: 0),
        Footprint(id: 'invalid', name: '损坏 GPS', lat: 95, lng: 100),
        Footprint(id: 'no-result', name: '海上坐标', lat: 25, lng: 100),
        Footprint(id: 'network', name: '网络失败', lat: 26, lng: 101),
      ],
      footprintRepository: footprintRepository,
    );

    expect(fake.calls, 2);
    expect(result.total, 4);
    expect(result.failed, 2);
    expect(result.skipped, 2);
    expect(result.noGps, 0);
    expect(result.invalidGps, 2);
    expect(result.noResult, 1);
    expect(result.networkOrServiceFailures, 1);
    expect(result.coordinateSystemIssues, 0);
    expect(result.issueDetails, hasLength(4));
    expect(
      result.failures
          .firstWhere((failure) => failure.footprintId == 'no-result')
          .stableCode,
      'no_result',
    );
  });

  test('inventory does not double count photos represented by a footprint', () {
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: const UnavailableReverseGeocodingService(),
      minimumRequestInterval: Duration.zero,
    );
    final inventory = service.diagnose(
      [
        Footprint(
          id: 'fp',
          name: '关联足迹',
          lat: 25,
          lng: 100,
          photoIds: const ['linked-by-list'],
          geocodingStatus: GeocodingStatus.failed,
        ),
      ],
      photos: [
        Photo(
          id: 'linked-by-list',
          path: '/tmp/linked-list.jpg',
          lat: 25,
          lng: 100,
        ),
        Photo(
          id: 'linked-by-field',
          path: '/tmp/linked-field.jpg',
          footprintId: 'fp',
          lat: 25,
          lng: 100,
        ),
        Photo(id: 'orphan-no-gps', path: '/tmp/orphan.jpg'),
        Photo(id: 'orphan-invalid', path: '/tmp/invalid.jpg', lat: 0, lng: 0),
      ],
    );

    expect(inventory.details, hasLength(3));
    expect(inventory.totalPending, 3);
    expect(inventory.previousFailuresUnknown, 1);
    expect(inventory.noGps, 1);
    expect(inventory.invalidGps, 1);
    expect(
      inventory.details.map((detail) => detail.footprintId),
      isNot(contains('linked-by-list')),
    );
    expect(
      inventory.details.map((detail) => detail.footprintId),
      isNot(contains('linked-by-field')),
    );
  });

  test('transient network failures use bounded exponential backoff', () async {
    var calls = 0;
    final fake = _FakeReverseGeocodingService((_, __) async {
      calls++;
      if (calls < 3) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.network,
        );
      }
      return yunnanResult;
    });
    final delays = <Duration>[];
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      maxRequestAttempts: 3,
      initialRetryDelay: const Duration(milliseconds: 10),
      maximumRetryDelay: const Duration(milliseconds: 50),
      delay: (duration) async => delays.add(duration),
    );

    final result = await service.run(
      footprints: [Footprint(id: 'retry', name: '重试', lat: 25, lng: 100)],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 1);
    expect(fake.calls, 3);
    expect(delays, const [
      Duration(milliseconds: 10),
      Duration(milliseconds: 20),
    ]);
  });

  test('no-result is not hammered automatically but remains retryable later',
      () async {
    final fake = _FakeReverseGeocodingService((_, __) async {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.noResult,
      );
    });
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      initialRetryDelay: Duration.zero,
    );

    final result = await service.run(
      footprints: [
        Footprint(id: 'no-result', name: '无结果', lat: 25, lng: 100),
      ],
      footprintRepository: footprintRepository,
    );

    expect(fake.calls, 1);
    expect(result.failed, 1);
    expect(result.failures.single.kind, GeocodingFailureKind.noResult);
    expect(result.failures.single.canRetry, isTrue);
    expect(result.failures.single.attemptCount, 1);
    expect(result.failures.single.reason, '未找到该坐标对应的地区');
  });

  test('one final service failure does not stop the remaining batch', () async {
    final fake = _FakeReverseGeocodingService((lat, __) async {
      if (lat == 25) {
        throw GeocodingServiceException.forKind(
          GeocodingFailureKind.rateLimited,
        );
      }
      return yunnanResult;
    });
    final delays = <Duration>[];
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      maxRequestAttempts: 3,
      initialRetryDelay: const Duration(milliseconds: 5),
      maximumRetryDelay: const Duration(milliseconds: 10),
      delay: (duration) async => delays.add(duration),
    );

    final result = await service.run(
      footprints: [
        Footprint(id: 'limited', name: '限流', lat: 25, lng: 100),
        Footprint(id: 'next', name: '下一条', lat: 26, lng: 101),
      ],
      footprintRepository: footprintRepository,
    );

    expect(result.failed, 1);
    expect(result.success, 1);
    expect(fake.calls, 4);
    expect(result.failures.single.kind, GeocodingFailureKind.rateLimited);
    expect(result.failures.single.attemptCount, 3);
    expect(delays, const [
      Duration(milliseconds: 5),
      Duration(milliseconds: 10),
    ]);
  });

  test('batch never has more than one reverse request active', () async {
    var active = 0;
    var maxActive = 0;
    final fake = _FakeReverseGeocodingService((_, __) async {
      active++;
      if (active > maxActive) maxActive = active;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      active--;
      return yunnanResult;
    });
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [
        Footprint(id: 'serial-1', name: '一', lat: 25, lng: 100),
        Footprint(id: 'serial-2', name: '二', lat: 26, lng: 101),
        Footprint(id: 'serial-3', name: '三', lat: 27, lng: 102),
      ],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 3);
    expect(fake.calls, 3);
    expect(maxActive, 1);
  });

  test('nearby transient failures use short cache and explicit retry clears it',
      () async {
    final fake = _FakeReverseGeocodingService((_, __) async {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.network,
        provider: 'test-provider',
        providerCode: 'offline',
      );
    });
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: fake,
      minimumRequestInterval: Duration.zero,
      maxRequestAttempts: 1,
      cacheCoordinatePrecision: 4,
    );
    final first = await footprintRepository.create(
      Footprint(id: 'failure-cache-1', name: '一', lat: 25.00001, lng: 100),
    );
    final second = await footprintRepository.create(
      Footprint(id: 'failure-cache-2', name: '二', lat: 25.00002, lng: 100),
    );

    final initial = await service.run(
      footprints: [first, second],
      footprintRepository: footprintRepository,
    );

    expect(initial.failed, 2);
    expect(initial.cacheHits, 1);
    expect(fake.calls, 1);
    expect(service.failureCacheSize, 1);

    final retried = await service.run(
      footprints: [
        footprintRepository.getById(first.id)!,
        footprintRepository.getById(second.id)!,
      ],
      footprintRepository: footprintRepository,
      retryFailedOnly: true,
    );

    expect(retried.failed, 2);
    expect(retried.cacheHits, 1);
    expect(fake.calls, 2);
  });

  test('nearby-city approximation is successful and preserves original GPS',
      () async {
    final photo = await photoRepository.create(
      Photo(
        id: 'offshore-photo',
        path: '/tmp/offshore.jpg',
        lat: -33.882758,
        lng: 151.325547,
        footprintId: 'offshore-footprint',
        locationSource: PhotoLocationSource.exif,
      ),
    );
    final footprint = await footprintRepository.create(
      Footprint(
        id: 'offshore-footprint',
        name: '7月27日的足迹',
        lat: -33.882758,
        lng: 151.325547,
        photoIds: [photo.id],
        locationSource: PhotoLocationSource.exif,
      ),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: _FakeReverseGeocodingService(
        (_, __) async => const ReverseGeocodingResult(
          city: 'Sydney附近',
          country: 'Australia',
          countryCode: 'AU',
          administrativeArea: 'New South Wales',
          isApproximate: true,
          nearbyCityName: 'Sydney',
          nearbyCityDistanceKm: 10.9,
          provider: 'photon_openstreetmap_nearby_city',
        ),
      ),
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
      photoRepository: photoRepository,
    );

    expect(result.success, 1);
    expect(result.approximate, 1);
    expect(result.failed, 0);
    final storedFootprint = footprintRepository.getById(footprint.id)!;
    expect(storedFootprint.lat, -33.882758);
    expect(storedFootprint.lng, 151.325547);
    expect(storedFootprint.city, 'Sydney附近');
    expect(storedFootprint.locationSource, PhotoLocationSource.nearbyCity);
    expect(storedFootprint.geocodingStatus, GeocodingStatus.approximate);
    expect(storedFootprint.nearbyCityName, 'Sydney');
    expect(storedFootprint.nearbyCityDistanceKm, 10.9);

    final storedPhoto = photoRepository.getById(photo.id)!;
    expect(storedPhoto.lat, -33.882758);
    expect(storedPhoto.lng, 151.325547);
    expect(storedPhoto.locationCity, 'Sydney附近');
    expect(storedPhoto.locationSource, PhotoLocationSource.nearbyCity);
    expect(storedPhoto.geocodingStatus, GeocodingStatus.approximate);

    final inventory = service.diagnose(
      [storedFootprint],
      photos: [storedPhoto],
    );
    expect(inventory.approximateLocations, 1);
    expect(inventory.totalPending, 0);
    expect(
      inventory.details.single.category,
      FootprintLocationDiagnosticCategory.approximateLocation,
    );

    final rerun = await service.run(
      footprints: [storedFootprint],
      footprintRepository: footprintRepository,
      photoRepository: photoRepository,
    );
    expect(rerun.success, 0);
    expect(rerun.failed, 0);
    expect(rerun.skipped, 1);
  });

  test('no nearby city is stored as neutral approximation without red failure',
      () async {
    final footprint = await footprintRepository.create(
      Footprint(id: 'remote-water', name: '海上位置', lat: -50, lng: 150),
    );
    final service = FootprintReverseGeocodingBatchService(
      reverseGeocodingService: _FakeReverseGeocodingService(
        (_, __) async => const ReverseGeocodingResult(
          isApproximate: true,
          provider: 'no_administrative_area',
        ),
      ),
      minimumRequestInterval: Duration.zero,
    );

    final result = await service.run(
      footprints: [footprint],
      footprintRepository: footprintRepository,
    );

    expect(result.success, 1);
    expect(result.approximate, 1);
    expect(result.failed, 0);
    final stored = footprintRepository.getById(footprint.id)!;
    expect(stored.geocodingStatus, GeocodingStatus.approximate);
    expect(stored.locationSource, PhotoLocationSource.reverseGeocoded);
    expect(stored.nearbyCityName, isNull);
    expect(stored.lat, -50);
    expect(stored.lng, 150);
  });
}

class _FakeReverseGeocodingService implements ReverseGeocodingService {
  _FakeReverseGeocodingService(this.handler);

  final Future<ReverseGeocodingResult?> Function(double lat, double lng)
      handler;
  int calls = 0;

  @override
  bool get requiresNetwork => true;

  @override
  Future<ReverseGeocodingResult?> reverse({
    required double lat,
    required double lng,
  }) {
    calls++;
    return handler(lat, lng);
  }
}
