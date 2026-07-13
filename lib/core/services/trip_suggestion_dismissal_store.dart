import 'package:hive/hive.dart';

/// Persists only stable suggestion fingerprints in the existing settings box.
/// No footprint, photo, EXIF or trip content is duplicated here.
class TripSuggestionDismissalStore {
  TripSuggestionDismissalStore(this._settings);

  static const storageKey = 'ignored_trip_suggestion_ids_v1';
  static const _maximumEntries = 500;

  final Box<dynamic> _settings;

  Set<String> get ignoredIds => _readIds().toSet();

  List<String> _readIds() {
    final raw = _settings.get(storageKey);
    if (raw is! Iterable) return <String>[];
    final result = <String>[];
    final seen = <String>{};
    for (final value in raw) {
      if (value is! String) continue;
      final normalized = value.trim();
      if (normalized.isNotEmpty && seen.add(normalized)) {
        result.add(normalized);
      }
    }
    return result;
  }

  bool isIgnored(String suggestionId) => ignoredIds.contains(suggestionId);

  Future<void> ignore(String suggestionId) async {
    final normalized = suggestionId.trim();
    if (normalized.isEmpty) return;
    final values = _readIds()..remove(normalized);
    values.add(normalized);
    final bounded = values.length <= _maximumEntries
        ? values
        : values.sublist(values.length - _maximumEntries);
    await _settings.put(storageKey, bounded);
  }

  Future<void> restoreAll() => _settings.delete(storageKey);
}
