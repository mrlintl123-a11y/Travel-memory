import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app/app.dart';
import 'core/services/database_service.dart';
import 'core/services/location_service.dart';
import 'core/services/map_service.dart';
import 'core/services/photo_service.dart';
import 'core/services/share_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 沉浸式状态栏
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  // 初始化 Hive
  await Hive.initFlutter();

  // 启动核心服务
  await Future.wait([
    DatabaseService.instance.init(),
    LocationService.instance.init(),
    PhotoService.instance.init(),
    ShareService.instance.init(),
    MapService.instance.init(),
  ]);

  runApp(
    const ProviderScope(
      child: TravelMateApp(),
    ),
  );
}
