import 'dart:async';

import '../../data/models/footprint.dart';
import '../../data/models/location_metadata.dart';
import '../../data/models/photo.dart';
import '../../data/repositories/footprint_repository.dart';
import '../../data/repositories/photo_repository.dart';
import 'coordinate_transform_service.dart';
import 'reverse_geocoding_service.dart';

enum FootprintGeocodingSkipReason {
  missingCoordinates,
  invalidCoordinates,
  alreadyStructured,
  notFailed,
  changedDuringRequest,
}

enum FootprintLocationDiagnosticCategory {
  noGps,
  invalidGps,
  validGpsPending,
  previousFailureUnknown,
  noResult,
  networkUnavailable,
  timeout,
  rateLimited,
  serviceUnavailable,
  networkPermissionMissing,
  permissionDenied,
  requestCancelled,
  unknownFailure,
  coordinateSystemIssue,
  approximateLocation,
  alreadyStructured,
  completed,
}

extension FootprintLocationDiagnosticCategoryPresentation
    on FootprintLocationDiagnosticCategory {
  String get label => switch (this) {
        FootprintLocationDiagnosticCategory.noGps => '没有 GPS',
        FootprintLocationDiagnosticCategory.invalidGps => 'GPS 无效',
        FootprintLocationDiagnosticCategory.validGpsPending => 'GPS 有效，待识别',
        FootprintLocationDiagnosticCategory.previousFailureUnknown =>
          '上次失败，原因未记录',
        FootprintLocationDiagnosticCategory.noResult => '逆地理编码无结果',
        FootprintLocationDiagnosticCategory.networkUnavailable => '无网络连接',
        FootprintLocationDiagnosticCategory.timeout => '请求超时',
        FootprintLocationDiagnosticCategory.rateLimited => '服务限流',
        FootprintLocationDiagnosticCategory.serviceUnavailable => '服务暂时不可用',
        FootprintLocationDiagnosticCategory.networkPermissionMissing =>
          'macOS 网络权限缺失',
        FootprintLocationDiagnosticCategory.permissionDenied => '系统权限不可用',
        FootprintLocationDiagnosticCategory.requestCancelled => '请求已取消',
        FootprintLocationDiagnosticCategory.unknownFailure => '未知错误',
        FootprintLocationDiagnosticCategory.coordinateSystemIssue => '坐标系统待确认',
        FootprintLocationDiagnosticCategory.approximateLocation => '近似地区',
        FootprintLocationDiagnosticCategory.alreadyStructured => '已有地区信息',
        FootprintLocationDiagnosticCategory.completed => '识别成功',
      };
}

enum LocationDiagnosticRecordType { footprint, photo }

class FootprintLocationDiagnostic {
  const FootprintLocationDiagnostic({
    required this.footprintId,
    required this.footprintName,
    required this.category,
    required this.message,
    required this.canRetry,
    required this.lat,
    required this.lng,
    this.stableCode,
    this.rawProviderCode,
    this.attemptCount = 0,
    this.recordType = LocationDiagnosticRecordType.footprint,
  });

  final String footprintId;
  final String footprintName;
  final FootprintLocationDiagnosticCategory category;
  final String message;
  final bool canRetry;
  final double lat;
  final double lng;
  final String? stableCode;
  final String? rawProviderCode;
  final int attemptCount;
  final LocationDiagnosticRecordType recordType;
}

class FootprintGeocodingInventory {
  const FootprintGeocodingInventory({required this.details});

  final List<FootprintLocationDiagnostic> details;

  int count(FootprintLocationDiagnosticCategory category) =>
      details.where((detail) => detail.category == category).length;

  int get totalPending => details.where((detail) {
        return detail.category !=
                FootprintLocationDiagnosticCategory.alreadyStructured &&
            detail.category !=
                FootprintLocationDiagnosticCategory.approximateLocation;
      }).length;

  int get noGps => count(FootprintLocationDiagnosticCategory.noGps);
  int get invalidGps => count(FootprintLocationDiagnosticCategory.invalidGps);
  int get validGpsPending =>
      count(FootprintLocationDiagnosticCategory.validGpsPending);
  int get networkFailures =>
      count(FootprintLocationDiagnosticCategory.networkUnavailable);
  int get timeoutFailures => count(FootprintLocationDiagnosticCategory.timeout);
  int get rateLimitedFailures =>
      count(FootprintLocationDiagnosticCategory.rateLimited);
  int get serviceUnavailableFailures =>
      count(FootprintLocationDiagnosticCategory.serviceUnavailable);
  int get permissionFailures =>
      count(FootprintLocationDiagnosticCategory.permissionDenied);
  int get networkPermissionFailures =>
      count(FootprintLocationDiagnosticCategory.networkPermissionMissing);
  int get cancelledFailures =>
      count(FootprintLocationDiagnosticCategory.requestCancelled);
  int get unknownFailures =>
      count(FootprintLocationDiagnosticCategory.unknownFailure);
  int get previousFailuresUnknown =>
      count(FootprintLocationDiagnosticCategory.previousFailureUnknown);
  int get coordinateSystemIssues =>
      count(FootprintLocationDiagnosticCategory.coordinateSystemIssue);
  int get approximateLocations =>
      count(FootprintLocationDiagnosticCategory.approximateLocation);

  /// Compatibility aggregate for callers that predate fine-grained failures.
  int get serviceFailures =>
      networkFailures +
      timeoutFailures +
      rateLimitedFailures +
      serviceUnavailableFailures +
      networkPermissionFailures +
      permissionFailures +
      cancelledFailures +
      unknownFailures;
}

