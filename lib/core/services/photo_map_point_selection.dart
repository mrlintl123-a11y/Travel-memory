import '../../data/models/location_metadata.dart';
import '../../data/models/photo.dart';
import 'coordinate_transform_service.dart';
import 'reverse_geocoding_service.dart';

/// A user-confirmed WGS84 map point plus optional nearby address metadata.
///
/// The coordinate is always the point the user clicked. Reverse-geocoding
/// metadata can describe that point, but never replaces it with a city centre.
class PhotoMapPointSelection {
  const PhotoMapPointSelection({
    required this.lat,
    required this.lng,
    this.location,
    this.confirmedAt,
  });

  final double lat;
  final double lng;
  final ReverseGeocodingResult? location;
  final DateTime? confirmedAt;

  bool get isValid =>
      const CoordinateTransformService().isValidCoordinate(lat, lng);

  PhotoMapPointSelection copyWith({
    ReverseGeocodingResult? location,
    DateTime? confirmedAt,
  }) {
    return PhotoMapPointSelection(
      lat: lat,
      lng: lng,
      location: location ?? this.location,
      confirmedAt: confirmedAt ?? this.confirmedAt,
    );
  }

  /// Applies this point without changing the photo's real capture time.
  Photo applyTo(Photo photo) {
    if (!isValid) {
      throw ArgumentError.value((lat, lng), 'coordinate', 'Invalid map point');
    }
    final result = location;
    return photo.withEditedMetadata(
      lat: lat,
      lng: lng,
      locationSource: PhotoLocationSource.mapPoint,
      locationName: result?.placeName,
      locationCity: result?.city,
      locationRegion: result?.effectiveAdministrativeArea,
      locationCountry: result?.country,
      locationAddress: result?.address,
      locationCountryCode: result?.countryCode,
      locationAdministrativeArea: result?.administrativeArea,
      locationSubAdministrativeArea: result?.subAdministrativeArea,
      locationDistrict: result?.district,
      geocodingStatus: result == null
          ? GeocodingStatus.notRequested
          : result.isApproximate
              ? GeocodingStatus.approximate
              : GeocodingStatus.success,
      geocodedAt: result == null ? null : confirmedAt,
      geocodingProvider: result?.provider,
      coordinateSystem: CoordinateReferenceSystem.wgs84,
      replaceExtendedLocationMetadata: true,
      captureTime: photo.captureTime,
    );
  }
}
