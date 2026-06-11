import 'trip_memory_palette.dart';

/// 行程状态
enum TripStatus {
  /// 计划中
  planning,

  /// 进行中
  ongoing,

  /// 已完成
  finished,
}

/// 一次旅行行程
class Trip {
  Trip({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    this.cover,
    this.description,
    this.status = TripStatus.planning,
    this.destinations = const [],
    this.footprintIds = const [],
    this.guideId,
    this.budget,
    this.currency = 'CNY',
    this.memoryPalette = TripMemoryPalette.defaultPalette,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final DateTime startDate;
  final DateTime endDate;
  final String? cover;
  final String? description;
  final TripStatus status;
  final List<String> destinations;
  final List<String> footprintIds;
  final String? guideId;
  final double? budget;
  final String currency;
  final TripMemoryPalette memoryPalette;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// 行程天数
  int get days => endDate.difference(startDate).inDays + 1;

  Trip copyWith({
    String? title,
    DateTime? startDate,
    DateTime? endDate,
    String? cover,
    String? description,
    TripStatus? status,
    List<String>? destinations,
    List<String>? footprintIds,
    String? guideId,
    double? budget,
    String? currency,
    TripMemoryPalette? memoryPalette,
    DateTime? updatedAt,
  }) {
    return Trip(
      id: id,
      title: title ?? this.title,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      cover: cover ?? this.cover,
      description: description ?? this.description,
      status: status ?? this.status,
      destinations: destinations ?? this.destinations,
      footprintIds: footprintIds ?? this.footprintIds,
      guideId: guideId ?? this.guideId,
      budget: budget ?? this.budget,
      currency: currency ?? this.currency,
      memoryPalette: memoryPalette ?? this.memoryPalette,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'startDate': startDate.toIso8601String(),
        'endDate': endDate.toIso8601String(),
        'cover': cover,
        'description': description,
        'status': status.name,
        'destinations': destinations,
        'footprintIds': footprintIds,
        'guideId': guideId,
        'budget': budget,
        'currency': currency,
        'memoryPalette': memoryPalette.toJson(),
        'createdAt': createdAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory Trip.fromJson(Map<String, dynamic> json) => Trip(
        id: json['id'] as String,
        title: json['title'] as String,
        startDate: DateTime.parse(json['startDate'] as String),
        endDate: DateTime.parse(json['endDate'] as String),
        cover: json['cover'] as String?,
        description: json['description'] as String?,
        status: TripStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => TripStatus.planning,
        ),
        destinations: List<String>.from(json['destinations'] as List? ?? []),
        footprintIds: List<String>.from(json['footprintIds'] as List? ?? []),
        guideId: json['guideId'] as String?,
        budget: (json['budget'] as num?)?.toDouble(),
        currency: json['currency'] as String? ?? 'CNY',
        memoryPalette: TripMemoryPalette.fromJson(
          json['memoryPalette'] is Map
              ? Map<String, dynamic>.from(json['memoryPalette'] as Map)
              : null,
        ),
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String)
            : null,
        updatedAt: json['updatedAt'] != null
            ? DateTime.parse(json['updatedAt'] as String)
            : null,
      );
}
