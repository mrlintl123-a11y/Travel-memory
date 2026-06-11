enum MapDisplayMode {
  onlineOpenMap,
  preview,
  onlineAmap,
  offlineOpenMap,
}

const Object _unsetOfflinePackName = Object();
const Object _unsetOfflinePackPath = Object();
const Object _unsetOfflinePackCheckedAt = Object();

enum OfflineMapPackFormat {
  mbtiles,
  pmtiles,
  tileArchive,
  unknown,
}

extension OfflineMapPackFormatText on OfflineMapPackFormat {
  String get label => switch (this) {
        OfflineMapPackFormat.mbtiles => 'MBTiles',
        OfflineMapPackFormat.pmtiles => 'PMTiles',
        OfflineMapPackFormat.tileArchive => '离线瓦片压缩包',
        OfflineMapPackFormat.unknown => '开放离线包',
      };

  static OfflineMapPackFormat fromFileName(String value) {
    final lower = value.toLowerCase().trim();
    if (lower.endsWith('.mbtiles')) return OfflineMapPackFormat.mbtiles;
    if (lower.endsWith('.pmtiles')) return OfflineMapPackFormat.pmtiles;
    if (lower.endsWith('.zip')) return OfflineMapPackFormat.tileArchive;
    return OfflineMapPackFormat.unknown;
  }
}

extension MapDisplayModeText on MapDisplayMode {
  String get label => switch (this) {
        MapDisplayMode.onlineOpenMap => '在线开放地图',
        MapDisplayMode.preview => '足迹预览地图',
        MapDisplayMode.onlineAmap => '在线高德地图',
        MapDisplayMode.offlineOpenMap => '开放离线底图',
      };

  String get description => switch (this) {
        MapDisplayMode.onlineOpenMap => '跨平台真实在线底图，当前用于 Web、桌面和高德接入前的移动端。',
        MapDisplayMode.preview => '不依赖外部地图服务，用本地画布展示足迹点和路线。',
        MapDisplayMode.onlineAmap => '后续用于国内移动端在线地图体验，需要配置高德 Key。',
        MapDisplayMode.offlineOpenMap => '使用开放地图离线包；未导入离线包时回退到预览地图。',
      };
}

class AdminSettings {
  const AdminSettings({
    this.adminAccount = '林彤亮',
    this.passcodeSalt,
    this.passcodeHash,
    this.mapMode = MapDisplayMode.onlineOpenMap,
    this.mapModeSchemaVersion = 1,
    this.curatedGuideFeedEnabled = true,
    this.offlinePackName,
    this.offlinePackPath,
    this.offlinePackFormat = OfflineMapPackFormat.unknown,
    this.offlinePackStatus = '未导入离线地图包',
    this.offlinePackCheckedAt,
    this.updatedAt,
  });

  final String adminAccount;
  final String? passcodeSalt;
  final String? passcodeHash;
  final MapDisplayMode mapMode;
  final int mapModeSchemaVersion;
  final bool curatedGuideFeedEnabled;
  final String? offlinePackName;
  final String? offlinePackPath;
  final OfflineMapPackFormat offlinePackFormat;
  final String offlinePackStatus;
  final DateTime? offlinePackCheckedAt;
  final DateTime? updatedAt;

  bool get hasOfflinePack =>
      offlinePackName != null && offlinePackName!.trim().isNotEmpty;

  bool get hasPasscode =>
      passcodeSalt != null &&
      passcodeSalt!.isNotEmpty &&
      passcodeHash != null &&
      passcodeHash!.isNotEmpty;

  AdminSettings copyWith({
    String? adminAccount,
    String? passcodeSalt,
    String? passcodeHash,
    MapDisplayMode? mapMode,
    int? mapModeSchemaVersion,
    bool? curatedGuideFeedEnabled,
    Object? offlinePackName = _unsetOfflinePackName,
    Object? offlinePackPath = _unsetOfflinePackPath,
    OfflineMapPackFormat? offlinePackFormat,
    String? offlinePackStatus,
    Object? offlinePackCheckedAt = _unsetOfflinePackCheckedAt,
    DateTime? updatedAt,
  }) {
    return AdminSettings(
      adminAccount: adminAccount ?? this.adminAccount,
      passcodeSalt: passcodeSalt ?? this.passcodeSalt,
      passcodeHash: passcodeHash ?? this.passcodeHash,
      mapMode: mapMode ?? this.mapMode,
      mapModeSchemaVersion: mapModeSchemaVersion ?? this.mapModeSchemaVersion,
      curatedGuideFeedEnabled:
          curatedGuideFeedEnabled ?? this.curatedGuideFeedEnabled,
      offlinePackName: identical(offlinePackName, _unsetOfflinePackName)
          ? this.offlinePackName
          : offlinePackName as String?,
      offlinePackPath: identical(offlinePackPath, _unsetOfflinePackPath)
          ? this.offlinePackPath
          : offlinePackPath as String?,
      offlinePackFormat: offlinePackFormat ?? this.offlinePackFormat,
      offlinePackStatus: offlinePackStatus ?? this.offlinePackStatus,
      offlinePackCheckedAt:
          identical(offlinePackCheckedAt, _unsetOfflinePackCheckedAt)
              ? this.offlinePackCheckedAt
              : offlinePackCheckedAt as DateTime?,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'adminAccount': adminAccount,
        'passcodeSalt': passcodeSalt,
        'passcodeHash': passcodeHash,
        'mapMode': mapMode.name,
        'mapModeSchemaVersion': mapModeSchemaVersion,
        'curatedGuideFeedEnabled': curatedGuideFeedEnabled,
        'offlinePackName': offlinePackName,
        'offlinePackPath': offlinePackPath,
        'offlinePackFormat': offlinePackFormat.name,
        'offlinePackStatus': offlinePackStatus,
        'offlinePackCheckedAt': offlinePackCheckedAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory AdminSettings.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['mapModeSchemaVersion'] as int? ?? 0;
    final storedMode = MapDisplayMode.values.firstWhere(
      (mode) => mode.name == json['mapMode'],
      orElse: () => MapDisplayMode.onlineOpenMap,
    );
    final migratedMode =
        schemaVersion == 0 && storedMode == MapDisplayMode.preview
            ? MapDisplayMode.onlineOpenMap
            : storedMode;

    return AdminSettings(
      adminAccount: json['adminAccount'] as String? ?? '林彤亮',
      passcodeSalt: json['passcodeSalt'] as String?,
      passcodeHash: json['passcodeHash'] as String?,
      mapMode: migratedMode,
      mapModeSchemaVersion: 1,
      curatedGuideFeedEnabled: json['curatedGuideFeedEnabled'] as bool? ?? true,
      offlinePackName: json['offlinePackName'] as String?,
      offlinePackPath: json['offlinePackPath'] as String?,
      offlinePackFormat: OfflineMapPackFormat.values.firstWhere(
        (format) => format.name == json['offlinePackFormat'],
        orElse: () => OfflineMapPackFormat.unknown,
      ),
      offlinePackStatus: json['offlinePackStatus'] as String? ?? '未导入离线地图包',
      offlinePackCheckedAt: json['offlinePackCheckedAt'] == null
          ? null
          : DateTime.parse(json['offlinePackCheckedAt'] as String),
      updatedAt: json['updatedAt'] == null
          ? null
          : DateTime.parse(json['updatedAt'] as String),
    );
  }
}
