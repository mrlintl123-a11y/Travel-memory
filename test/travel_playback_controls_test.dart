import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/core/services/footprint_navigation_service.dart';
import 'package:travel_mate/core/services/travel_playback_models.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/features/map/presentation/models/travel_playback_state.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_controls.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_disclaimer.dart';

void main() {
  testWidgets(
      'renders preparing, playing, paused, completed and Preview states',
      (tester) async {
    for (final expectation in <(TravelPlaybackStatus, String, String)>[
      (TravelPlaybackStatus.preparing, '准备中', '暂停回放'),
      (TravelPlaybackStatus.playing, '回放中', '暂停回放'),
      (TravelPlaybackStatus.paused, '已暂停', '继续回放'),
      (TravelPlaybackStatus.completed, '已完成', '重新回放'),
    ]) {
      await _pumpControls(
        tester,
        state: _state(status: expectation.$1),
      );
      expect(find.textContaining(expectation.$2), findsOneWidget);
      expect(find.textContaining('1 / 3'), findsOneWidget);
      expect(find.bySemanticsLabel(expectation.$3), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await _pumpControls(
      tester,
      state: _state(
        status: TravelPlaybackStatus.paused,
        mapMode: TravelPlaybackMapMode.preview,
      ),
    );
    expect(find.textContaining('预览回放'), findsOneWidget);
    expect(find.textContaining('已暂停'), findsOneWidget);
  });

  testWidgets('excluded current never reports a false snapshot index',
      (tester) async {
    await _pumpControls(
      tester,
      state: _state(status: TravelPlaybackStatus.paused),
      navigationCurrentId: 'excluded',
    );

    expect(find.textContaining('— / 3'), findsOneWidget);
    expect(find.text('当前记录不参与回放'), findsOneWidget);
    expect(find.textContaining('1 / 3'), findsNothing);
  });

  testWidgets('all controls expose labels, disabled state and 48px targets',
      (tester) async {
    await _pumpControls(
      tester,
      state: _state(status: TravelPlaybackStatus.playing, resumeIndex: 0),
      width: 340,
    );

    expect(find.bySemanticsLabel('上一条回放足迹'), findsOneWidget);
    expect(find.bySemanticsLabel('暂停回放'), findsOneWidget);
    expect(find.bySemanticsLabel('下一条回放足迹'), findsOneWidget);
    expect(find.bySemanticsLabel('停止回放'), findsOneWidget);
    expect(find.bySemanticsLabel('关闭足迹卡片'), findsOneWidget);
    expect(
      find.bySemanticsLabel('回放速度，当前 1 倍'),
      findsOneWidget,
    );
    final previousSemantics = tester.getSemantics(
      find.bySemanticsLabel('上一条回放足迹'),
    );
    expect(
      previousSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
    );

    for (final key in const [
      'playback_previous',
      'playback_toggle',
      'playback_next',
      'playback_stop',
      'playback_speed',
      'playback_close',
      'playback_disclaimer_info',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
    }
  });

  testWidgets('speed menu exposes all four choices and selected semantics',
      (tester) async {
    TravelPlaybackSpeed? selected;
    await _pumpControls(
      tester,
      state: _state(
        status: TravelPlaybackStatus.paused,
        reduceMotion: true,
      ),
      onSpeedChanged: (value) => selected = value,
    );

    expect(
      find.bySemanticsLabel('回放速度，当前 1 倍'),
      findsOneWidget,
    );
    expect(
      find.byTooltip('回放速度；减少动态效果开启时会降低最快播放速度'),
      findsOneWidget,
    );
    for (final speed in TravelPlaybackSpeed.values) {
      await tester.tap(find.byKey(const ValueKey('playback_speed')));
      await tester.pumpAndSettle();
      for (final visibleSpeed in TravelPlaybackSpeed.values) {
        expect(find.text(visibleSpeed.label), findsWidgets);
      }
      await tester.tap(
        find.widgetWithText(
          CheckedPopupMenuItem<TravelPlaybackSpeed>,
          speed.label,
        ),
      );
      await tester.pumpAndSettle();
      expect(selected, speed);
    }
  });

  testWidgets('keyboard shortcuts are scoped to focused Playback card',
      (tester) async {
    final footprint = _footprint('b', 2);
    final result = _navigationResult(footprint);
    var previous = 0;
    var next = 0;
    var toggle = 0;
    var stop = 0;

    await _pumpPlaybackCard(
      tester,
      footprint: footprint,
      result: result,
      onPrevious: () => previous++,
      onNext: () => next++,
      onToggle: () => toggle++,
      onStop: () => stop++,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(next, 0);

    await tester.tap(find.byKey(const ValueKey('playback_toggle')));
    await tester.pump();
    expect(toggle, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(toggle, 2);
    expect(previous, 1);
    expect(next, 1);
    expect(stop, 1);
  });

  testWidgets('focus survives play to pause transition', (tester) async {
    final key = GlobalKey<_FocusHarnessState>();
    await tester.pumpWidget(_FocusHarness(key: key));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    final focusedBefore = FocusManager.instance.primaryFocus;
    expect(focusedBefore, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(key.currentState?.status, TravelPlaybackStatus.paused);
    expect(FocusManager.instance.primaryFocus, same(focusedBefore));

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(key.currentState?.status, TravelPlaybackStatus.playing);
    expect(FocusManager.instance.primaryFocus, same(focusedBefore));
  });

  testWidgets('340px compact and 200 percent text have no overflow',
      (tester) async {
    await _pumpControls(
      tester,
      state: _state(status: TravelPlaybackStatus.playing),
      width: 340,
      size: const Size(800, 600),
      textScaler: const TextScaler.linear(2),
    );

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('上一条'), findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(find.byTooltip('下一条'), findsOneWidget);
    expect(find.byTooltip('停止'), findsOneWidget);
    expect(find.byTooltip('回放速度'), findsOneWidget);
    expect(
      find.bySemanticsLabel(TravelPlaybackDisclaimer.text),
      findsOneWidget,
    );
  });

  testWidgets('important pause reasons are visible nonblocking notices',
      (tester) async {
    for (final expectation in <(TravelPlaybackPauseReason, String)>[
      (TravelPlaybackPauseReason.cameraFailure, '地图定位未完成，回放已暂停'),
      (TravelPlaybackPauseReason.dataChanged, '记录已更新，回放已暂停'),
      (TravelPlaybackPauseReason.currentUnavailable, '当前记录已变化，回放已暂停'),
    ]) {
      await _pumpControls(
        tester,
        state: _state(
          status: TravelPlaybackStatus.paused,
          pauseReason: expectation.$1,
        ),
      );
      expect(find.text(expectation.$2), findsOneWidget);
    }
  });
}

TravelPlaybackState _state({
  required TravelPlaybackStatus status,
  int resumeIndex = 0,
  TravelPlaybackMapMode mapMode = TravelPlaybackMapMode.online,
  TravelPlaybackPauseReason? pauseReason,
  bool reduceMotion = false,
}) {
  return TravelPlaybackState(
    status: status,
    playbackTripId: 'trip',
    playableFootprintIds: const ['a', 'b', 'c'],
    resumeIndex: resumeIndex,
    speed: TravelPlaybackSpeed.normal,
    mapMode: mapMode,
    pauseReason: pauseReason,
    reduceMotion: reduceMotion,
  );
}

Future<void> _pumpControls(
  WidgetTester tester, {
  required TravelPlaybackState state,
  String? navigationCurrentId = 'a',
  double width = 760,
  Size size = const Size(800, 600),
  TextScaler textScaler = TextScaler.noScaling,
  ValueChanged<TravelPlaybackSpeed>? onSpeedChanged,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: textScaler),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: TravelPlaybackControls(
                state: state,
                navigationCurrentId: navigationCurrentId,
                tripTitle: '东京',
                onPrevious: state.resumeIndex == 0 ? null : () {},
                onTogglePlayback: () {},
                onNext: () {},
                onStop: () {},
                onSpeedChanged: onSpeedChanged ?? (_) {},
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _pumpPlaybackCard(
  WidgetTester tester, {
  required Footprint footprint,
  required FootprintNavigationResult result,
  required VoidCallback onPrevious,
  required VoidCallback onNext,
  required VoidCallback onToggle,
  required VoidCallback onStop,
}) {
  final state = _state(status: TravelPlaybackStatus.playing, resumeIndex: 1);
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 520,
            child: FootprintInfoCard(
              footprint: footprint,
              navigationResult: result,
              linkedPhotos: const [],
              onPrevious: null,
              onNext: null,
              onClose: () {},
              onRetry: () {},
              playbackHeader: TravelPlaybackControls(
                state: state,
                navigationCurrentId: footprint.id,
                tripTitle: '东京',
                onPrevious: onPrevious,
                onTogglePlayback: onToggle,
                onNext: onNext,
                onStop: onStop,
                onSpeedChanged: (_) {},
                onClose: () {},
              ),
              onPlaybackPrevious: onPrevious,
              onPlaybackToggle: onToggle,
              onPlaybackNext: onNext,
              onPlaybackStop: onStop,
            ),
          ),
        ),
      ),
    ),
  );
}

FootprintNavigationResult _navigationResult(Footprint current) {
  return const FootprintNavigationService().startSession(
    footprints: [_footprint('a', 1), current, _footprint('c', 3)],
    trips: const [],
    selectedFootprintId: current.id,
  );
}

Footprint _footprint(String id, int day) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: 31,
    lng: 121,
  ).withVisitTime(FlexibleTime.date(2025, 1, day));
}

class _FocusHarness extends StatefulWidget {
  const _FocusHarness({super.key});

  @override
  State<_FocusHarness> createState() => _FocusHarnessState();
}

class _FocusHarnessState extends State<_FocusHarness> {
  TravelPlaybackStatus status = TravelPlaybackStatus.playing;

  void toggle() {
    setState(() {
      status = status == TravelPlaybackStatus.playing
          ? TravelPlaybackStatus.paused
          : TravelPlaybackStatus.playing;
    });
  }

  @override
  Widget build(BuildContext context) {
    final footprint = _footprint('b', 2);
    final result = _navigationResult(footprint);
    final state = _state(status: status, resumeIndex: 1);
    return MaterialApp(
      home: Scaffold(
        body: FootprintInfoCard(
          footprint: footprint,
          navigationResult: result,
          linkedPhotos: const [],
          onPrevious: null,
          onNext: null,
          onClose: () {},
          onRetry: () {},
          playbackHeader: TravelPlaybackControls(
            state: state,
            navigationCurrentId: footprint.id,
            tripTitle: '东京',
            onPrevious: () {},
            onTogglePlayback: toggle,
            onNext: () {},
            onStop: () {},
            onSpeedChanged: (_) {},
            onClose: () {},
          ),
          onPlaybackToggle: toggle,
        ),
      ),
    );
  }
}