class FootprintGeocodingFailure {
  const FootprintGeocodingFailure({
    required this.footprintId,
    required this.reason,
    required this.canRetry,
    this.timedOut = false,
    this.footprintName = '',
    this.lat = 0,
    this.lng = 0,
    this.kind = GeocodingFailureKind.unknown,
    this.stableCode,
    this.rawProviderCode,
    this.attemptCount = 1,
  });

  final String footprintId;
  final String reason;
  final bool canRetry;
  final bool timedOut;
  final String footprintName;
  final double lat;
  final double lng;
  final GeocodingFailureKind kind;
  final String? stableCode;
  final String? rawProviderCode;
  final int attemptCount;

  FootprintLocationDiagnostic get diagnostic => FootprintLocationDiagnostic(
        footprintId: footprintId,
        footprintName: footprintName,
        category: _diagnosticCategoryForFailure(kind),
        message: reason,
        canRetry: canRetry,
        lat: lat,
        lng: lng,
        stableCode: stableCode,
        rawProviderCode: rawProviderCode,
        attemptCount: attemptCount,
      );
}

class FootprintGeocodingSkip {
  const FootprintGeocodingSkip({
    required this.footprintId,
    required this.reason,
    this.footprintName = '',
    this.lat = 0,
    this.lng = 0,
  });

  final String footprintId;
  final FootprintGeocodingSkipReason reason;
  final String footprintName;
  final double lat;
  final double lng;

  FootprintLocationDiagnostic get diagnostic => FootprintLocationDiagnostic(
        footprintId: footprintId,
        footprintName: footprintName,
        category: switch (reason) {
          FootprintGeocodingSkipReason.missingCoordinates =>
            FootprintLocationDiagnosticCategory.noGps,
          FootprintGeocodingSkipReason.invalidCoordinates =>
            FootprintLocationDiagnosticCategory.invalidGps,
          FootprintGeocodingSkipReason.alreadyStructured =>
            FootprintLocationDiagnosticCategory.alreadyStructured,
          FootprintGeocodingSkipReason.changedDuringRequest =>
            FootprintLocationDiagnosticCategory.coordinateSystemIssue,
          FootprintGeocodingSkipReason.notFailed =>
            FootprintLocationDiagnosticCategory.validGpsPending,
        },
        message: switch (reason) {
          FootprintGeocodingSkipReason.missingCoordinates => '照片没有 GPS，可手动补充地点',
          FootprintGeocodingSkipReason.invalidCoordinates => 'GPS 数据无效，请手动补充地点',
          FootprintGeocodingSkipReason.alreadyStructured => '已有结构化地区信息，已跳过',
          FootprintGeocodingSkipReason.changedDuringRequest =>
            '识别过程中坐标发生变化，未写入旧结果',
          FootprintGeocodingSkipReason.notFailed => '该记录不是上次识别失败项',
        },
        canRetry: reason == FootprintGeocodingSkipReason.changedDuringRequest,
        lat: lat,
        lng: lng,
        stableCode: reason.name,
      );
}

class FootprintGeocodingProgress {
  const FootprintGeocodingProgress({
    required this.current,
    required this.total,
    required this.success,
    required this.failed,
    required this.skipped,
    required this.cacheHits,
    required this.retries,
    required this.footprintId,
    this.fromCache = false,
    this.approximate = 0,
  });

  final int current;
  final int total;
  final int success;
  final int failed;
  final int skipped;
  final int cacheHits;
  final int retries;
  final String footprintId;
  final bool fromCache;
  final int approximate;

  double get fraction => total == 0 ? 1 : current / total;
}

class FootprintGeocodingBatchResult {
  const FootprintGeocodingBatchResult({
    required this.total,
    required this.success,
    required this.failed,
    required this.skipped,
    required this.cacheHits,
    required this.retries,
    required this.failures,
    required this.skips,
    this.approximate = 0,
  });

  final int total;
  final int success;
  final int failed;
  final int skipped;
  final int cacheHits;
  final int retries;
  final List<FootprintGeocodingFailure> failures;
  final List<FootprintGeocodingSkip> skips;
  final int approximate;

  int get attempted => success + failed;
  bool get canRetry => failures.any((failure) => failure.canRetry);

  List<FootprintLocationDiagnostic> get issueDetails => List.unmodifiable([
        ...skips
            .where(
              (skip) =>
                  skip.reason != FootprintGeocodingSkipReason.alreadyStructured,
            )
            .map((skip) => skip.diagnostic),
        ...failures.map((failure) => failure.diagnostic),
      ]);

  int issueCount(FootprintLocationDiagnosticCategory category) =>
      issueDetails.where((detail) => detail.category == category).length;

  int get noGps => issueCount(FootprintLocationDiagnosticCategory.noGps);
  int get invalidGps =>
      issueCount(FootprintLocationDiagnosticCategory.invalidGps);
  int get noResult => issueCount(FootprintLocationDiagnosticCategory.noResult);
  int get networkFailures =>
      issueCount(FootprintLocationDiagnosticCategory.networkUnavailable);
  int get timeoutFailures =>
      issueCount(FootprintLocationDiagnosticCategory.timeout);
  int get rateLimitedFailures =>
      issueCount(FootprintLocationDiagnosticCategory.rateLimited);
  int get serviceUnavailableFailures =>
      issueCount(FootprintLocationDiagnosticCategory.serviceUnavailable);
  int get permissionFailures =>
      issueCount(FootprintLocationDiagnosticCategory.permissionDenied);
  int get networkPermissionFailures =>
      issueCount(FootprintLocationDiagnosticCategory.networkPermissionMissing);
  int get cancelledFailures =>
      issueCount(FootprintLocationDiagnosticCategory.requestCancelled);
  int get unknownFailures =>
      issueCount(FootprintLocationDiagnosticCategory.unknownFailure);
  int get coordinateSystemIssues => issueCount(
        FootprintLocationDiagnosticCategory.coordinateSystemIssue,
      );

