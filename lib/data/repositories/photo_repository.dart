import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../../core/services/imported_photo_storage_service.dart';
import '../models/footprint.dart';
import '../models/photo.dart';
import 'relationship_mutation_store.dart';

class PhotoDeletionImpact {
  const PhotoDeletionImpact({
    required this.footprintIds,
    required this.tripIds,
  });

  final Set<String> footprintIds;
  final Set<String> tripIds;
}

class PhotoQuarantineCompensationException implements Exception {
  const PhotoQuarantineCompensationException(this.errors);

  final List<Object> errors;

  @override
  String toString() =>
      'PhotoQuarantineCompensationException: failed to restore quarantine: '
      '$errors';
}

class PhotoQuarantineCleanupException implements Exception {
  const PhotoQuarantineCleanupException({
    required this.errors,
    required this.residualPaths,
  });

  final List<Object> errors;
  final List<String> residualPaths;

  @override
  String toString() => 'PhotoQuarantineCleanupException: record deletion '
      'succeeded but managed quarantine cleanup failed: $errors; '
      'residual=$residualPaths';
}

/// 照片仓库
class PhotoRepository {
  PhotoRepository(
    this._db, {
    ImportedPhotoStorageService photoStorage =
        const ImportedPhotoStorageService(),
    RelationshipMutationHook? onRelationshipMutation,
  })  : _photoStorage = photoStorage,
        _relationships = RelationshipMutationStore(
          _db,
          onMutation: onRelationshipMutation,
        );
  final DatabaseService _db;
  final ImportedPhotoStorageService _photoStorage;
  final RelationshipMutationStore _relationships;
  static const _uuid = Uuid();

