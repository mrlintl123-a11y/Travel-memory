import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/data/models/admin_settings.dart';

void main() {
  test('new settings use the online open map', () {
    expect(const AdminSettings().mapMode, MapDisplayMode.onlineOpenMap);
  });

  test('legacy preview settings migrate to the online open map', () {
    final settings = AdminSettings.fromJson({
      'mapMode': 'preview',
      'offlinePackStatus': '未导入',
    });

    expect(settings.mapMode, MapDisplayMode.onlineOpenMap);
    expect(settings.mapModeSchemaVersion, 1);
  });

  test('explicit preview selection remains after the schema migration', () {
    final settings = AdminSettings.fromJson({
      'mapMode': 'preview',
      'mapModeSchemaVersion': 1,
      'offlinePackStatus': '未导入',
    });

    expect(settings.mapMode, MapDisplayMode.preview);
  });
}
