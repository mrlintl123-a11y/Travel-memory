import '../../data/models/footprint.dart';
import '../../data/models/photo.dart';

enum PhotoLibraryCategory {
  all,
  generated,
  ready,
  needsLocation,
  needsTime,
}

class PhotoStatusFacts {
  const PhotoStatusFacts({
    required this.generated,
    required this.ready,
    required this.needsLocation,
    required this.needsTime,
  });

  final bool generated;
  final bool ready;
  final bool needsLocation;
  final bool needsTime;

  bool matches(PhotoLibraryCategory category) => switch (category) {
        PhotoLibraryCategory.all => true,
        PhotoLibraryCategory.generated => generated,
        PhotoLibraryCategory.ready => ready,
        PhotoLibraryCategory.needsLocation => needsLocation,
        PhotoLibraryCategory.needsTime => needsTime,
      };
}

class PhotoLibraryStatusResolver {
  PhotoLibraryStatusResolver(List<Footprint> footprints)
      : _footprintIds = footprints.map((item) => item.id).toSet(),
        _linkedPhotoIds = footprints.expand((item) => item.photoIds).toSet();

  final Set<String> _footprintIds;
  final Set<String> _linkedPhotoIds;

  PhotoStatusFacts factsFor(Photo photo) {
    final footprintId = photo.footprintId;
    final generated = _linkedPhotoIds.contains(photo.id) ||
        (footprintId != null && _footprintIds.contains(footprintId));
    final needsLocation = !photo.hasGps;
    return PhotoStatusFacts(
      generated: generated,
      ready: photo.hasGps && !generated,
      needsLocation: needsLocation,
      needsTime: photo.captureTime.needsMoreDetail,
    );
  }

  int count(
    Iterable<Photo> photos,
    PhotoLibraryCategory category,
  ) {
    return photos.where((photo) => factsFor(photo).matches(category)).length;
  }
}
