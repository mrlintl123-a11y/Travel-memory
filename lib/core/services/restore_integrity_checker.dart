import 'package:hive/hive.dart';

import '../constants/storage_keys.dart';
import 'backup_reader.dart';

class RestoreIntegrityException implements Exception {
  const RestoreIntegrityException(this.message);

  final String message;

  @override
  String toString() => 'RestoreIntegrityException: $message';
}

/// Validates record identity and every persisted relationship in both
/// directions. It can run on the staged payload and on freshly-read Hive data.
class RestoreIntegrityChecker {
  const RestoreIntegrityChecker();

  void validatePayload(Map<String, List<BackupEntry>> entries) {
    _validate(entries);
  }

  void validateHive(
    Map<String, Box<dynamic>> boxes, {
    required Map<String, List<BackupEntry>> expectedEntries,
  }) {
    final actual = <String, List<BackupEntry>>{};
    for (final name in _checkedBoxNames) {
      final box = boxes[name];
      if (box == null) {
        throw RestoreIntegrityException('Hive box is unavailable: $name');
      }
      actual[name] = [
        for (final key in box.keys) BackupEntry(key: key, value: box.get(key)),
      ];
    }

    _validate(actual);
    for (final name in _checkedBoxNames) {
      final expectedKeys =
          expectedEntries[name]!.map((entry) => entry.key).toSet();
      final actualKeys = actual[name]!.map((entry) => entry.key).toSet();
      if (name == StorageKeys.boxMetadata) {
        if (!actualKeys.containsAll(expectedKeys)) {
          throw const RestoreIntegrityException(
            'Restored metadata is missing payload keys.',
          );
        }
      } else if (actualKeys.length != expectedKeys.length ||
          !actualKeys.containsAll(expectedKeys)) {
        throw RestoreIntegrityException(
          '$name keys differ from the staged restore payload.',
        );
      }
    }
  }

  void _validate(Map<String, List<BackupEntry>> entries) {
    for (final name in _checkedBoxNames) {
      if (!entries.containsKey(name)) {
        throw RestoreIntegrityException('Restore payload is missing $name.');
      }
    }

    final trips = _records(entries[StorageKeys.boxTrips]!, 'Trip');
    final footprints = _records(
      entries[StorageKeys.boxFootprints]!,
      'Footprint',
    );
    final photos = _records(entries[StorageKeys.boxPhotos]!, 'Photo');
    final guides = _records(entries[StorageKeys.boxGuides]!, 'Guide');

    for (final trip in trips.values) {
      final tripId = trip['id']! as String;
      for (final footprintId in _referenceList(
        trip['footprintIds'],
        'Trip($tripId).footprintIds',
      )) {
        final footprint = footprints[footprintId];
        if (footprint == null) {
          throw RestoreIntegrityException(
            'Trip($tripId) references missing Footprint($footprintId).',
          );
        }
        if (footprint['tripId'] != tripId) {
          throw RestoreIntegrityException(
            'Trip($tripId) and Footprint($footprintId) are not bidirectional.',
          );
        }
      }
      _requireOptionalTarget(
        trip['guideId'],
        guides,
        'Trip($tripId).guideId',
      );
    }

    for (final footprint in footprints.values) {
      final footprintId = footprint['id']! as String;
      final tripId = _optionalReference(
        footprint['tripId'],
        'Footprint($footprintId).tripId',
      );
      if (tripId != null) {
        final trip = trips[tripId];
        if (trip == null ||
            !_referenceList(
              trip['footprintIds'],
              'Trip($tripId).footprintIds',
            ).contains(footprintId)) {
          throw RestoreIntegrityException(
            'Footprint($footprintId) and Trip($tripId) are not bidirectional.',
          );
        }
      }

      for (final photoId in _referenceList(
        footprint['photoIds'],
        'Footprint($footprintId).photoIds',
      )) {
        final photo = photos[photoId];
        if (photo == null) {
          throw RestoreIntegrityException(
            'Footprint($footprintId) references missing Photo($photoId).',
          );
        }
        if (photo['footprintId'] != footprintId) {
          throw RestoreIntegrityException(
            'Footprint($footprintId) and Photo($photoId) are not bidirectional.',
          );
        }
      }
    }

    for (final photo in photos.values) {
      final photoId = photo['id']! as String;
      final tripId = _optionalReference(
        photo['tripId'],
        'Photo($photoId).tripId',
      );
      final footprintId = _optionalReference(
        photo['footprintId'],
        'Photo($photoId).footprintId',
      );
      if (tripId != null && !trips.containsKey(tripId)) {
        throw RestoreIntegrityException(
          'Photo($photoId) references missing Trip($tripId).',
        );
      }
      if (footprintId != null) {
        final footprint = footprints[footprintId];
        if (footprint == null) {
          throw RestoreIntegrityException(
            'Photo($photoId) references missing Footprint($footprintId).',
          );
        }
        if (!_referenceList(
          footprint['photoIds'],
          'Footprint($footprintId).photoIds',
        ).contains(photoId)) {
          throw RestoreIntegrityException(
            'Photo($photoId) and Footprint($footprintId) are not bidirectional.',
          );
        }
        if (footprint['tripId'] != tripId) {
          throw RestoreIntegrityException(
            'Photo($photoId).tripId does not match its Footprint trip.',
          );
        }
      }
    }
  }

  Map<String, Map<Object?, Object?>> _records(
    List<BackupEntry> entries,
    String label,
  ) {
    final result = <String, Map<Object?, Object?>>{};
    for (final entry in entries) {
      if (entry.value is! Map) {
        throw RestoreIntegrityException('$label record is not an object.');
      }
      final record = Map<Object?, Object?>.from(entry.value! as Map);
      final id = record['id'];
      if (id is! String || id.trim().isEmpty) {
        throw RestoreIntegrityException('$label has an invalid id.');
      }
      if (entry.key != id) {
        throw RestoreIntegrityException(
          '$label Hive key ${entry.key} does not equal id $id.',
        );
      }
      if (result.containsKey(id)) {
        throw RestoreIntegrityException('$label id is duplicated: $id.');
      }
      result[id] = record;
    }
    return result;
  }

  List<String> _referenceList(Object? value, String label) {
    if (value == null) return const [];
    if (value is! List || value.any((item) => item is! String)) {
      throw RestoreIntegrityException('$label must contain string ids.');
    }
    final result = value.cast<String>();
    if (result.toSet().length != result.length) {
      throw RestoreIntegrityException('$label contains duplicate ids.');
    }
    return result;
  }

  String? _optionalReference(Object? value, String label) {
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty) {
      throw RestoreIntegrityException('$label must be a non-empty string.');
    }
    return value;
  }

  void _requireOptionalTarget(
    Object? value,
    Map<String, Map<Object?, Object?>> targets,
    String label,
  ) {
    final id = _optionalReference(value, label);
    if (id != null && !targets.containsKey(id)) {
      throw RestoreIntegrityException('$label references missing id $id.');
    }
  }

  static const List<String> _checkedBoxNames = [
    StorageKeys.boxTrips,
    StorageKeys.boxFootprints,
    StorageKeys.boxPhotos,
    StorageKeys.boxGuides,
    StorageKeys.boxSettings,
    StorageKeys.boxMetadata,
  ];
}