  /// Compatibility aggregate retained while UI moves to specific categories.
  int get networkOrServiceFailures =>
      networkFailures +
      timeoutFailures +
      rateLimitedFailures +
      serviceUnavailableFailures +
      networkPermissionFailures +
      permissionFailures +
      cancelledFailures +
      unknownFailures;
}

typedef FootprintGeocodingProgressCallback = void Function(
  FootprintGeocodingProgress progress,
);

typedef GeocodingDelay = Future<void> Function(Duration duration);

class _CachedGeocodingFailure {
  const _CachedGeocodingFailure({
    required this.error,
    required this.expiresAt,
  });

  final GeocodingServiceException error;
  final DateTime expiresAt;
}

/// Sequentially enriches existing footprints that have valid GPS but no region.
///
/// The service sends only normalized coordinates to [reverseGeocodingService].
/// It never uploads photos or EXIF, never infers location from IP, and never
/// changes a footprint's travel time. User-confirmed values are merged with
/// highest priority: reverse-geocoded values only fill currently blank fields.
class FootprintReverseGeocodingBatchService {
  FootprintReverseGeocodingBatchService({
    required this.reverseGeocodingService,
    // Kept above the combined native + HTTP-fallback budget so a retry never
    // starts while either provider is still completing.
    this.requestTimeout = const Duration(seconds: 60),
    // Public fallback services have no SLA. Keep the batch deliberately slow
    // and serial instead of issuing a burst of 31 requests.
    this.minimumRequestInterval = const Duration(seconds: 1),
    this.maxRequestAttempts = 3,
    this.initialRetryDelay = const Duration(seconds: 1),
    this.maximumRetryDelay = const Duration(seconds: 8),
    this.cacheCoordinatePrecision = 4,
    this.failureCacheTtl = const Duration(seconds: 30),
    CoordinateTransformService coordinateTransformService =
        const CoordinateTransformService(),
    DateTime Function()? clock,
    GeocodingDelay? delay,
  })  : _coordinateTransformService = coordinateTransformService,
        _clock = clock ?? DateTime.now,
        _delay = delay ?? Future<void>.delayed {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
    if (minimumRequestInterval.isNegative) {
      throw ArgumentError.value(
        minimumRequestInterval,
        'minimumRequestInterval',
      );
    }
    if (maxRequestAttempts < 1) {
      throw ArgumentError.value(maxRequestAttempts, 'maxRequestAttempts');
    }
    if (initialRetryDelay.isNegative) {
      throw ArgumentError.value(initialRetryDelay, 'initialRetryDelay');
    }
    if (maximumRetryDelay.isNegative) {
      throw ArgumentError.value(maximumRetryDelay, 'maximumRetryDelay');
    }
    if (cacheCoordinatePrecision < 0 || cacheCoordinatePrecision > 8) {
      throw ArgumentError.value(
        cacheCoordinatePrecision,
        'cacheCoordinatePrecision',
      );
    }
    if (failureCacheTtl.isNegative) {
      throw ArgumentError.value(failureCacheTtl, 'failureCacheTtl');
    }
  }

  final ReverseGeocodingService reverseGeocodingService;
  final Duration requestTimeout;
  final Duration minimumRequestInterval;
  final int maxRequestAttempts;
  final Duration initialRetryDelay;
  final Duration maximumRetryDelay;
  final int cacheCoordinatePrecision;
  final Duration failureCacheTtl;
  final CoordinateTransformService _coordinateTransformService;
  final DateTime Function() _clock;
  final GeocodingDelay _delay;
  final Map<String, ReverseGeocodingResult> _cache = {};
  final Map<String, _CachedGeocodingFailure> _failureCache = {};
  bool _hasIssuedRequest = false;

  int get cacheSize => _cache.length;
  int get failureCacheSize => _failureCache.length;

  void clearCache() {
    _cache.clear();
    _failureCache.clear();
  }

  FootprintGeocodingInventory diagnose(
    Iterable<Footprint> footprints, {
    Iterable<Photo> photos = const [],
  }) {
    final footprintList = footprints.toList(growable: false);
    final details = <FootprintLocationDiagnostic>[];
    for (final footprint in footprintList) {
      details.add(_diagnoseFootprint(footprint));
    }
    final representedPhotoIds = <String>{
      for (final footprint in footprintList) ...footprint.photoIds,
    };
    final footprintIds = footprintList.map((footprint) => footprint.id).toSet();
    for (final photo in photos) {
      final representedByFootprint = representedPhotoIds.contains(photo.id) ||
          (photo.footprintId != null &&
              footprintIds.contains(photo.footprintId));
      if (!representedByFootprint) details.add(_diagnosePhoto(photo));
    }
    return FootprintGeocodingInventory(
      details: List.unmodifiable(details),
    );
  }

  List<Footprint> maintenanceFootprints(Iterable<Footprint> footprints) {
    return footprints
        .where((footprint) => !_hasHighQualityStructuredLocation(footprint))
        .toList(growable: false);
  }

  List<Footprint> eligibleFootprints(
    Iterable<Footprint> footprints, {
    bool retryFailedOnly = false,
  }) {
    return footprints
        .where(
          (footprint) =>
              _skipReason(footprint, retryFailedOnly: retryFailedOnly) == null,
        )
        .toList(growable: false);
  }

