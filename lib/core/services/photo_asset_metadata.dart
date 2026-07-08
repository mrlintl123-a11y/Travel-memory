class PhotoAssetMetadata {
  const PhotoAssetMetadata({
    this.lat,
    this.lng,
    this.takenAt,
    this.width,
    this.height,
  });

  final double? lat;
  final double? lng;
  final DateTime? takenAt;
  final int? width;
  final int? height;

  bool get hasGps => lat != null && lng != null;
}
