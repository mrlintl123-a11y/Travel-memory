import '../../data/models/flexible_time.dart';
import '../../data/models/footprint.dart';

bool hasValidFootprintLocation(Footprint footprint) {
  return footprint.lat >= -90 &&
      footprint.lat <= 90 &&
      footprint.lng >= -180 &&
      footprint.lng <= 180 &&
      !(footprint.lat == 0 && footprint.lng == 0);
}

List<Footprint> mapMarkerFootprints(Iterable<Footprint> footprints) {
  return footprints.where(hasValidFootprintLocation).toList();
}

List<Footprint> mapRouteFootprints(Iterable<Footprint> footprints) {
  final route = footprints
      .where(hasValidFootprintLocation)
      .where((item) => item.visitTime.isRouteOrderable)
      .toList();
  route.sort((a, b) {
    final comparison = FlexibleTime.compare(a.visitTime, b.visitTime);
    return comparison != 0 ? comparison : a.id.compareTo(b.id);
  });
  return route;
}
