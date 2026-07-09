// ignore_for_file: deprecated_member_use

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:travel_mate/core/services/photo_library_permission.dart';
import 'package:travel_mate/core/services/photo_service.dart';

void main() {
  const nativeMetadataChannel =
      MethodChannel('travel_mate/photo_library_metadata');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      nativeMetadataChannel,
      null,
    );
  });

  test('treats authorized and limited photo permissions as accessible', () {
    expect(
      classifyPhotoLibraryPermission(PermissionState.authorized).hasAccess,
      isTrue,
    );
    expect(
      classifyPhotoLibraryPermission(PermissionState.limited).hasAccess,
      isTrue,
    );
  });

  test('requires system settings for denied and restricted photo permissions',
      () {
    final denied = classifyPhotoLibraryPermission(PermissionState.denied);
    final restricted =
        classifyPhotoLibraryPermission(PermissionState.restricted);

    expect(denied.hasAccess, isFalse);
    expect(denied.requiresSystemSettings, isTrue);
    expect(restricted.hasAccess, isFalse);
    expect(restricted.requiresSystemSettings, isTrue);
  });

  test('allows requesting photo permission when state is not determined', () {
    final status =
        classifyPhotoLibraryPermission(PermissionState.notDetermined);

    expect(status.hasAccess, isFalse);
    expect(status.canRequest, isTrue);
    expect(status.requiresSystemSettings, isFalse);
  });

  test('does not expose 0,0 as valid asset GPS', () {
    final asset = AssetEntity(
      id: 'zero',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
      latitude: 0,
      longitude: 0,
    );

    expect(PhotoService.instance.getGpsFromAsset(asset), isNull);
  });

  test('detects screenshots from Darwin media subtype', () {
    final asset = AssetEntity(
      id: 'screenshot',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
      subtype: 1 << 2,
    );

    expect(PhotoService.instance.isScreenshot(asset), isTrue);
  });

  test('does not treat missing asset creation time as takenAt', () {
    final asset = AssetEntity(
      id: 'missing-date',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
    );

    expect(PhotoService.instance.hasValidTakenAt(asset), isFalse);
  });

  test('detects valid asset creation time', () {
    final asset = AssetEntity(
      id: 'taken-at',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
      createDateSecond: 1714979289,
    );

    expect(PhotoService.instance.hasValidTakenAt(asset), isTrue);
  });

  test('reads non-zero asset GPS from AssetEntity', () {
    final asset = AssetEntity(
      id: 'gps',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
      latLng: const LatLng(latitude: 31.2304, longitude: 121.4737),
    );

    expect(
      PhotoService.instance.getGpsFromAsset(asset),
      (lat: 31.2304, lng: 121.4737),
    );
  });

  test('falls back to native macOS PHAsset metadata for album GPS', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      nativeMetadataChannel,
      (call) async {
        expect(call.method, 'assetMetadata');
        expect(call.arguments, <String, Object?>{'id': 'native-gps'});
        return <String, Object?>{
          'lat': 31.2304,
          'lng': 121.4737,
          'takenAtMs': 1714979289000,
          'width': 4032,
          'height': 3024,
        };
      },
    );

    final asset = AssetEntity(
      id: 'native-gps',
      typeInt: AssetType.image.index,
      width: 1,
      height: 1,
    );

    final metadata = await PhotoService.instance.getAssetMetadata(asset);

    expect(metadata?.lat, 31.2304);
    expect(metadata?.lng, 121.4737);
    expect(
      metadata?.takenAt,
      DateTime.fromMillisecondsSinceEpoch(1714979289000),
    );
    expect(metadata?.width, 4032);
    expect(metadata?.height, 3024);
  });
}