  Future<FootprintGeocodingBatchResult> run({
    required Iterable<Footprint> footprints,
    required FootprintRepository footprintRepository,
    PhotoRepository? photoRepository,
    FootprintGeocodingProgressCallback? onProgress,
    bool retryFailedOnly = false,
  }) async {
    // An explicit user retry must make a real provider request instead of
    // immediately replaying the short-lived failure from the previous run.
    if (retryFailedOnly) _failureCache.clear();
    final input = footprints.toList(growable: false);
    final failures = <FootprintGeocodingFailure>[];
    final skips = <FootprintGeocodingSkip>[];
    var success = 0;
    var failed = 0;
    var skipped = 0;
    var cacheHits = 0;
    var retries = 0;
    var approximate = 0;

    for (var index = 0; index < input.length; index++) {
      final inputFootprint = input[index];
      // Re-read before every item so a user edit made while an earlier request
      // was running is never replaced by the stale batch snapshot.
      final footprint =
          footprintRepository.getById(inputFootprint.id) ?? inputFootprint;
      final skipReason = _skipReason(
        footprint,
        retryFailedOnly: retryFailedOnly,
      );
      if (skipReason != null) {
        skipped++;
        skips.add(
          FootprintGeocodingSkip(
            footprintId: footprint.id,
            reason: skipReason,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
          ),
        );
        _report(
          onProgress,
          index: index,
          total: input.length,
          success: success,
          failed: failed,
          skipped: skipped,
          cacheHits: cacheHits,
          retries: retries,
          footprintId: footprint.id,
        );
        continue;
      }

      await footprintRepository.update(
        footprint.copyWith(geocodingStatus: GeocodingStatus.pending),
      );

      var fromCache = false;
      var attemptCount = 0;
      try {
        final point = _coordinateTransformService.toDatabaseStandard(
          CoordinatePoint(
            lat: footprint.lat,
            lng: footprint.lng,
            referenceSystem: footprint.coordinateSystem,
          ),
        );
        final cacheKey = _coordinateCacheKey(point.lat, point.lng);
        final cached = _cache[cacheKey];
        final cachedFailure =
            cached == null ? _getCachedFailure(cacheKey) : null;
        fromCache = cached != null || cachedFailure != null;
        if (fromCache) cacheHits++;
        if (cachedFailure != null) throw cachedFailure;
        final result = cached ??
            await _requestWithRetry(
              point,
              onAttempt: () => attemptCount++,
              onRetry: () {
                retries++;
                _report(
                  onProgress,
                  index: index,
                  total: input.length,
                  success: success,
                  failed: failed,
                  skipped: skipped,
                  cacheHits: cacheHits,
                  retries: retries,
                  footprintId: footprint.id,
                );
              },
            );
        if (result == null || !_hasUsableResult(result)) {
          final error = GeocodingServiceException.forKind(
            reverseGeocodingService is UnavailableReverseGeocodingService
                ? GeocodingFailureKind.unsupported
                : GeocodingFailureKind.noResult,
          );
          if (!fromCache) _cacheFailure(cacheKey, error);
          throw error;
        } else {
          if (!fromCache) {
            _cache[cacheKey] = result;
            _failureCache.remove(cacheKey);
          }
          final saved = await _saveSuccess(
            footprint: footprint,
            result: result,
            footprintRepository: footprintRepository,
            photoRepository: photoRepository,
          );
          if (saved) {
            success++;
            if (result.isApproximate) approximate++;
          } else {
            skipped++;
            skips.add(
              FootprintGeocodingSkip(
                footprintId: footprint.id,
                reason: FootprintGeocodingSkipReason.changedDuringRequest,
                footprintName: footprint.name,
                lat: footprint.lat,
                lng: footprint.lng,
              ),
            );
          }
        }
      } on TimeoutException catch (_) {
        await _saveFailureStatus(
          footprint: footprint,
          status: GeocodingStatus.failed,
          footprintRepository: footprintRepository,
          photoRepository: photoRepository,
        );
        failed++;
        failures.add(
          FootprintGeocodingFailure(
            footprintId: footprint.id,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
            reason: GeocodingFailureKind.timeout.userMessage,
            canRetry: true,
            timedOut: true,
            kind: GeocodingFailureKind.timeout,
            stableCode: GeocodingFailureKind.timeout.stableCode,
            rawProviderCode: 'runtimeType=TimeoutException',
            attemptCount: attemptCount,
          ),
        );
      } on GeocodingServiceException catch (error) {
        final unavailable = error.kind == GeocodingFailureKind.unsupported;
        final point = _coordinateTransformService.toDatabaseStandard(
          CoordinatePoint(
            lat: footprint.lat,
            lng: footprint.lng,
            referenceSystem: footprint.coordinateSystem,
          ),
        );
        if (!fromCache) {
          _cacheFailure(_coordinateCacheKey(point.lat, point.lng), error);
        }
        await _saveFailureStatus(
          footprint: footprint,
          status: unavailable
              ? GeocodingStatus.unavailable
              : GeocodingStatus.failed,
          footprintRepository: footprintRepository,
          photoRepository: photoRepository,
        );
        failed++;
        failures.add(
          FootprintGeocodingFailure(
            footprintId: footprint.id,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
            reason: error.message,
            canRetry: error.retryable,
            timedOut: error.kind == GeocodingFailureKind.timeout,
            kind: error.kind,
            stableCode: error.code ?? error.kind.stableCode,
            rawProviderCode: error.providerDiagnostic,
            attemptCount: attemptCount,
          ),
        );
      } on ArgumentError catch (_) {
        await _saveFailureStatus(
          footprint: footprint,
          status: GeocodingStatus.failed,
          footprintRepository: footprintRepository,
          photoRepository: photoRepository,
        );
        failed++;
        failures.add(
          FootprintGeocodingFailure(
            footprintId: footprint.id,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
            reason: GeocodingFailureKind.coordinateSystem.userMessage,
            canRetry: false,
            kind: GeocodingFailureKind.coordinateSystem,
            stableCode: GeocodingFailureKind.coordinateSystem.stableCode,
            attemptCount: attemptCount,
          ),
        );
      } on UnsupportedError catch (_) {
        await _saveFailureStatus(
          footprint: footprint,
          status: GeocodingStatus.failed,
          footprintRepository: footprintRepository,
          photoRepository: photoRepository,
        );
        failed++;
        failures.add(
          FootprintGeocodingFailure(
            footprintId: footprint.id,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
            reason: GeocodingFailureKind.coordinateSystem.userMessage,
            canRetry: false,
            kind: GeocodingFailureKind.coordinateSystem,
            stableCode: GeocodingFailureKind.coordinateSystem.stableCode,
            attemptCount: attemptCount,
          ),
        );
      } catch (error) {
        await _saveFailureStatus(
          footprint: footprint,
          status: GeocodingStatus.failed,
          footprintRepository: footprintRepository,
          photoRepository: photoRepository,
        );
        failed++;
        failures.add(
          FootprintGeocodingFailure(
            footprintId: footprint.id,
            footprintName: footprint.name,
            lat: footprint.lat,
            lng: footprint.lng,
            reason: GeocodingFailureKind.unknown.userMessage,
            canRetry: true,
            kind: GeocodingFailureKind.unknown,
            stableCode: GeocodingFailureKind.unknown.stableCode,
            rawProviderCode: _safeRuntimeType(error),
            attemptCount: attemptCount,
          ),
        );
      }

      _report(
        onProgress,
        index: index,
        total: input.length,
        success: success,
        failed: failed,
        skipped: skipped,
        cacheHits: cacheHits,
        retries: retries,
        approximate: approximate,
        footprintId: footprint.id,
        fromCache: fromCache,
      );
    }

    return FootprintGeocodingBatchResult(
      total: input.length,
      success: success,
      failed: failed,
      skipped: skipped,
      cacheHits: cacheHits,
      retries: retries,
      approximate: approximate,
      failures: List.unmodifiable(failures),
      skips: List.unmodifiable(skips),
    );
  }

