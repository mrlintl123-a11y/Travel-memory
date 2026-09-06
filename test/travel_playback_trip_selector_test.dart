import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/features/map/presentation/widgets/travel_playback_trip_selector.dart';

void main() {
  const options = [
    TravelPlaybackTripOption(
      tripId: 'tokyo',
      title: '东京',
      playableCount: 5,
      excludedCount: 2,
      enabled: true,
    ),
    TravelPlaybackTripOption(
      tripId: 'kyoto',
      title: '京都',
      playableCount: 1,
      excludedCount: 0,
      enabled: false,
    ),
  ];

  testWidgets('shows playable/excluded counts and disabled one-item row',
      (tester) async {
    await _pumpSelector(tester, options);

    expect(find.text('5 个可回放 · 2 个不参与'), findsOneWidget);
    expect(find.textContaining('1 个可回放 · 至少需要 2 个'), findsOneWidget);
    expect(
      find.bySemanticsLabel('东京，5 个可回放记录，2 个记录不参与回放'),
      findsOneWidget,
    );
    final disabled = tester.getSemantics(
      find.bySemanticsLabel('京都，只有 1 个可回放记录，无法开始回放'),
    );
    expect(
      disabled.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
    );
    expect(find.textContaining('不会自动参与回放'), findsOneWidget);
  });

  testWidgets('wide screens use constrained dialog and row is selectable',
      (tester) async {
    final selected = <String?>[];
    await _pumpLauncher(
      tester,
      options: options,
      size: const Size(900, 700),
      onSelected: selected.add,
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playback_trip_tokyo')));
    await tester.pumpAndSettle();
    expect(selected, ['tokyo']);
  });

  testWidgets('narrow screens use bottom sheet and Escape closes it first',
      (tester) async {
    final selected = <String?>[];
    await _pumpLauncher(
      tester,
      options: options,
      size: const Size(480, 700),
      onSelected: selected.add,
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(selected, [null]);
  });

  testWidgets('keyboard activates the first playable Trip row', (tester) async {
    final selected = <String?>[];
    await _pumpLauncher(
      tester,
      options: options,
      size: const Size(900, 700),
      onSelected: selected.add,
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, ['tokyo']);
  });

  testWidgets('no eligible Trip message is friendly and rows remain disabled',
      (tester) async {
    await _pumpSelector(
      tester,
      const [
        TravelPlaybackTripOption(
          tripId: 'empty',
          title: '空行程',
          playableCount: 0,
          excludedCount: 2,
          enabled: false,
        ),
      ],
    );

    expect(
      find.text('没有可回放的行程。行程至少需要 2 条有日期和位置的足迹。'),
      findsOneWidget,
    );
    expect(find.textContaining('Snapshot'), findsNothing);
    expect(find.textContaining('错误'), findsNothing);
  });

  testWidgets('200 percent text and compact width do not overflow',
      (tester) async {
    await _pumpSelector(
      tester,
      options,
      size: const Size(480, 600),
      textScaler: const TextScaler.linear(2),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('playback_trip_tokyo')), findsOneWidget);
  });
}

Future<void> _pumpSelector(
  WidgetTester tester,
  List<TravelPlaybackTripOption> options, {
  Size size = const Size(800, 600),
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: textScaler),
        child: Scaffold(
          body: SizedBox(
            height: size.height,
            child: TravelPlaybackTripSelector(options: options),
          ),
        ),
      ),
    ),
  );
}

Future<void> _pumpLauncher(
  WidgetTester tester, {
  required List<TravelPlaybackTripOption> options,
  required Size size,
  required ValueChanged<String?> onSelected,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                onSelected(
                  await showTravelPlaybackTripSelector(
                    context: context,
                    options: options,
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
}
