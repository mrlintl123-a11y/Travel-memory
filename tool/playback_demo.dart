// Isolated, browser-only experience entrypoint. Never imports main.dart or
// initializes Hive, DatabaseService, photo services, or the production router.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travel_mate/app/theme/app_theme.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/data/models/admin_settings.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/admin_settings_repository.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';
import 'package:travel_mate/features/map/presentation/pages/map_page.dart';

void main() {
  if (!kIsWeb) {
    throw UnsupportedError('隔离体验只允许在浏览器中运行。');
  }
  runApp(const PlaybackDemoApp());
}

class PlaybackDemoApp extends StatefulWidget {
  const PlaybackDemoApp({super.key});

  @override
  State<PlaybackDemoApp> createState() => _PlaybackDemoAppState();
}

class _PlaybackDemoAppState extends State<PlaybackDemoApp> {
  late final _router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, __) => const _DemoMap())],
    // Production data/edit/import routes are deliberately unavailable.
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('隔离体验')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('此体验仅开放地图与回放，不开放导入、编辑或真实数据。'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('返回示例地图'),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Travel Mate · 隔离回放体验',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        routerConfig: _router,
      );
}

class _DemoMap extends StatefulWidget {
  const _DemoMap();

  @override
  State<_DemoMap> createState() => _DemoMapState();
}

class _DemoMapState extends State<_DemoMap> {
  bool _preview = false;
  int _revision = 0;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Column(
          children: [
            Material(
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Wrap(
                  spacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('隔离体验 · 全部为合成数据\n'
                        '点击右侧「行程回放」。不加载在线底图；不读取真实照片。'),
                    TextButton(
                      onPressed: () => setState(() {
                        _preview = !_preview;
                        _revision++;
                      }),
                      child: Text(_preview ? '切到相机模式（重置）' : '切到预览模式（重置）'),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _revision++),
                      child: const Text('重置体验'),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ProviderScope(
                key: ValueKey(_revision),
                overrides: [
                  databaseServiceProvider.overrideWith(
                    (ref) => throw UnsupportedError('隔离体验禁止使用数据库。'),
                  ),
                  footprintRepositoryProvider.overrideWithValue(
                    _DemoFootprints(),
                  ),
                  tripRepositoryProvider.overrideWithValue(_DemoTrips()),
                  photoRepositoryProvider.overrideWithValue(_DemoPhotos()),
                  adminSettingsRepositoryProvider.overrideWithValue(
                    _DemoSettings(
                      AdminSettings(
                        mapMode: _preview
                            ? MapDisplayMode.preview
                            : MapDisplayMode.onlineOpenMap,
                      ),
                    ),
                  ),
                ],
                // Real MapPage, selection, scheduler, coordinator and camera.
                // Only data sources and network tiles are isolated.
                child: const MapPage(includeOnlineTileLayer: false),
              ),
            ),
          ],
        ),
      );
}

// Implement rather than extend repositories: unsupported calls fail closed,
// with no DatabaseService instance and no storage-backed fallback methods.
mixin _ReadOnlyDemo {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('隔离体验不支持数据写入或其他仓库操作。');
}

class _DemoFootprints with _ReadOnlyDemo implements FootprintRepository {
  @override
  List<Footprint> getAll() => [
        for (var i = 0; i < 4; i++)
          Footprint(
            id: 'demo-hz-$i',
            name: ['示例 · 湖畔清晨', '示例 · 柳岸漫步', '示例 · 茶园午后', '示例 · 山间落日'][i],
            lat: [30.253, 30.243, 30.227, 30.237][i],
            lng: [120.151, 120.145, 120.130, 120.115][i],
            tripId: 'demo-hangzhou',
            city: '杭州',
            note: '合成体验记录，不是真实旅行或路线。',
          ).withVisitTime(
            i == 0
                ? FlexibleTime.exact(DateTime(2026, 5, 1, 8))
                : FlexibleTime.date(2026, 5, i + 1),
          ),
        Footprint(
          id: 'demo-partial',
          name: '示例 · 只记得月份（不参与回放）',
          lat: 30.247,
          lng: 120.128,
          tripId: 'demo-hangzhou',
          city: '杭州',
        ).withVisitTime(FlexibleTime.yearMonth(2026, 5)),
        Footprint(
          id: 'demo-short-0',
          name: '示例 · 待补充的行程',
          lat: 30.265,
          lng: 120.155,
          tripId: 'demo-short',
          city: '杭州',
        ).withVisitTime(FlexibleTime.date(2026, 6, 1)),
      ];
}

class _DemoTrips with _ReadOnlyDemo implements TripRepository {
  @override
  List<Trip> getAll() => [
        Trip(
          id: 'demo-hangzhou',
          title: '杭州慢游 · 示例行程',
          startDate: DateTime(2026, 5, 1),
          endDate: DateTime(2026, 5, 4),
          footprintIds: const [
            'demo-hz-0',
            'demo-hz-1',
            'demo-hz-2',
            'demo-hz-3',
            'demo-partial',
          ],
        ),
        Trip(
          id: 'demo-short',
          title: '只有一个地点 · 不可回放示例',
          startDate: DateTime(2026, 6, 1),
          endDate: DateTime(2026, 6, 1),
          footprintIds: const ['demo-short-0'],
        ),
      ];
}

class _DemoPhotos with _ReadOnlyDemo implements PhotoRepository {
  @override
  List<Photo> getAll() => const [];
}

class _DemoSettings with _ReadOnlyDemo implements AdminSettingsRepository {
  _DemoSettings(this.value);
  final AdminSettings value;

  @override
  AdminSettings get() => value;
}
