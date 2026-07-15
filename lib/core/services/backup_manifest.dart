class BackupManifest {
  const BackupManifest({
    required this.backupFormatVersion,
    required this.dataSchemaVersion,
    required this.appVersion,
    required this.createdAt,
    required this.tripCount,
    required this.footprintCount,
    required this.photoCount,
    required this.checksum,
  });

  static const String fileName = 'manifest.json';

  final int backupFormatVersion;
  final int dataSchemaVersion;
  final String appVersion;
  final DateTime createdAt;
  final int tripCount;
  final int footprintCount;
  final int photoCount;
  final String checksum;

  BackupManifest copyWithChecksum(String value) => BackupManifest(
        backupFormatVersion: backupFormatVersion,
        dataSchemaVersion: dataSchemaVersion,
        appVersion: appVersion,
        createdAt: createdAt,
        tripCount: tripCount,
        footprintCount: footprintCount,
        photoCount: photoCount,
        checksum: value,
      );

  Map<String, dynamic> toJson({bool includeChecksum = true}) => {
        'backupFormatVersion': backupFormatVersion,
        'dataSchemaVersion': dataSchemaVersion,
        'appVersion': appVersion,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'tripCount': tripCount,
        'footprintCount': footprintCount,
        'photoCount': photoCount,
        if (includeChecksum) 'checksum': checksum,
      };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    return BackupManifest(
      backupFormatVersion: _requiredInt(json, 'backupFormatVersion'),
      dataSchemaVersion: _requiredInt(json, 'dataSchemaVersion'),
      appVersion: _requiredString(json, 'appVersion'),
      createdAt: DateTime.parse(_requiredString(json, 'createdAt')).toUtc(),
      tripCount: _requiredInt(json, 'tripCount'),
      footprintCount: _requiredInt(json, 'footprintCount'),
      photoCount: _requiredInt(json, 'photoCount'),
      checksum: _requiredString(json, 'checksum'),
    );
  }

  static int _requiredInt(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! int) {
      throw FormatException('Manifest field $key must be an integer.');
    }
    return value;
  }

  static String _requiredString(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Manifest field $key must be a non-empty string.');
    }
    return value;
  }
}
