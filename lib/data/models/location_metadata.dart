/// Coordinate reference system used by stored or service-provided locations.
///
/// Travel Mate persists legacy and newly imported coordinates as WGS84. A map
/// or geocoding adapter that uses another reference system must convert only at
/// its service boundary and record the reference system of its result.
enum CoordinateReferenceSystem {
  wgs84,
  gcj02,
}

/// Lifecycle state for structured place information derived from coordinates.
enum GeocodingStatus {
  notRequested,
  pending,
  success,

  /// A valid GPS coordinate was classified by a nearby administrative place.
  ///
  /// The stored coordinate remains the original capture coordinate. Callers
  /// must use the separate nearby-city metadata for display and must not treat
  /// the city's coordinate as the photo or footprint location.
  approximate,
  failed,
  unavailable,
}

CoordinateReferenceSystem coordinateReferenceSystemFromJson(Object? value) {
  if (value is String) {
    for (final system in CoordinateReferenceSystem.values) {
      if (system.name == value) return system;
    }
  }
  return CoordinateReferenceSystem.wgs84;
}

GeocodingStatus geocodingStatusFromJson(Object? value) {
  if (value is String) {
    for (final status in GeocodingStatus.values) {
      if (status.name == value) return status;
    }
  }
  return GeocodingStatus.notRequested;
}
