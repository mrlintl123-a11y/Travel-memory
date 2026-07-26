import 'database_service.dart';
import '../../data/models/footprint.dart';
import '../../data/models/photo.dart';
import '../../data/repositories/footprint_repository.dart';
import '../../data/repositories/photo_repository.dart';

enum LinkedPhotoUpdateMode { photoOnly, syncFootprints, cancel }

bool canGenerateFootprintFromPhoto(Photo photo) => photo.hasGps;

List<Footprint> linkedFootprintsForPhoto(
  Photo photo,
  Iterable<Footprint> footprints,
) {
  return footprints.where((footprint) {
    return footprint.id == photo.footprintId ||
        footprint.photoIds.contains(photo.id);
  }).toList();
}

class PhotoMetadataManagementService {
  const PhotoMetadataManagementService({DatabaseService? databaseService})
      : _databaseService = databaseService;

  final DatabaseService? _databaseService;

  DatabaseService get _db => _databaseService ?? DatabaseService.instance;

  Future<void> saveMetadata({
    required Photo editedPhoto,
    required List<Footprint> linkedFootprints,
    required LinkedPhotoUpdateMode mode,
    required PhotoRepository photoRepository,
    required FootprintRepository footprintRepository,
  }) async {
    if (mode == LinkedPhotoUpdateMode.cancel) return;
    if (mode == LinkedPhotoUpdateMode.syncFootprints && !editedPhoto.hasGps) {
      throw ArgumentError('A linked footprint requires valid coordinates.');
    }

    await _db.runCompositeBusinessWrite(() async {
      await photoRepository.update(editedPhoto);
      if (mode != LinkedPhotoUpdateMode.syncFootprints) return;

      for (final footprint in linkedFootprints) {
        await footprintRepository.update(
          footprint.withPhotoMetadata(
            lat: editedPhoto.lat!,
            lng: editedPhoto.lng!,
            locationName: editedPhoto.locationName ?? editedPhoto.note,
            locationAddress: editedPhoto.locationAddress,
            city: editedPhoto.locationCity,
            region: editedPhoto.locationRegion,
            country: editedPhoto.locationCountry,
            countryCode: editedPhoto.locationCountryCode,
            administrativeArea: editedPhoto.locationAdministrativeArea,
            subAdministrativeArea: editedPhoto.locationSubAdministrativeArea,
            district: editedPhoto.locationDistrict,
            nearbyCityName: editedPhoto.nearbyCityName,
            nearbyCityDistanceKm: editedPhoto.nearbyCityDistanceKm,
            locationSource: editedPhoto.locationSource,
            geocodingStatus: editedPhoto.geocodingStatus,
            geocodedAt: editedPhoto.geocodedAt,
            geocodingProvider: editedPhoto.geocodingProvider,
            coordinateSystem: editedPhoto.coordinateSystem,
            visitTime: editedPhoto.captureTime,
          ),
        );
      }
    });
  }

  Future<Footprint> generateFootprint({
    required Photo photo,
    required PhotoRepository photoRepository,
    required FootprintRepository footprintRepository,
  }) async {
    if (!canGenerateFootprintFromPhoto(photo)) {
      throw ArgumentError('A photo footprint requires valid coordinates.');
    }
    final name = photo.locationName?.trim().isNotEmpty == true
        ? photo.locationName!.trim()
        : photo.note?.trim().isNotEmpty == true
            ? photo.note!.trim()
            : '照片足迹';
    final time = photo.captureTime;
    return _db.runCompositeBusinessWrite(() async {
      await photoRepository.update(photo);
      return footprintRepository.create(
        Footprint(
          id: '',
          name: name,
          lat: photo.lat!,
          lng: photo.lng!,
          address: photo.locationAddress,
          placeName: photo.locationName,
          city: photo.locationCity,
          region: photo.locationRegion,
          country: photo.locationCountry,
          countryCode: photo.locationCountryCode,
          administrativeArea: photo.locationAdministrativeArea,
          subAdministrativeArea: photo.locationSubAdministrativeArea,
          district: photo.locationDistrict,
          nearbyCityName: photo.nearbyCityName,
          nearbyCityDistanceKm: photo.nearbyCityDistanceKm,
          locationSource: photo.locationSource,
          geocodingStatus: photo.geocodingStatus,
          geocodedAt: photo.geocodedAt,
          geocodingProvider: photo.geocodingProvider,
          coordinateSystem: photo.coordinateSystem,
          type: FootprintType.attraction,
          note: '由旅行照片生成',
          photoIds: [photo.id],
          visitedAt: time.exact,
          timePrecision: time.precision,
          visitedYear: time.year,
          visitedMonth: time.month,
          visitedDay: time.day,
        ),
      );
    });
  }
}
