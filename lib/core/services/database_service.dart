import 'package:hive_flutter/hive_flutter.dart';

import '../constants/storage_keys.dart';
import 'business_write_coordinator.dart';

/// 本地数据库服务 - 基于 Hive
/// 统一管理所有 Box 的打开/关闭
class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  bool _initialized = false;
  final BusinessWriteCoordinator businessWrites = BusinessWriteCoordinator();

  Future<T> runBusinessWrite<T>(Future<T> Function() operation) =>
      businessWrites.run(operation);

  Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    await Future.wait([
      Hive.openBox<dynamic>(StorageKeys.boxTrips),
      Hive.openBox<dynamic>(StorageKeys.boxFootprints),
      Hive.openBox<dynamic>(StorageKeys.boxPhotos),
      Hive.openBox<dynamic>(StorageKeys.boxGuides),
      Hive.openBox<dynamic>(StorageKeys.boxSettings),
      Hive.openBox<dynamic>(StorageKeys.boxAuth),
      Hive.openBox<dynamic>(StorageKeys.boxAdmin),
      Hive.openBox<dynamic>(StorageKeys.boxMetadata),
    ]);
    _initialized = true;
  }

  Box<dynamic> get trips => Hive.box<dynamic>(StorageKeys.boxTrips);
  Box<dynamic> get footprints => Hive.box<dynamic>(StorageKeys.boxFootprints);
  Box<dynamic> get photos => Hive.box<dynamic>(StorageKeys.boxPhotos);
  Box<dynamic> get guides => Hive.box<dynamic>(StorageKeys.boxGuides);
  Box<dynamic> get settings => Hive.box<dynamic>(StorageKeys.boxSettings);
  Box<dynamic> get auth => Hive.box<dynamic>(StorageKeys.boxAuth);
  Box<dynamic> get admin => Hive.box<dynamic>(StorageKeys.boxAdmin);
  Box<dynamic> get metadata => Hive.box<dynamic>(StorageKeys.boxMetadata);

  Future<void> close() async {
    await Hive.close();
    _initialized = false;
  }
}
