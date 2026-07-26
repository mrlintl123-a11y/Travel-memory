class BackupPreview {
  const BackupPreview({
    required this.tripCount,
    required this.footprintCount,
    required this.photoCount,
    required this.guideCount,
    required this.privatePhotoCount,
    required this.privatePhotoSizeBytes,
    required this.dataSchemaVersion,
    required this.externalPhotoCount,
  });

  final int tripCount;
  final int footprintCount;
  final int photoCount;
  final int guideCount;
  final int privatePhotoCount;
  final int privatePhotoSizeBytes;
  final int dataSchemaVersion;
  final int externalPhotoCount;
}
