/// 照片来源
enum PhotoSource {
  /// 系统相册导入
  gallery,

  /// 应用内拍摄
  camera,

  /// 网络
  network,

  /// 本地文件选择器导入
  localFile,

  /// 本地文件夹批量导入
  localFolder,
}

/// 一张照片
class Photo {
  Photo({
    required this.id,
    required this.path,
    this.lat,
    this.lng,
    this.takenAt,
    this.width,
    this.height,
    this.source = PhotoSource.gallery,
    this.footprintId,
    this.tripId,
    this.note,
  });

  final String id;
  final String path;
  final double? lat;
  final double? lng;
  final DateTime? takenAt;
  final int? width;
  final int? height;
  final PhotoSource source;
  final String? footprintId;
  final String? tripId;
  final String? note;

  bool get hasGps => lat != null && lng != null;

  Photo copyWith({
    String? path,
    double? lat,
    double? lng,
    DateTime? takenAt,
    int? width,
    int? height,
    PhotoSource? source,
    String? footprintId,
    String? tripId,
    String? note,
  }) {
    return Photo(
      id: id,
      path: path ?? this.path,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      takenAt: takenAt ?? this.takenAt,
      width: width ?? this.width,
      height: height ?? this.height,
      source: source ?? this.source,
      footprintId: footprintId ?? this.footprintId,
      tripId: tripId ?? this.tripId,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'lat': lat,
        'lng': lng,
        'takenAt': takenAt?.toIso8601String(),
        'width': width,
        'height': height,
        'source': source.name,
        'footprintId': footprintId,
        'tripId': tripId,
        'note': note,
      };

  factory Photo.fromJson(Map<String, dynamic> json) => Photo(
        id: json['id'] as String,
        path: json['path'] as String,
        lat: (json['lat'] as num?)?.toDouble(),
        lng: (json['lng'] as num?)?.toDouble(),
        takenAt: json['takenAt'] != null
            ? DateTime.parse(json['takenAt'] as String)
            : null,
        width: json['width'] as int?,
        height: json['height'] as int?,
        source: PhotoSource.values.firstWhere(
          (e) => e.name == json['source'],
          orElse: () => PhotoSource.gallery,
        ),
        footprintId: json['footprintId'] as String?,
        tripId: json['tripId'] as String?,
        note: json['note'] as String?,
      );
}
