import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/features/map/presentation/pages/map_page.dart';
import 'package:travel_mate/features/map/presentation/providers/map_providers.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_controls.dart';

import '../tool/playback_demo.dart';

void main() {
  Future<void> pumpDemo(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const PlaybackDemoApp());
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.byTooltip('行程回放'));
    await tester.pumpAndSettle();
    expect(find.text('4 个可回放 · 1 个不参与'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playback_trip_demo-hangzhou')));
    await tester.pumpAndSettle();
  }

  TravelPlaybackControls controls(WidgetTester tester) =>
      tester.widget(find.byType(TravelPlaybackControls));

  testWidgets('demo has synthetic sources, rejects database and has no tiles',
      (tester) async {
    await pumpDemo(tester);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(MapPage)));
    expect(container.read(photoRepositoryProvider).getAll(), isEmpty);
    expect(container.read(footprintRepositoryProvider).getAll(), hasLength(6));
    expect(container.read(tripRepositoryProvider).getAll(), hasLength(2));
    expect(
      () => container.read(databaseServiceProvider),
      throwsUnsupportedError,
    );
    expect(
      () => container.read(adminSettingsRepositoryProvider).save(
            container.read(adminSettingsRepositoryProvider).get(),
          ),
      throwsUnsupportedError,
    );
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byType(TileLayer), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('demo starts through production UI, advances, pauses and resets',
      (tester) async {
    await pumpDemo(tester);
    await start(tester);
    expect(controls(tester).state.status, TravelPlaybackStatus.playing);
    expect(controls(tester).navigationCurrentId, 'demo-hz-0');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(controls(tester).navigationCurrentId, 'demo-hz-1');
    final container =
        ProviderScope.containerOf(tester.element(find.byType(MapPage)));
    expect(container.read(selectedFootprintIdProvider), 'demo-hz-1');
    expect(
      tester
          .widget<FootprintInfoCard>(find.byType(FootprintInfoCard))
          .footprint
          ?.id,
      'demo-hz-1',
    );
    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump(const Duration(seconds: 10));
    expect(controls(tester).state.status, TravelPlaybackStatus.paused);
    expect(controls(tester).navigationCurrentId, 'demo-hz-1');
    await tester.tap(find.text('重置体验'));
    await tester.pumpAndSettle();
    expect(find.byType(TravelPlaybackControls), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('demo preview completes and offers replay without photo access',
      (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.text('切到预览模式（重置）'));
    await tester.pumpAndSettle();
    await start(tester);
    expect(controls(tester).state.mapMode, TravelPlaybackMapMode.preview);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
    expect(controls(tester).state.status, TravelPlaybackStatus.completed);
    expect(controls(tester).navigationCurrentId, 'demo-hz-3');
    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pumpAndSettle();
    expect(controls(tester).state.status, TravelPlaybackStatus.playing);
    expect(controls(tester).navigationCurrentId, 'demo-hz-0');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('production import route is unavailable in demo', (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.byTooltip('导入相册'));
    await tester.pumpAndSettle();
    expect(find.text('此体验仅开放地图与回放，不开放导入、编辑或真实数据。'), findsOneWidget);
    await tester.tap(find.text('返回示例地图'));
    await tester.pumpAndSettle();
    expect(find.byType(MapPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('demo banner and active map fit an 800 by 600 viewport',
      (tester) async {
    await pumpDemo(tester);
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    await start(tester);
    expect(controls(tester).state.status, TravelPlaybackStatus.playing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
