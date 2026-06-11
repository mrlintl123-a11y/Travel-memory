/// 足迹类型
enum FootprintType {
  /// 景点
  attraction,

  /// 餐厅
  restaurant,

  /// 酒店
  hotel,

  /// 交通
  transport,

  /// 其他
  other,
}

/// 地图上的一个足迹点
class Footprint {
  Footprint({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.address,
    this.city,
    this.country,
    this.type = FootprintType.attraction,
    this.note,
    this.photoIds = const [],
    this.rating,
    this.visitedAt,
    this.tripId,
    this.createdAt,
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? address;
  final String? city;
  final String? country;
  final FootprintType type;
  final String? note;
  final List<String> photoIds;
  final double? rating;
  final DateTime? visitedAt;
  final String? tripId;
  final DateTime? createdAt;

  Footprint copyWith({
    String? name,
    double? lat,
    double? lng,
    String? address,
    String? city,
    String? country,
    FootprintType? type,
    String? note,
    List<String>? photoIds,
    double? rating,
    DateTime? visitedAt,
    String? tripId,
  }) {
    return Footprint(
      id: id,
      name: name ?? this.name,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      address: address ?? this.address,
      city: city ?? this.city,
      country: country ?? this.country,
      type: type ?? this.type,
      note: note ?? this.note,
      photoIds: photoIds ?? this.photoIds,
      rating: rating ?? this.rating,
      visitedAt: visitedAt ?? this.visitedAt,
      tripId: tripId ?? this.tripId,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'address': address,
        'city': city,
        'country': country,
        'type': type.name,
        'note': note,
        'photoIds': photoIds,
        'rating': rating,
        'visitedAt': visitedAt?.toIso8601String(),
        'tripId': tripId,
        'createdAt': createdAt?.toIso8601String(),
      };

  factory Footprint.fromJson(Map<String, dynamic> json) => Footprint(
        id: json['id'] as String,
        name: json['name'] as String,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        address: json['address'] as String?,
        city: json['city'] as String?,
        country: json['country'] as String?,
        type: FootprintType.values.firstWhere(
          (e) => e.name == json['type'],
          orElse: () => FootprintType.other,
        ),
        note: json['note'] as String?,
        photoIds: List<String>.from(json['photoIds'] as List? ?? []),
        rating: (json['rating'] as num?)?.toDouble(),
        visitedAt: json['visitedAt'] != null
            ? DateTime.parse(json['visitedAt'] as String)
            : null,
        tripId: json['tripId'] as String?,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String)
            : null,
      );
}
