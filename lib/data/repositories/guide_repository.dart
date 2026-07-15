import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../models/guide.dart';

/// 攻略仓库
class GuideRepository {
  GuideRepository(this._db);
  final DatabaseService _db;
  static const _uuid = Uuid();

  List<Guide> getAll() {
    return _db.guides.values
        .map((e) => Guide.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList()
      ..sort(
        (a, b) => (b.updatedAt ?? DateTime.now())
            .compareTo(a.updatedAt ?? DateTime.now()),
      );
  }

  Guide? getById(String id) {
    final raw = _db.guides.get(id);
    if (raw == null) return null;
    return Guide.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  Future<Guide> create(Guide guide) async {
    return _db.runBusinessWrite(() async {
      final id = guide.id.isEmpty ? _uuid.v4() : guide.id;
      final newGuide = Guide(
        id: id,
        title: guide.title,
        content: guide.content,
        cover: guide.cover,
        tags: guide.tags,
        destination: guide.destination,
        author: guide.author,
        likeCount: guide.likeCount,
        viewCount: guide.viewCount,
        isPublic: guide.isPublic,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await _db.guides.put(id, newGuide.toJson());
      return newGuide;
    });
  }

  Future<void> update(Guide guide) async {
    await _db.runBusinessWrite(
      () => _db.guides.put(guide.id, guide.toJson()),
    );
  }

  Future<void> delete(String id) async {
    await _db.runBusinessWrite(() => _db.guides.delete(id));
  }
}
