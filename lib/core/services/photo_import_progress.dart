enum PhotoImportStage {
  readingPhotos,
  downloadingICloud,
  parsingExif,
  checkingDuplicate,
  copyingPrivateFile,
  savingPhoto,
  preparingFootprints,
}

extension PhotoImportStageLabel on PhotoImportStage {
  String get label => switch (this) {
        PhotoImportStage.readingPhotos => '正在读取照片',
        PhotoImportStage.downloadingICloud => '正在下载 iCloud 原图',
        PhotoImportStage.parsingExif => '正在解析 EXIF',
        PhotoImportStage.checkingDuplicate => '正在检查重复照片',
        PhotoImportStage.copyingPrivateFile => '正在复制到 App 私有目录',
        PhotoImportStage.savingPhoto => '正在保存照片',
        PhotoImportStage.preparingFootprints => '正在准备生成足迹',
      };
}

class PhotoImportProgress {
  const PhotoImportProgress({
    required this.current,
    required this.total,
    required this.stage,
    this.fileName,
  });

  final int current;
  final int total;
  final PhotoImportStage stage;
  final String? fileName;

  double? get fraction {
    if (total <= 0) return null;
    return current.clamp(0, total) / total;
  }

  int get percentage => ((fraction ?? 0) * 100).round();
}

class PhotoImportFailure {
  const PhotoImportFailure({required this.fileName, required this.reason});

  final String fileName;
  final String reason;
}

class PhotoImportSummary {
  const PhotoImportSummary({
    required this.imported,
    required this.duplicates,
    required this.missingGps,
    required this.missingTakenAt,
    required this.failures,
  });

  final int imported;
  final int duplicates;
  final int missingGps;
  final int missingTakenAt;
  final List<PhotoImportFailure> failures;
}
