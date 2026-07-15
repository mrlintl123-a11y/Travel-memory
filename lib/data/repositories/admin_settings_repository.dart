import '../../core/services/database_service.dart';
import '../../core/utils/local_hash.dart';
import '../models/admin_settings.dart';

class AdminSettingsRepository {
  AdminSettingsRepository(this._db);

  final DatabaseService _db;
  static const _settingsKey = 'admin_settings';
  static const _defaultAdminAccount = '林彤亮';
  static const _defaultAdminSalt = 'admin-local-seed-ltl-v1';
  static const _defaultAdminHash =
      '0f5c1e569c12d29cab5dd678d9e75bef418c427ba42a17f2361a96a350f49101';

  AdminSettings get() {
    final raw = _db.admin.get(_settingsKey);
    if (raw == null) return _defaultSettings();
    final data = Map<String, dynamic>.from(raw as Map);
    final settings = AdminSettings.fromJson(data);
    if (!data.containsKey('adminAccount') || !settings.hasPasscode) {
      return settings.copyWith(
        adminAccount: _defaultAdminAccount,
        passcodeSalt: _defaultAdminSalt,
        passcodeHash: _defaultAdminHash,
      );
    }
    return settings;
  }

  Future<void> save(AdminSettings settings) {
    return _db.runBusinessWrite(
      () => _db.admin.put(_settingsKey, settings.toJson()),
    );
  }

  Future<void> setCredentials({
    required String account,
    required String passcode,
  }) {
    final salt = LocalHash.createSalt();
    return save(
      get().copyWith(
        adminAccount: account.trim(),
        passcodeSalt: salt,
        passcodeHash: LocalHash.hashSecret(passcode, salt),
      ),
    );
  }

  Future<void> setPasscode(String passcode) {
    return setCredentials(account: get().adminAccount, passcode: passcode);
  }

  bool verifyCredentials({
    required String account,
    required String passcode,
  }) {
    final settings = get();
    if (!settings.hasPasscode) return false;
    if (settings.adminAccount.trim() != account.trim()) return false;
    return LocalHash.matches(
      secret: passcode,
      salt: settings.passcodeSalt!,
      hash: settings.passcodeHash!,
    );
  }

  bool verifyPasscode(String passcode) {
    return verifyCredentials(account: get().adminAccount, passcode: passcode);
  }

  Future<void> setMapMode(MapDisplayMode mode) {
    return save(get().copyWith(mapMode: mode));
  }

  Future<void> setCuratedGuideFeedEnabled(bool enabled) {
    return save(get().copyWith(curatedGuideFeedEnabled: enabled));
  }

  Future<void> setOfflinePack({
    required String name,
    required String note,
    String? path,
    OfflineMapPackFormat? format,
    bool selectOfflineMode = true,
  }) {
    final trimmedName = name.trim();
    final trimmedNote = note.trim();
    final trimmedPath = path?.trim();
    final packFormat = format ??
        OfflineMapPackFormatText.fromFileName(
          trimmedPath == null || trimmedPath.isEmpty
              ? trimmedName
              : trimmedPath,
        );
    final current = get();
    return save(
      current.copyWith(
        mapMode:
            selectOfflineMode ? MapDisplayMode.offlineOpenMap : current.mapMode,
        offlinePackName: trimmedName.isEmpty ? '开放离线地图包' : trimmedName,
        offlinePackPath:
            trimmedPath == null || trimmedPath.isEmpty ? null : trimmedPath,
        offlinePackFormat: packFormat,
        offlinePackStatus:
            trimmedNote.isEmpty ? _statusFor(packFormat) : trimmedNote,
        offlinePackCheckedAt: DateTime.now(),
      ),
    );
  }

  Future<void> clearOfflinePack() {
    final current = get();
    return save(
      current.copyWith(
        mapMode: current.mapMode == MapDisplayMode.offlineOpenMap
            ? MapDisplayMode.onlineOpenMap
            : current.mapMode,
        offlinePackName: null,
        offlinePackPath: null,
        offlinePackFormat: OfflineMapPackFormat.unknown,
        offlinePackStatus: '未导入离线地图包；当前使用在线开放地图',
        offlinePackCheckedAt: null,
      ),
    );
  }

  String _statusFor(OfflineMapPackFormat format) {
    return '已登记${format.label}；当前作为离线备份元数据，真实底图渲染引擎待接入';
  }

  AdminSettings _defaultSettings() => const AdminSettings(
        adminAccount: _defaultAdminAccount,
        passcodeSalt: _defaultAdminSalt,
        passcodeHash: _defaultAdminHash,
        mapMode: MapDisplayMode.onlineOpenMap,
        offlinePackStatus: '未导入离线地图包；当前使用在线开放地图',
      );
}
