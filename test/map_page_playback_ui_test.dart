import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/providers/repository_providers.dart';
import 'package:travel_mate/core/services/database_service.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/data/models/admin_settings.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/photo.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/data/repositories/admin_settings_repository.dart';
import 'package:travel_mate/data/repositories/footprint_repository.dart';
import 'package:travel_mate/data/repositories/photo_repository.dart';
import 'package:travel_mate/data/repositories/trip_repository.dart';
import 'package:travel_mate/features/map/presentation/controllers/footprint_map_navigation_controller.dart';
import 'package:travel_mate/features/map/presentation/controllers/travel_playback_controller.dart';
import 'package:travel_mate/features/map/presentation/pages/map_page.dart';
import 'package:travel_mate/features/map/presentation/providers/map_providers.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_map_marker.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_controls.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_disclaimer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Map tool tray exposes accessible 48px Playback entry',
      (tester) async {
    await _pumpPage(tester, preview: true);

    final entry = find.bySemanticsLabel('行程回放');
    expect(entry, findsOneWidget);
    expect(find.byTooltip('行程回放'), findsOneWidget);
    final size = tester.getSize(entry);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('Global ambiguous/no current opens real Trip selector',
      (tester) async {
    await _pumpPage(tester, preview: true);

    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pumpAndSettle();

    expect(find.text('选择回放行程'), findsOneWidget);
    expect(find.text('2 个可回放 · 1 个不参与'), findsOneWidget);
    expect(find.textContaining('1 个可回放 · 至少需要 2 个'), findsOneWidget);
  });

  testWidgets('selector tap starts production Preview Playback UI',
      (tester) async {
    final page = await _pumpPage(tester, preview: true);

    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('playback_trip_trip-a')));
    await tester.pumpAndSettle();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(
      page.controller.navigationState.navigationResult.scope.origin,
      FootprintNavigationScopeOrigin.explicitTrip,
    );
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    expect(page.container.read(selectedFootprintIdProvider), 'a1');
    expect(find.byType(TravelPlaybackControls), findsOneWidget);
    expect(find.textContaining('预览回放'), findsOneWidget);
    expect(find.textContaining('1 / 2'), findsOneWidget);
    expect(find.text(TravelPlaybackDisclaimer.text), findsOneWidget);
    expect(
      tester
          .widget<FootprintInfoCard>(find.byType(FootprintInfoCard))
          .footprint
          ?.id,
      'a1',
    );
  });

  testWidgets(
      'single UI-driven production loop keeps later-item five-way identity',
      (tester) async {
    final page = await _pumpPage(
      tester,
      footprints:
          _footprints().where((item) => item.tripId == 'trip-a').toList(),
      trips: [_trips().first],
    );
    final marker = find.byWidgetPredicate(
      (widget) => widget is FootprintMapMarker && widget.footprint.id == 'a1',
    );
    await tester.tap(marker);
    await _presentOnline(tester);
    expect(
      page.controller.navigationState.navigationResult.scope.kind,
      FootprintNavigationScopeKind.global,
    );

    await tester.tap(find.bySemanticsLabel('行程回放'));
    expect(find.text('选择回放行程'), findsNothing);
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.preparing,
    );
    await _presentOnline(tester);

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.activeDwellTimerCount, 1);
    expect(
      page.controller.navigationState.navigationResult.scope.origin,
      FootprintNavigationScopeOrigin.explicitTrip,
    );
    expect(page.container.read(selectedFootprintIdProvider), 'a1');
    final selectedMarkers = tester
        .widgetList<FootprintMapMarker>(find.byType(FootprintMapMarker))
        .where((item) => item.selected);
    expect(selectedMarkers.single.footprint.id, 'a1');
    expect(
      tester
          .widget<FootprintInfoCard>(find.byType(FootprintInfoCard))
          .footprint
          ?.id,
      'a1',
    );

    page.scheduler.latest.fire();
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.preparing,
    );
    await _presentOnline(tester);
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    expect(page.container.read(selectedFootprintIdProvider), 'a2');
    final laterSelectedMarkers = tester
        .widgetList<FootprintMapMarker>(find.byType(FootprintMapMarker))
        .where((item) => item.selected);
    expect(laterSelectedMarkers.single.footprint.id, 'a2');
    expect(
      tester
          .widget<FootprintInfoCard>(find.byType(FootprintInfoCard))
          .footprint
          ?.id,
      'a2',
    );
    expect(find.textContaining('2 / 2'), findsOneWidget);

    final dwellAtSecondItem = page.scheduler.latest;
    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(page.controller.activeDwellTimerCount, 0);
    expect(dwellAtSecondItem.isActive, isFalse);
    dwellAtSecondItem.fire();
    await tester.pump();
    expect(page.controller.navigationState.currentFootprintId, 'a2');

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.preparing,
    );
    await _presentOnline(tester);
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    expect(page.container.read(selectedFootprintIdProvider), 'a2');
    expect(page.controller.activeDwellTimerCount, 1);
  });

  testWidgets('Pause, Resume, Previous, Next, Speed and Stop use production UI',
      (tester) async {
    final page = await _startPreviewPlayback(tester);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(find.bySemanticsLabel('继续回放'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);

    await tester.tap(find.byKey(const ValueKey('playback_speed')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        CheckedPopupMenuItem<TravelPlaybackSpeed>,
        '2×',
      ),
    );
    await tester.pumpAndSettle();
    expect(page.controller.playbackState.speed, TravelPlaybackSpeed.double);

    await tester.tap(find.byKey(const ValueKey('playback_next')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    final nextSemantics = tester.getSemantics(
      find.bySemanticsLabel('下一条回放足迹'),
    );
    expect(
      nextSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
    );

    await tester.tap(find.byKey(const ValueKey('playback_previous')));
    await tester.pump();
    expect(page.controller.navigationState.currentFootprintId, 'a1');

    await tester.tap(find.byKey(const ValueKey('playback_stop')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    expect(
      page.controller.navigationState.navigationResult.scope.origin,
      FootprintNavigationScopeOrigin.explicitTrip,
    );
    expect(find.byType(TravelPlaybackControls), findsNothing);
  });

  testWidgets('Completed Replay uses replay and returns to first Snapshot item',
      (tester) async {
    final page = await _startPreviewPlayback(tester);

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    page.scheduler.latest.fire();
    await tester.pump();
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.completed,
    );
    expect(find.bySemanticsLabel('重新回放'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    expect(find.textContaining('1 / 2'), findsOneWidget);
  });

  testWidgets('Completed Close preserves session and Entry restores Replay',
      (tester) async {
    final page = await _startPreviewPlayback(tester);

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    page.scheduler.latest.fire();
    await tester.pump();
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.completed,
    );
    expect(find.textContaining('已完成'), findsOneWidget);
    expect(find.textContaining('2 / 2'), findsOneWidget);
    expect(find.bySemanticsLabel('重新回放'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playback_close')));
    await tester.pump();
    expect(find.byType(FootprintInfoCard), findsNothing);
    expect(page.controller.navigationState.currentFootprintId, isNull);
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.completed,
    );
    expect(page.controller.playbackState.playbackTripId, 'trip-a');
    expect(page.controller.playbackState.resumeIndex, 1);
    expect(page.controller.activeDwellTimerCount, 0);

    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    expect(
      page.controller.playbackState.status,
      TravelPlaybackStatus.completed,
    );
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    expect(find.textContaining('已完成'), findsOneWidget);
    expect(find.textContaining('2 / 2'), findsOneWidget);
    expect(find.bySemanticsLabel('重新回放'), findsOneWidget);
    expect(page.controller.activeDwellTimerCount, 0);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    expect(find.textContaining('1 / 2'), findsOneWidget);
    expect(page.controller.activeDwellTimerCount, 1);
  });

  testWidgets('Close pauses without Stop and Entry restores paused card',
      (tester) async {
    final page = await _startPreviewPlayback(tester);

    await tester.tap(find.byKey(const ValueKey('playback_close')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(
      page.controller.playbackState.pauseReason,
      TravelPlaybackPauseReason.cardClosed,
    );
    expect(page.controller.playbackState.playbackTripId, 'trip-a');
    expect(page.controller.navigationState.currentFootprintId, isNull);
    expect(find.byType(FootprintInfoCard), findsNothing);

    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    expect(find.byType(TravelPlaybackControls), findsOneWidget);
    expect(find.textContaining('已暂停'), findsOneWidget);
  });

  testWidgets('excluded current resumes from saved Snapshot anchor',
      (tester) async {
    final page = await _pumpPage(
      tester,
      preview: true,
      initialSelectedId: 'a1',
      footprints: [
        _footprint('a1', 'trip-a', 1),
        _footprint('a2', 'trip-a', 2),
        _footprint('a3', 'trip-a', 3),
        Footprint(
          id: 'a-partial',
          name: 'A Partial',
          lat: 31.225,
          lng: 121.425,
          tripId: 'trip-a',
        ).withVisitTime(FlexibleTime.year(2025)),
      ],
      trips: [
        Trip(
          id: 'trip-a',
          title: '东京',
          startDate: DateTime(2025, 3),
          endDate: DateTime(2025, 3, 10),
          footprintIds: const ['a1', 'a2', 'a3', 'a-partial'],
        ),
      ],
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    await tester.pump();
    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(page.controller.navigationState.currentFootprintId, 'a2');

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    expect(page.controller.playbackState.resumeIndex, 1);
    await tester.tap(find.byKey(const ValueKey('playback_close')));
    await tester.pump();
    expect(find.byType(FootprintInfoCard), findsNothing);
    final excludedMarker = find.byWidgetPredicate(
      (widget) =>
          widget is FootprintMapMarker && widget.footprint.id == 'a-partial',
    );

    await tester.tap(excludedMarker);
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(page.controller.navigationState.currentFootprintId, 'a-partial');
    expect(find.textContaining('— / 3'), findsOneWidget);
    expect(find.text('当前记录不参与回放'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(
      page.controller.playbackState.playableFootprintIds,
      const ['a1', 'a2', 'a3'],
    );
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    expect(page.container.read(selectedFootprintIdProvider), 'a2');
    expect(find.textContaining('2 / 3'), findsOneWidget);
    expect(page.controller.activeDwellTimerCount, 1);
  });

  testWidgets(
      'no eligible Trip notice has no Playback or Navigation side effects',
      (tester) async {
    final page = await _pumpPage(
      tester,
      preview: true,
      footprints: [_footprint('only', 'single', 1)],
      trips: [
        Trip(
          id: 'single',
          title: '单项行程',
          startDate: DateTime(2025),
          endDate: DateTime(2025, 1, 2),
          footprintIds: const ['only'],
        ),
      ],
    );

    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pumpAndSettle();
    expect(
      find.text('没有可回放的行程。行程至少需要 2 条有日期和位置的足迹。'),
      findsOneWidget,
    );
    expect(find.textContaining('Snapshot'), findsNothing);
    expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
    expect(page.controller.playbackState.playbackTripId, isNull);
    expect(page.controller.activeDwellTimerCount, 0);
    expect(
      page.controller.navigationState.navigationResult.scope.kind,
      FootprintNavigationScopeKind.global,
    );
    expect(page.controller.navigationState.currentFootprintId, isNull);
    expect(page.container.read(selectedFootprintIdProvider), isNull);
    expect(find.byType(TravelPlaybackControls), findsNothing);
    expect(find.byKey(const ValueKey('playback_trip_single')), findsOneWidget);
  });

  testWidgets('automatic announcements are single and track current identity',
      (tester) async {
    final page = await _startPreviewPlayback(tester);
    final automatic = find.bySemanticsLabel('第 1 项，共 2 项，A1');
    final header = find.bySemanticsLabel(
      RegExp(r'东京.*回放中.*进度 1 / 2'),
    );
    expect(automatic, findsOneWidget);
    expect(header, findsOneWidget);
    expect(
      tester
          .getSemantics(automatic)
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion,
      isTrue,
    );
    expect(
      tester
          .getSemantics(header)
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion,
      isFalse,
    );

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(
      find.bySemanticsLabel('第 2 项，共 2 项，A2'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('第 2 项，共 2 项，A2').evaluate().length,
      1,
    );
  });

  testWidgets('fast announcements are latest-wins and always keep final item',
      (tester) async {
    final page = await _pumpPage(
      tester,
      preview: true,
      initialSelectedId: 'a1',
      footprints: [
        _footprint('a1', 'trip-a', 1),
        _footprint('a2', 'trip-a', 2),
        _footprint('a3', 'trip-a', 3),
        _footprint('a4', 'trip-a', 4),
      ],
      trips: [
        Trip(
          id: 'trip-a',
          title: '东京',
          startDate: DateTime(2025, 3),
          endDate: DateTime(2025, 3, 10),
          footprintIds: const ['a1', 'a2', 'a3', 'a4'],
        ),
      ],
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playback_speed')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        CheckedPopupMenuItem<TravelPlaybackSpeed>,
        '2×',
      ),
    );
    await tester.pumpAndSettle();

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('第 1 项，共 4 项，A1'), findsOneWidget);
    expect(find.bySemanticsLabel('第 2 项，共 4 项，A2'), findsNothing);

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('第 2 项，共 4 项，A2'), findsNothing);
    expect(find.bySemanticsLabel('第 3 项，共 4 项，A3'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.bySemanticsLabel('第 2 项，共 4 项，A2'), findsNothing);
    expect(find.bySemanticsLabel('第 3 项，共 4 项，A3'), findsOneWidget);

    page.scheduler.latest.fire();
    await tester.pump();
    await tester.pump();
    expect(find.bySemanticsLabel('第 4 项，共 4 项，A4'), findsOneWidget);
  });

  testWidgets('Pause cancels pending fast automatic announcement',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  });

  testWidgets('Close cancels pending fast automatic announcement',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);

    await tester.tap(find.byKey(const ValueKey('playback_close')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(find.byType(FootprintInfoCard), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  });

  testWidgets('Stop cancels pending fast automatic announcement',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);

    await tester.tap(find.byKey(const ValueKey('playback_stop')));
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  });

  testWidgets('selectionRejected cancels pending and shows friendly notice',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);
    final outsideMarker = find.byWidgetPredicate(
      (widget) => widget is FootprintMapMarker && widget.footprint.id == 'b1',
    );

    await tester.tap(outsideMarker, warnIfMissed: false);
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.paused);
    expect(page.controller.navigationState.currentFootprintId, 'a2');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('当前足迹不属于这次回放行程，回放已暂停。'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  });

  testWidgets('sessionUnavailable cancels pending and shows friendly notice',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);

    page.controller.reconcilePlaybackData(
      footprints: page.footprintRepository.values
          .where((footprint) => footprint.tripId != 'trip-a'),
      trips: page.tripRepository.values,
    );
    await tester.pump();
    await tester.pump();
    expect(page.controller.playbackState.status, TravelPlaybackStatus.idle);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('这个行程现在无法继续回放。'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  });

  testWidgets('old-session announcement cannot enter a new UI session',
      (tester) async {
    final page = await _startFastPlaybackWithPendingSecondAnnouncement(tester);

    await tester.tap(find.byKey(const ValueKey('playback_stop')));
    await tester.pump();
    await tester.tap(find.byTooltip('关闭').first);
    await tester.pump();
    final firstMarker = find.byWidgetPredicate(
      (widget) => widget is FootprintMapMarker && widget.footprint.id == 'a1',
    );
    await tester.tap(firstMarker);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(page.controller.navigationState.currentFootprintId, 'a1');
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
    expect(find.bySemanticsLabel('第 1 项，共 3 项，A1'), findsOneWidget);
  });

  testWidgets('800x600 measured Card leaves every map tool hittable',
      (tester) async {
    await _pumpPage(
      tester,
      size: const Size(800, 600),
      initialSelectedId: 'a1',
    );
    await tester.pump();

    _expectMapToolsOutsideCard(tester);
    await tester.tap(find.byKey(const ValueKey('map_tool_scenic')));
    await tester.pumpAndSettle();
    expect(find.text('景点信息层'), findsOneWidget);
  });

  testWidgets('800x600 active Playback Header does not cover map tools',
      (tester) async {
    final page = await _pumpPage(
      tester,
      size: const Size(800, 600),
      initialSelectedId: 'a1',
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await _presentOnline(tester);
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    _expectMapToolsOutsideCard(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('200 percent text keeps measured Card and map tools disjoint',
      (tester) async {
    final page = await _pumpPage(
      tester,
      size: const Size(800, 600),
      textScaler: const TextScaler.linear(2),
      initialSelectedId: 'a1',
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await _presentOnline(tester);
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    _expectMapToolsOutsideCard(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('800x600 and 200 percent text stay overflow-free',
      (tester) async {
    final page = await _pumpPage(
      tester,
      preview: true,
      size: const Size(800, 600),
      textScaler: const TextScaler.linear(2),
      initialSelectedId: 'a1',
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('上一条'), findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(find.byTooltip('下一条'), findsOneWidget);
    expect(find.byTooltip('停止'), findsOneWidget);
  });

  testWidgets('width below 560 uses discoverable compact controls',
      (tester) async {
    final page = await _pumpPage(
      tester,
      preview: true,
      size: const Size(520, 700),
      initialSelectedId: 'a1',
    );
    await tester.tap(find.bySemanticsLabel('行程回放'));
    await tester.pump();
    await tester.pump();

    expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('上一条'), findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(find.byTooltip('下一条'), findsOneWidget);
    expect(find.byTooltip('停止'), findsOneWidget);
    expect(find.bySemanticsLabel('停止回放'), findsOneWidget);
  });
}

void _expectMapToolsOutsideCard(WidgetTester tester) {
  final cardRect = tester.getRect(find.byType(FootprintInfoCard));
  const toolKeys = [
    'map_zoom_in',
    'map_zoom_out',
    'map_fit_footprints',
    'map_locate_me',
    'travel_playback_entry',
    'map_tool_checkin',
    'map_tool_offline',
    'map_tool_weather',
    'map_tool_scenic',
    'map_add_footprint',
  ];
  final toolRects = <String, Rect>{};
  for (final key in toolKeys) {
    final finder = find.byKey(ValueKey(key));
    expect(finder, findsOneWidget, reason: '$key should remain visible');
    final rect = tester.getRect(finder);
    toolRects[key] = rect;
    expect(
      rect.overlaps(cardRect),
      isFalse,
      reason: '$key $rect must not overlap Card $cardRect',
    );
  }
  final playbackRect = toolRects['travel_playback_entry']!;
  for (final entry in toolRects.entries) {
    if (entry.key == 'travel_playback_entry') continue;
    expect(
      playbackRect.overlaps(entry.value),
      isFalse,
      reason: 'Playback entry must not overlap ${entry.key}',
    );
  }
}

Future<_PageHarness> _startPreviewPlayback(WidgetTester tester) async {
  final page = await _pumpPage(
    tester,
    preview: true,
    initialSelectedId: 'a1',
  );
  await tester.tap(find.bySemanticsLabel('行程回放'));
  await tester.pump();
  await tester.pump();
  expect(page.controller.playbackState.status, TravelPlaybackStatus.playing);
  return page;
}

Future<_PageHarness> _startFastPlaybackWithPendingSecondAnnouncement(
  WidgetTester tester,
) async {
  final page = await _pumpPage(
    tester,
    preview: true,
    initialSelectedId: 'a1',
    footprints: [
      _footprint('a1', 'trip-a', 1),
      _footprint('a2', 'trip-a', 2),
      _footprint('a3', 'trip-a', 3),
      Footprint(
        id: 'b1',
        name: 'B1',
        lat: 31.24,
        lng: 121.42,
        tripId: 'trip-b',
      ).withVisitTime(FlexibleTime.date(2025, 4, 4)),
    ],
    trips: [
      Trip(
        id: 'trip-a',
        title: '东京',
        startDate: DateTime(2025, 3),
        endDate: DateTime(2025, 3, 10),
        footprintIds: const ['a1', 'a2', 'a3'],
      ),
      Trip(
        id: 'trip-b',
        title: '京都',
        startDate: DateTime(2025, 4),
        endDate: DateTime(2025, 4, 10),
        footprintIds: const ['b1'],
      ),
    ],
  );
  await tester.tap(find.bySemanticsLabel('行程回放'));
  await tester.pump();
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('playback_speed')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.widgetWithText(
      CheckedPopupMenuItem<TravelPlaybackSpeed>,
      '2×',
    ),
  );
  await tester.pumpAndSettle();
  page.scheduler.latest.fire();
  await tester.pump();
  await tester.pump();
  expect(page.controller.navigationState.currentFootprintId, 'a2');
  expect(find.bySemanticsLabel('第 2 项，共 3 项，A2'), findsNothing);
  return page;
}

Future<_PageHarness> _pumpPage(
  WidgetTester tester, {
  bool preview = false,
  List<Footprint>? footprints,
  List<Trip>? trips,
  String? initialSelectedId,
  Size size = const Size(900, 700),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = MapPagePlaybackTestController();
  final scheduler = _FakeScheduler();
  final pageFootprints = footprints ?? _footprints();
  final pageTrips = trips ?? _trips();
  final footprintRepository = _SyntheticFootprintRepository(pageFootprints);
  final tripRepository = _SyntheticTripRepository(pageTrips);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        footprintRepositoryProvider.overrideWithValue(
          footprintRepository,
        ),
        tripRepositoryProvider.overrideWithValue(
          tripRepository,
        ),
        photoRepositoryProvider.overrideWithValue(
          _SyntheticPhotoRepository(const []),
        ),
        adminSettingsRepositoryProvider.overrideWithValue(
          _SyntheticAdminSettingsRepository(
            preview
                ? const AdminSettings(mapMode: MapDisplayMode.preview)
                : const AdminSettings(),
          ),
        ),
        selectedFootprintIdProvider.overrideWith((ref) => initialSelectedId),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: textScaler),
          child: MapPage(
            playbackTestController: controller,
            playbackScheduler: scheduler,
            includeOnlineTileLayer: false,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MapPage)),
  );
  return _PageHarness(
    controller: controller,
    scheduler: scheduler,
    container: container,
    footprintRepository: footprintRepository,
    tripRepository: tripRepository,
  );
}

Future<void> _presentOnline(WidgetTester tester) async {
  await tester.pump(
    FootprintMapNavigationController.cameraCoalescingDuration +
        const Duration(milliseconds: 1),
  );
  await tester.pump();
  await tester.pump(
    FootprintMapNavigationController.cameraAnimationDuration +
        const Duration(milliseconds: 50),
  );
  await tester.pump();
}

class _PageHarness {
  const _PageHarness({
    required this.controller,
    required this.scheduler,
    required this.container,
    required this.footprintRepository,
    required this.tripRepository,
  });

  final MapPagePlaybackTestController controller;
  final _FakeScheduler scheduler;
  final ProviderContainer container;
  final _SyntheticFootprintRepository footprintRepository;
  final _SyntheticTripRepository tripRepository;
}

class _FakeScheduler implements TravelPlaybackScheduler {
  final tasks = <_FakeTask>[];

  _FakeTask get latest => tasks.last;

  @override
  TravelPlaybackScheduledTask schedule(
    Duration duration,
    void Function() callback,
  ) {
    final task = _FakeTask(duration, callback);
    tasks.add(task);
    return task;
  }
}

class _FakeTask implements TravelPlaybackScheduledTask {
  _FakeTask(this.duration, this.callback);

  final Duration duration;
  final VoidCallback callback;
  bool active = true;

  @override
  bool get isActive => active;

  @override
  void cancel() => active = false;

  void fire() {
    if (!active) return;
    active = false;
    callback();
  }
}

class _SyntheticFootprintRepository extends FootprintRepository {
  _SyntheticFootprintRepository(this.values) : super(DatabaseService.instance);

  final List<Footprint> values;

  @override
  List<Footprint> getAll() => List<Footprint>.of(values);
}

class _SyntheticTripRepository extends TripRepository {
  _SyntheticTripRepository(this.values) : super(DatabaseService.instance);

  final List<Trip> values;

  @override
  List<Trip> getAll() => List<Trip>.of(values);
}

class _SyntheticPhotoRepository extends PhotoRepository {
  _SyntheticPhotoRepository(this.values) : super(DatabaseService.instance);

  final List<Photo> values;

  @override
  List<Photo> getAll() => List<Photo>.of(values);
}

class _SyntheticAdminSettingsRepository extends AdminSettingsRepository {
  _SyntheticAdminSettingsRepository(this.value)
      : super(DatabaseService.instance);

  final AdminSettings value;

  @override
  AdminSettings get() => value;
}

List<Footprint> _footprints() => [
      _footprint('a1', 'trip-a', 1),
      _footprint('a2', 'trip-a', 2),
      Footprint(
        id: 'a-partial',
        name: 'A Partial',
        lat: 31.20,
        lng: 121.42,
        tripId: 'trip-a',
      ).withVisitTime(FlexibleTime.year(2025)),
      _footprint('b1', 'trip-b', 3),
    ];

Footprint _footprint(String id, String tripId, int day) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: 31.20 + day / 100,
    lng: 121.40 + day / 100,
    tripId: tripId,
  ).withVisitTime(FlexibleTime.date(2025, 3, day));
}

List<Trip> _trips() => [
      Trip(
        id: 'trip-a',
        title: '东京',
        startDate: DateTime(2025, 3),
        endDate: DateTime(2025, 3, 10),
        footprintIds: const ['a1', 'a2', 'a-partial'],
      ),
      Trip(
        id: 'trip-b',
        title: '京都',
        startDate: DateTime(2025, 2),
        endDate: DateTime(2025, 2, 10),
        footprintIds: const ['b1'],
      ),
    ];