  Future<ReverseGeocodingResult?> _requestWithRetry(
    CoordinatePoint point, {
    required void Function() onAttempt,
    required void Function() onRetry,
  }) async {
    for (var attempt = 1; attempt <= maxRequestAttempts; attempt++) {
      onAttempt();
      try {
        return await _issueRequest(point);
      } on TimeoutException {
        final error = GeocodingServiceException.forKind(
          GeocodingFailureKind.timeout,
        );
        if (attempt >= maxRequestAttempts) throw error;
        onRetry();
        await _delay(_retryDelay(attempt));
      } on GeocodingServiceException catch (error) {
        if (!error.retryable ||
            !error.kind.shouldRetryAutomatically ||
            attempt >= maxRequestAttempts) {
          rethrow;
        }
        onRetry();
        await _delay(_retryDelay(attempt));
      }
    }
    throw StateError('Unreachable reverse-geocoding retry state.');
  }

  Future<ReverseGeocodingResult?> _issueRequest(CoordinatePoint point) async {
    if (_hasIssuedRequest && minimumRequestInterval > Duration.zero) {
      await _delay(minimumRequestInterval);
    }
    _hasIssuedRequest = true;
    try {
      return await reverseGeocodingService
          .reverse(lat: point.lat, lng: point.lng)
          .timeout(requestTimeout);
    } on GeocodingServiceException {
      rethrow;
    } on TimeoutException {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.timeout,
        providerCode: 'TimeoutException',
      );
    } catch (error) {
      throw GeocodingServiceException.forKind(
        GeocodingFailureKind.unknown,
        providerCode: _safeRuntimeType(error),
      );
    }
  }

  GeocodingServiceException? _getCachedFailure(String key) {
    final cached = _failureCache[key];
    if (cached == null) return null;
    if (!cached.expiresAt.isAfter(_clock())) {
      _failureCache.remove(key);
      return null;
    }
    return cached.error;
  }

  void _cacheFailure(String key, GeocodingServiceException error) {
    if (failureCacheTtl == Duration.zero || !error.retryable) return;
    _failureCache[key] = _CachedGeocodingFailure(
      error: error,
      expiresAt: _clock().add(failureCacheTtl),
    );
  }

  Duration _retryDelay(int failedAttempt) {
    if (initialRetryDelay == Duration.zero) return Duration.zero;
    final multiplier = 1 << (failedAttempt - 1).clamp(0, 20);
    final microseconds = initialRetryDelay.inMicroseconds * multiplier;
    return Duration(
      microseconds: microseconds.clamp(
        0,
        maximumRetryDelay.inMicroseconds,
      ),
    );
  }

  Future<bool> _saveSuccess({
    required Footprint footprint,
    required ReverseGeocodingResult result,
    required FootprintRepository footprintRepository,
    required PhotoRepository? photoRepository,
  }) async {
    final geocodedAt = _clock();
    final current = footprintRepository.getById(footprint.id) ?? footprint;
    if (!_sameStoredCoordinates(current, footprint)) {
      await footprintRepository.update(
        current.copyWith(geocodingStatus: GeocodingStatus.notRequested),
      );
      return false;
    }
    final updated = current.copyWith(
      address: _preferExisting(current.address, result.address),
      placeName: _preferExisting(current.placeName, result.placeName),
      city: _preferExisting(current.city, result.city),
      region: _preferExisting(current.region, result.region),
      country: _preferExisting(current.country, result.country),
      countryCode: _preferExisting(current.countryCode, result.countryCode),
      administrativeArea: _preferExisting(
        current.administrativeArea,
        result.administrativeArea,
      ),
      subAdministrativeArea: _preferExisting(
        current.subAdministrativeArea,
        result.subAdministrativeArea,
      ),
      district: _preferExisting(current.district, result.district),
      nearbyCityName: result.nearbyCityName,
      nearbyCityDistanceKm: result.nearbyCityDistanceKm,
      locationSource: _automaticSourceFor(current.locationSource, result),
      geocodingStatus: result.isApproximate
          ? GeocodingStatus.approximate
          : GeocodingStatus.success,
      geocodedAt: geocodedAt,
      geocodingProvider: result.provider,
    );
    await footprintRepository.update(updated);

    if (photoRepository == null) return true;
    for (final photo in _linkedPhotos(footprint, photoRepository)) {
      // A footprint may reference several photos. Only propagate an address
      // to photos whose own GPS resolves to the same cache cell; otherwise a
      // nearby-but-different city/district could be written to the wrong
      // photo. Existing user-entered fields remain protected below as well.
      if (!photo.hasGps || !_photoMatchesFootprintCoordinate(photo, current)) {
        continue;
      }
      final updatedPhoto = photo.copyWith(
        locationName: _preferExisting(photo.locationName, result.placeName),
        locationCity: _preferExisting(photo.locationCity, result.city),
        locationRegion: _preferExisting(photo.locationRegion, result.region),
        locationCountry: _preferExisting(photo.locationCountry, result.country),
        locationAddress: _preferExisting(photo.locationAddress, result.address),
        locationCountryCode:
            _preferExisting(photo.locationCountryCode, result.countryCode),
        locationAdministrativeArea: _preferExisting(
          photo.locationAdministrativeArea,
          result.administrativeArea,
        ),
        locationSubAdministrativeArea: _preferExisting(
          photo.locationSubAdministrativeArea,
          result.subAdministrativeArea,
        ),
        locationDistrict:
            _preferExisting(photo.locationDistrict, result.district),
        nearbyCityName: result.nearbyCityName,
        nearbyCityDistanceKm: result.nearbyCityDistanceKm,
        locationSource: _automaticSourceFor(photo.locationSource, result),
        geocodingStatus: result.isApproximate
            ? GeocodingStatus.approximate
            : GeocodingStatus.success,
        geocodedAt: geocodedAt,
        geocodingProvider: result.provider,
      );
      await photoRepository.update(updatedPhoto);
    }
    return true;
  }

  Future<void> _saveFailureStatus({
    required Footprint footprint,
    required GeocodingStatus status,
    required FootprintRepository footprintRepository,
    required PhotoRepository? photoRepository,
  }) async {
    final current = footprintRepository.getById(footprint.id) ?? footprint;
    if (!_sameStoredCoordinates(current, footprint)) {
      await footprintRepository.update(
        current.copyWith(geocodingStatus: GeocodingStatus.notRequested),
      );
      return;
    }
    await footprintRepository.update(
      current.copyWith(geocodingStatus: status),
    );
    if (photoRepository == null) return;
    for (final photo in _linkedPhotos(footprint, photoRepository)) {
      if (!photo.hasGps ||
          !_photoMatchesFootprintCoordinate(photo, current) ||
          _hasAnyStructuredLocation(photo)) {
        continue;
      }
      await photoRepository.update(photo.copyWith(geocodingStatus: status));
    }
  }

  Iterable<Photo> _linkedPhotos(
    Footprint footprint,
    PhotoRepository repository,
  ) {
    final ids = footprint.photoIds.toSet();
    return repository.getAll().where(
          (photo) =>
              ids.contains(photo.id) || photo.footprintId == footprint.id,
        );
  }

  FootprintGeocodingSkipReason? _skipReason(
    Footprint footprint, {
    required bool retryFailedOnly,
  }) {
    if (!_coordinateTransformService.isValidCoordinate(
      footprint.lat,
      footprint.lng,
    )) {
      return FootprintGeocodingSkipReason.invalidCoordinates;
    }
    if (_hasHighQualityStructuredLocation(footprint)) {
      return FootprintGeocodingSkipReason.alreadyStructured;
    }
    if (retryFailedOnly &&
        footprint.geocodingStatus != GeocodingStatus.failed &&
        footprint.geocodingStatus != GeocodingStatus.unavailable) {
      return FootprintGeocodingSkipReason.notFailed;
    }
    return null;
  }

  FootprintLocationDiagnostic _diagnoseFootprint(Footprint footprint) {
    final base = (
      footprintId: footprint.id,
      footprintName: footprint.name,
      lat: footprint.lat,
      lng: footprint.lng,
    );
    if (!_coordinateTransformService.isValidCoordinate(
      footprint.lat,
      footprint.lng,
    )) {
      return FootprintLocationDiagnostic(
        footprintId: base.footprintId,
        footprintName: base.footprintName,
        category: FootprintLocationDiagnosticCategory.invalidGps,
        message: GeocodingFailureKind.invalidCoordinates.userMessage,
        canRetry: false,
        lat: base.lat,
        lng: base.lng,
        stableCode: GeocodingFailureKind.invalidCoordinates.stableCode,
      );
    }
    if (footprint.geocodingStatus == GeocodingStatus.approximate) {
      return FootprintLocationDiagnostic(
        footprintId: base.footprintId,
        footprintName: base.footprintName,
        category: FootprintLocationDiagnosticCategory.approximateLocation,
        message: _approximateMessage(
          footprint.nearbyCityName,
          footprint.nearbyCityDistanceKm,
        ),
        canRetry: false,
        lat: base.lat,
        lng: base.lng,
        stableCode: 'approximate_location',
      );
    }
    if (_hasHighQualityStructuredLocation(footprint)) {
      return FootprintLocationDiagnostic(
        footprintId: base.footprintId,
        footprintName: base.footprintName,
        category: FootprintLocationDiagnosticCategory.alreadyStructured,
        message: '已有结构化地区信息',
        canRetry: false,
        lat: base.lat,
        lng: base.lng,
        stableCode: 'already_structured',
      );
    }
    if (footprint.geocodingStatus == GeocodingStatus.failed) {
      return FootprintLocationDiagnostic(
        footprintId: base.footprintId,
        footprintName: base.footprintName,
        category: FootprintLocationDiagnosticCategory.previousFailureUnknown,
        message: '上次识别失败，旧版本未记录原因，需重新识别',
        canRetry: true,
        lat: base.lat,
        lng: base.lng,
        stableCode: 'previous_failure_unknown',
      );
    }
    if (footprint.geocodingStatus == GeocodingStatus.unavailable) {
      return FootprintLocationDiagnostic(
        footprintId: base.footprintId,
        footprintName: base.footprintName,
        category: FootprintLocationDiagnosticCategory.serviceUnavailable,
        message: GeocodingFailureKind.unsupported.userMessage,
        canRetry: false,
        lat: base.lat,
        lng: base.lng,
        stableCode: GeocodingFailureKind.unsupported.stableCode,
      );
    }
    return FootprintLocationDiagnostic(
      footprintId: base.footprintId,
      footprintName: base.footprintName,
      category: FootprintLocationDiagnosticCategory.validGpsPending,
      message: 'GPS 有效，地区尚未识别',
      canRetry: true,
      lat: base.lat,
      lng: base.lng,
      stableCode: 'valid_gps_pending',
    );
  }

  FootprintLocationDiagnostic _diagnosePhoto(Photo photo) {
    final name =
        _clean(photo.originalFileName) ?? _clean(photo.locationName) ?? '未命名照片';
    final lat = photo.lat;
    final lng = photo.lng;
    if (lat == null && lng == null) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.noGps,
        message: '照片没有 GPS，可手动补充地点',
        canRetry: false,
        lat: 0,
        lng: 0,
        stableCode: 'missing_gps',
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    if (lat == null ||
        lng == null ||
        !_coordinateTransformService.isValidCoordinate(lat, lng)) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.invalidGps,
        message: GeocodingFailureKind.invalidCoordinates.userMessage,
        canRetry: false,
        lat: lat ?? double.nan,
        lng: lng ?? double.nan,
        stableCode: GeocodingFailureKind.invalidCoordinates.stableCode,
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    if (photo.geocodingStatus == GeocodingStatus.approximate) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.approximateLocation,
        message: _approximateMessage(
          photo.nearbyCityName,
          photo.nearbyCityDistanceKm,
        ),
        canRetry: false,
        lat: lat,
        lng: lng,
        stableCode: 'approximate_location',
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    if (_hasHighQualityPhotoStructuredLocation(photo)) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.alreadyStructured,
        message: '已有结构化地区信息',
        canRetry: false,
        lat: lat,
        lng: lng,
        stableCode: 'already_structured',
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    if (photo.geocodingStatus == GeocodingStatus.failed) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.previousFailureUnknown,
        message: '上次识别失败，旧版本未记录原因，需重新识别',
        canRetry: true,
        lat: lat,
        lng: lng,
        stableCode: 'previous_failure_unknown',
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    if (photo.geocodingStatus == GeocodingStatus.unavailable) {
      return FootprintLocationDiagnostic(
        footprintId: photo.id,
        footprintName: name,
        category: FootprintLocationDiagnosticCategory.serviceUnavailable,
        message: GeocodingFailureKind.unsupported.userMessage,
        canRetry: false,
        lat: lat,
        lng: lng,
        stableCode: GeocodingFailureKind.unsupported.stableCode,
        recordType: LocationDiagnosticRecordType.photo,
      );
    }
    return FootprintLocationDiagnostic(
      footprintId: photo.id,
      footprintName: name,
      category: FootprintLocationDiagnosticCategory.validGpsPending,
      message: 'GPS 有效，地区尚未识别',
      canRetry: true,
      lat: lat,
      lng: lng,
      stableCode: 'valid_gps_pending',
      recordType: LocationDiagnosticRecordType.photo,
    );
  }

  bool _hasHighQualityPhotoStructuredLocation(Photo photo) {
    if (photo.geocodingStatus == GeocodingStatus.approximate) return true;
    final fields = <String?>[
      photo.locationCountry,
      photo.locationAdministrativeArea ?? photo.locationRegion,
      photo.locationCity,
      photo.locationDistrict,
    ].map(_clean).whereType<String>().toSet();
    return fields.length >= 2;
  }

  bool _hasHighQualityStructuredLocation(Footprint footprint) {
    if (footprint.geocodingStatus == GeocodingStatus.approximate) return true;
    final fields = <String?>[
      footprint.country,
      footprint.administrativeArea ?? footprint.region,
      footprint.city,
      footprint.district,
    ].map(_clean).whereType<String>().toSet();
    // A single country or province is useful for display but is not complete
    // enough to skip enrichment. Two independent administrative levels are a
    // conservative indication that the record is already well structured.
    return fields.length >= 2;
  }

  bool _hasAnyStructuredLocation(Photo photo) {
    final fields = <String?>[
      photo.locationCountry,
      photo.locationRegion,
      photo.locationCity,
      photo.locationAdministrativeArea,
      photo.locationSubAdministrativeArea,
      photo.locationDistrict,
    ];
    return fields.any((field) => _clean(field) != null);
  }

  bool _hasUsableResult(ReverseGeocodingResult result) {
    // A POI name or one free-form address is not enough to claim that region
    // recognition succeeded. The provider must return at least one explicit
    // administrative field; GPS remains intact when it does not.
    return result.isApproximate || result.hasStructuredLocation;
  }

  PhotoLocationSource _automaticSourceFor(
    PhotoLocationSource? current,
    ReverseGeocodingResult result,
  ) {
    if (result.isApproximate) {
      if (current == PhotoLocationSource.manual ||
          current == PhotoLocationSource.mapPoint ||
          current == PhotoLocationSource.geocoded) {
        return current!;
      }
      return _clean(result.nearbyCityName) == null
          ? current == PhotoLocationSource.nearbyCity
              ? PhotoLocationSource.reverseGeocoded
              : current ?? PhotoLocationSource.reverseGeocoded
          : PhotoLocationSource.nearbyCity;
    }
    if (current != null &&
        current != PhotoLocationSource.reverseGeocoded &&
        current != PhotoLocationSource.nearbyCity) {
      return current;
    }
    return PhotoLocationSource.reverseGeocoded;
  }

  bool _sameStoredCoordinates(Footprint first, Footprint second) {
    return first.lat == second.lat &&
        first.lng == second.lng &&
        first.coordinateSystem == second.coordinateSystem;
  }

  bool _photoMatchesFootprintCoordinate(Photo photo, Footprint footprint) {
    final photoLat = photo.lat;
    final photoLng = photo.lng;
    if (photoLat == null || photoLng == null) return false;
    try {
      final normalizedPhoto = _coordinateTransformService.toDatabaseStandard(
        CoordinatePoint(
          lat: photoLat,
          lng: photoLng,
          referenceSystem: photo.coordinateSystem,
        ),
      );
      final normalizedFootprint =
          _coordinateTransformService.toDatabaseStandard(
        CoordinatePoint(
          lat: footprint.lat,
          lng: footprint.lng,
          referenceSystem: footprint.coordinateSystem,
        ),
      );
      return _coordinateCacheKey(normalizedPhoto.lat, normalizedPhoto.lng) ==
          _coordinateCacheKey(
            normalizedFootprint.lat,
            normalizedFootprint.lng,
          );
    } on ArgumentError {
      return false;
    } on UnsupportedError {
      return false;
    }
  }

  String _coordinateCacheKey(double lat, double lng) {
    return '${lat.toStringAsFixed(cacheCoordinatePrecision)},'
        '${lng.toStringAsFixed(cacheCoordinatePrecision)}';
  }

  String? _preferExisting(String? existing, String? incoming) {
    return _clean(existing) ?? _clean(incoming);
  }

  String? _clean(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }

  String _approximateMessage(String? nearbyCity, double? distanceKm) {
    final city = _clean(nearbyCity);
    if (city == null) {
      return 'GPS 有效，但该坐标没有明确行政区；地图点仍使用原始位置';
    }
    final distance = distanceKm;
    if (distance == null || !distance.isFinite || distance < 0) {
      return '近似地区 · 靠近$city；地图点仍使用原始 GPS';
    }
    final proximity = const NearbyLocationPolicy().displayLabel(city, distance);
    return '近似地区 · $proximity · 距离约 ${distance.round()} 公里；地图点仍使用原始 GPS';
  }

  void _report(
    FootprintGeocodingProgressCallback? callback, {
    required int index,
    required int total,
    required int success,
    required int failed,
    required int skipped,
    required int cacheHits,
    required int retries,
    int approximate = 0,
    required String footprintId,
    bool fromCache = false,
  }) {
    callback?.call(
      FootprintGeocodingProgress(
        current: index + 1,
        total: total,
        success: success,
        failed: failed,
        skipped: skipped,
        cacheHits: cacheHits,
        retries: retries,
        approximate: approximate,
        footprintId: footprintId,
        fromCache: fromCache,
      ),
    );
  }
}

