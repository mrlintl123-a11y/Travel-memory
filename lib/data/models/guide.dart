/// 一篇攻略
class Guide {
  Guide({
    required this.id,
    required this.title,
    required this.content,
    this.cover,
    this.tags = const [],
    this.destination,
    this.author,
    this.likeCount = 0,
    this.viewCount = 0,
    this.isPublic = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final String content;
  final String? cover;
  final List<String> tags;
  final String? destination;
  final String? author;
  final int likeCount;
  final int viewCount;
  final bool isPublic;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Guide copyWith({
    String? title,
    String? content,
    String? cover,
    List<String>? tags,
    String? destination,
    String? author,
    int? likeCount,
    int? viewCount,
    bool? isPublic,
    DateTime? updatedAt,
  }) {
    return Guide(
      id: id,
      title: title ?? this.title,
      content: content ?? this.content,
      cover: cover ?? this.cover,
      tags: tags ?? this.tags,
      destination: destination ?? this.destination,
      author: author ?? this.author,
      likeCount: likeCount ?? this.likeCount,
      viewCount: viewCount ?? this.viewCount,
      isPublic: isPublic ?? this.isPublic,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'cover': cover,
        'tags': tags,
        'destination': destination,
        'author': author,
        'likeCount': likeCount,
        'viewCount': viewCount,
        'isPublic': isPublic,
        'createdAt': createdAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory Guide.fromJson(Map<String, dynamic> json) => Guide(
        id: json['id'] as String,
        title: json['title'] as String,
        content: json['content'] as String,
        cover: json['cover'] as String?,
        tags: List<String>.from(json['tags'] as List? ?? []),
        destination: json['destination'] as String?,
        author: json['author'] as String?,
        likeCount: json['likeCount'] as int? ?? 0,
        viewCount: json['viewCount'] as int? ?? 0,
        isPublic: json['isPublic'] as bool? ?? false,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String)
            : null,
        updatedAt: json['updatedAt'] != null
            ? DateTime.parse(json['updatedAt'] as String)
            : null,
      );
}
