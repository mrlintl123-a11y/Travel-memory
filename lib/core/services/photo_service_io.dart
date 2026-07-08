import 'dart:io';

import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import 'photo_asset_metadata.dart';
import 'photo_library_permission.dart';

/// 相册 / 照片服务
class PhotoService {
  PhotoService._();
  static final PhotoService instance = PhotoService._();

  static const _photoPermissionOption = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.image,
      mediaLocation: true,
    ),
  );
  static const _nativeMetadataChannel =
      MethodChannel('travel_mate/photo_library_metadata');

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    // photo_manager 3.9+ 不再需要 ensureInitialized
    _initialized = true;
  }

  /// 请求相册权限
  Future<PermissionState> requestPermission() async {
    final permission = await requestPhotoLibraryPermission();
    return permission.state;
  }

  Future<PhotoLibraryPermissionStatus> checkPhotoLibraryPermission() async {
    final state = await PhotoManager.getPermissionState(
      requestOption: _photoPermissionOption,
    );
    return classifyPhotoLibraryPermission(state);
  }

  Future<PhotoLibraryPermissionStatus> requestPhotoLibraryPermission() async {
    final requested = await PhotoManager.requestPermissionExtend(
      requestOption: _photoPermissionOption,
    );
    if (classifyPhotoLibraryPermission(requested).hasAccess) {
      return classifyPhotoLibraryPermission(requested);
    }

    return checkPhotoLibraryPermission();
  }

  Future<void> openPhotoLibrarySettings() {
    return PhotoManager.openSetting();
  }

  /// 获取所有相册列表
  Future<List<AssetPathEntity>> getAlbums() {
    return PhotoManager.getAssetPathList(
      type: RequestType.image,
      hasAll: true,
    );
  }

  /// 获取某个相册中的照片
  Future<List<AssetEntity>> getAssets(
    AssetPathEntity album, {
    int page = 0,
    int size = 60,
  }) async {
    return album.getAssetListPaged(page: page, size: size);
  }

  /// 读取照片 GPS 信息
  /// photo_manager 3.9+ AssetEntity 提供 latitude / longitude 字段
  ({double lat, double lng})? getGpsFromAsset(AssetEntity asset) {
    return _gpsFromValues(asset.latitude, asset.longitude);
  }

  Future<({double lat, double lng})?> getGpsFromAssetAsync(
    AssetEntity asset,
  ) async {
    final cached = getGpsFromAsset(asset);
    if (cached != null) return cached;
    try {
      final refreshed = await asset.obtainForNewProperties();
      final refreshedGps =
          refreshed == null ? null : getGpsFromAsset(refreshed);
      if (refreshedGps != null) return refreshedGps;

      final latLng = await (refreshed ?? asset).latlngAsync();
      final asyncGps = _gpsFromValues(latLng?.latitude, latLng?.longitude);
      if (asyncGps != null) return asyncGps;

      final nativeMetadata = await getNativeAssetMetadata(asset);
      return _gpsFromValues(nativeMetadata?.lat, nativeMetadata?.lng);
    } catch (_) {
      return null;
    }
  }

  Future<PhotoAssetMetadata?> getNativeAssetMetadata(AssetEntity asset) async {
    if (!Platform.isMacOS) return null;
    try {
      final result =
          await _nativeMetadataChannel.invokeMapMethod<String, Object?>(
        'assetMetadata',
        <String, Object?>{'id': asset.id},
      );
      if (result == null) return null;
      final lat = (result['lat'] as num?)?.toDouble();
      final lng = (result['lng'] as num?)?.toDouble();
      final takenAtMs = result['takenAtMs'] as int?;
      final width = result['width'] as int?;
      final height = result['height'] as int?;
      final gps = _gpsFromValues(lat, lng);
      return PhotoAssetMetadata(
        lat: gps?.lat,
        lng: gps?.lng,
        takenAt: takenAtMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(takenAtMs),
        width: width,
        height: height,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AssetEntity?> refreshAsset(AssetEntity asset) async {
    try {
      return await asset.obtainForNewProperties() ?? asset;
    } catch (_) {
      return asset;
    }
  }

  Future<PhotoAssetMetadata?> getAssetMetadata(AssetEntity asset) async {
    final refreshed = await refreshAsset(asset);
    if (refreshed != null) {
      final gps = getGpsFromAsset(refreshed);
      if (gps != null) {
        return PhotoAssetMetadata(
          lat: gps.lat,
          lng: gps.lng,
          takenAt: _validTakenAt(refreshed.createDateTime),
          width: refreshed.width,
          height: refreshed.height,
        );
      }
    }

    try {
      final latLng = await (refreshed ?? asset).latlngAsync();
      final gps = _gpsFromValues(latLng?.latitude, latLng?.longitude);
      if (gps != null) {
        return PhotoAssetMetadata(
          lat: gps.lat,
          lng: gps.lng,
          takenAt: _validTakenAt((refreshed ?? asset).createDateTime),
          width: (refreshed ?? asset).width,
          height: (refreshed ?? asset).height,
        );
      }
    } catch (_) {
      // Fall through to the native macOS channel below.
    }

    return getNativeAssetMetadata(asset);
  }

  /// 根据 ID 获取 Asset
  Future<AssetEntity?> findById(String id) async {
    final asset = await AssetEntity.fromId(id);
    if (asset == null) return null;
    return refreshAsset(asset);
  }

  ({double lat, double lng})? _gpsFromValues(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    if (lat == 0 && lng == 0) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return (lat: lat, lng: lng);
  }

  DateTime? _validTakenAt(DateTime? value) {
    if (value == null || value.millisecondsSinceEpoch <= 0) return null;
    return value;
  }
}