FootprintLocationDiagnosticCategory _diagnosticCategoryForFailure(
  GeocodingFailureKind kind,
) {
  return switch (kind) {
    GeocodingFailureKind.invalidCoordinates =>
      FootprintLocationDiagnosticCategory.invalidGps,
    GeocodingFailureKind.noResult =>
      FootprintLocationDiagnosticCategory.noResult,
    GeocodingFailureKind.network =>
      FootprintLocationDiagnosticCategory.networkUnavailable,
    GeocodingFailureKind.timeout => FootprintLocationDiagnosticCategory.timeout,
    GeocodingFailureKind.rateLimited =>
      FootprintLocationDiagnosticCategory.rateLimited,
    GeocodingFailureKind.serviceUnavailable ||
    GeocodingFailureKind.unsupported =>
      FootprintLocationDiagnosticCategory.serviceUnavailable,
    GeocodingFailureKind.permissionDenied =>
      FootprintLocationDiagnosticCategory.permissionDenied,
    GeocodingFailureKind.networkPermissionMissing =>
      FootprintLocationDiagnosticCategory.networkPermissionMissing,
    GeocodingFailureKind.cancelled =>
      FootprintLocationDiagnosticCategory.requestCancelled,
    GeocodingFailureKind.unknown =>
      FootprintLocationDiagnosticCategory.unknownFailure,
    GeocodingFailureKind.coordinateSystem =>
      FootprintLocationDiagnosticCategory.coordinateSystemIssue,
  };
}

String _safeRuntimeType(Object error) {
  final type = error.runtimeType.toString().replaceAll(
        RegExp(r'[^A-Za-z0-9_<>?, ]'),
        '',
      );
  return 'runtimeType=${type.isEmpty ? 'Unknown' : type}';
}