  List<Photo> getAll() {
    return _db.photos.values
        .map((e) => Photo.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Photo? getById(String id) {
    final raw = _db.photos.get(id);
    if (raw == null) return null;
    return Photo.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  List<Photo> getByFootprint(String footprintId) {
    return getAll().where((p) => p.footprintId == footprintId).toList();
  }

  /// 携带 GPS 信息的照片，用于导入时聚合打点
  List<Photo> getGpsPhotos() => getAll().where((p) => p.hasGps).toList();

  Future<Photo> create(Photo photo) async {
    return _db.runCompositeBusinessWrite(() async {
      final id = photo.id.isEmpty ? _uuid.v4() : photo.id;
      final newPhoto = Photo(
        id: id,
        path: photo.path,
        storageState: photo.storageState,
        lat: photo.lat,
        lng: photo.lng,
        takenAt: photo.takenAt,
        width: photo.width,
        height: photo.height,
        source: photo.source,
        footprintId: photo.footprintId,
        tripId: photo.tripId,
        note: photo.note,
        locationSource: photo.locationSource,
        assetId: photo.assetId,
        sourcePath: photo.sourcePath,
        originalFileName: photo.originalFileName,
        fileSize: photo.fileSize,
        sourceModifiedAt: photo.sourceModifiedAt,
        contentHash: photo.contentHash,
        importedAt: photo.importedAt,
        locationName: photo.locationName,
        locationCity: photo.locationCity,
        locationRegion: photo.locationRegion,
        locationCountry: photo.locationCountry,
        locationAddress: photo.locationAddress,
        locationCountryCode: photo.locationCountryCode,
        locationAdministrativeArea: photo.locationAdministrativeArea,
        locationSubAdministrativeArea: photo.locationSubAdministrativeArea,
        locationDistrict: photo.locationDistrict,
        nearbyCityName: photo.nearbyCityName,
        nearbyCityDistanceKm: photo.nearbyCityDistanceKm,
        geocodingStatus: photo.geocodingStatus,
        geocodedAt: photo.geocodedAt,
        geocodingProvider: photo.geocodingProvider,
        coordinateSystem: photo.coordinateSystem,
        timePrecision: photo.timePrecision,
        takenYear: photo.takenYear,
        takenMonth: photo.takenMonth,
        takenDay: photo.takenDay,
      );
      return _relationships.putPhoto(newPhoto);
    });
  }

  Future<void> update(Photo photo) async {
    await _db.runCompositeBusinessWrite(
      () => _relationships.putPhoto(photo),
    );
  }

  Future<Photo> moveToFootprint(String photoId, String? footprintId) {
    return _db.runCompositeBusinessWrite(
      () => _relationships.movePhoto(photoId, footprintId),
    );
  }

  /// 导入前按稳定标识查找已存在记录。不同路径但内容一致时仍会命中。
  Photo? findDuplicate({
    String? assetId,
    String? contentHash,
    String? sourcePath,
    int? fileSize,
    DateTime? sourceModifiedAt,
    DateTime? takenAt,
    int? width,
    int? height,
  }) {
    final normalizedHash = _normalized(contentHash);
    final normalizedAssetId = _normalized(assetId);
    final normalizedSourcePath = _normalized(sourcePath);
    for (final photo in getAll()) {
      if (normalizedAssetId != null &&
          normalizedAssetId == _normalized(photo.assetId)) {
        return photo;
      }

      if (normalizedHash != null) {
        final storedHash = _normalized(photo.contentHash);
        if (storedHash != null && normalizedHash == storedHash) {
          return photo;
        }
        // The private-copy file name embeds a SHA-256 prefix. Only use that
        // stable identity when the legacy record does not already carry a
        // conflicting full hash.
        if (storedHash == null &&
            _pathHashPrefix(photo.path) == _hashPrefix(normalizedHash)) {
          return photo;
        }
      }

      if (normalizedSourcePath != null &&
          // A real content mismatch always wins over weaker source metadata.
          (normalizedHash == null || _normalized(photo.contentHash) == null) &&
          normalizedSourcePath == _normalized(photo.sourcePath) &&
          fileSize != null &&
          fileSize == photo.fileSize &&
          sourceModifiedAt != null &&
          sourceModifiedAt == photo.sourceModifiedAt) {
        return photo;
      }

      // Capture time, size and dimensions are intentionally not used for
      // automatic import skipping. Different cameras can produce distinct
      // images with identical metadata; those are only suspected duplicates
      // in PhotoDuplicateService and always require user confirmation.
    }
    return null;
  }

  PhotoDeletionImpact deletionImpactFor(Iterable<String> ids) {
    final deletingIds = ids.toSet();
    final footprintIds = <String>{};
    final tripIds = <String>{};
    for (final photo in getAll().where(
      (item) => deletingIds.contains(item.id),
    )) {
      if (photo.footprintId != null) footprintIds.add(photo.footprintId!);
      if (photo.tripId != null) tripIds.add(photo.tripId!);
    }
    for (final raw in _db.footprints.values) {
      final footprint = Footprint.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      if (!footprint.photoIds.any(deletingIds.contains)) continue;
      footprintIds.add(footprint.id);
      if (footprint.tripId != null) tripIds.add(footprint.tripId!);
    }
    return PhotoDeletionImpact(
      footprintIds: footprintIds,
      tripIds: tripIds,
    );
  }

  Future<void> delete(String id) async {
    await _deleteRecords({id});
  }

  Future<void> deleteMany(Iterable<String> ids) async {
    await _deleteRecords(ids.toSet());
  }

  Future<void> _deleteRecords(Set<String> ids) async {
    final quarantined = <QuarantinedPhotoCopy>[];
    final operationId = _uuid.v4();
    await _db.runCompositeBusinessWrite(
      () async {
        final deleting = [
          for (final id in ids)
            if (getById(id) case final photo?) photo,
        ];
        final remainingPaths = getAll()
            .where((photo) => !ids.contains(photo.id))
            .map((photo) => photo.path)
            .toList();
        final handledIdentities = <String>{};
        for (final photo in deleting) {
          final identityKey =
              await _photoStorage.canonicalIdentityKey(photo.path);
          if (identityKey == null || !handledIdentities.add(identityKey)) {
            continue;
          }
          final item = await _photoStorage.quarantineIfLastReference(
            photo.path,
            remainingReferencedPaths: remainingPaths,
            operationId: operationId,
          );
          if (item != null) quarantined.add(item);
        }
        for (final id in ids) {
          await _relationships.deletePhotoRecord(id);
        }
      },
      beforeHiveCompensation: () async {
        final errors = <Object>[];
        for (final item in quarantined.reversed) {
          try {
            await _photoStorage.restoreQuarantinedCopy(item);
          } catch (error) {
            errors.add(error);
          }
        }
        if (errors.isNotEmpty) {
          throw PhotoQuarantineCompensationException(
            List.unmodifiable(errors),
          );
        }
      },
    );

    final cleanupErrors = <Object>[];
    final residualPaths = <String>[];
    for (final item in quarantined) {
      try {
        await _photoStorage.discardQuarantinedCopy(item);
      } catch (error) {
        cleanupErrors.add(error);
        residualPaths.add(item.quarantinePath);
      }
    }
    if (cleanupErrors.isNotEmpty) {
      throw PhotoQuarantineCleanupException(
        errors: List.unmodifiable(cleanupErrors),
        residualPaths: List.unmodifiable(residualPaths),
      );
    }
  }

  String? _normalized(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  String? _hashPrefix(String hash) {
    if (hash.length < 20) return null;
    return hash.substring(0, 20).toLowerCase();
  }

  String? _pathHashPrefix(String path) {
    final match = RegExp(r'-([0-9a-fA-F]{20})(?:\.[^.]+)?$').firstMatch(path);
    return match?.group(1)?.toLowerCase();
  }
}
