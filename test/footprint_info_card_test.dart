import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/core/services/footprint_navigation_models.dart';
import 'package:travel_mate/core/services/footprint_navigation_service.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';

void main() {
  testWidgets('shows scope, position, metadata and boundary controls',
      (tester) async {
    final footprints = [
      _footprint('a', FlexibleTime.date(2025, 1, 1)),
      _footprint('b', FlexibleTime.yearMonth(2025, 2)),
      _footprint('c', const FlexibleTime.unknown()),
    ];
    final result = const FootprintNavigationService().startSession(
      footprints: footprints,
      trips: const [],
      selectedFootprintId: 'a',
    );
    var nextCount = 0;
    var closeCount = 0;

    await _pumpCard(
      tester,
      footprint: footprints.first,
      result: result,
      previousTitle: null,
      nextTitle: 'B',
      onPrevious: null,
      onNext: () => nextCount++,
      onClose: () => closeCount++,
    );

    expect(find.textContaining('全部足迹 · 1 / 3 · 日期明确'), findsOneWidget);
    expect(find.text('范围：全部足迹'), findsOneWidget);
    expect(find.text('所属行程：未分配或关系不明确'), findsOneWidget);
    expect(find.text('2025年1月1日'), findsOneWidget);
    expect(find.text('0 张照片'), findsOneWidget);
    expect(
      find.bySemanticsLabel('上一个足迹，不可用；当前是第一项'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('下一个足迹，B，第 2 个，共 3 个'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('下一条'));
    await tester.pump();
    expect(nextCount, 1);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    expect(closeCount, 1);
  });

  testWidgets('one item reports 1/1 and both navigation actions are disabled',
      (tester) async {
    final footprint = _footprint('only', const FlexibleTime.unknown());
    final result = const FootprintNavigationService().startSession(
      footprints: [footprint],
      trips: const [],
      selectedFootprintId: footprint.id,
    );

    await _pumpCard(
      tester,
      footprint: footprint,
      result: result,
      onPrevious: null,
      onNext: null,
    );

    expect(find.textContaining('全部足迹 · 1 / 1 · 时间未知'), findsOneWidget);
    expect(
      find.bySemanticsLabel('上一个足迹，不可用；当前是第一项'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('下一个足迹，不可用；当前是最后一项'),
      findsOneWidget,
    );
    expect(find.byTooltip('上一条'), findsOneWidget);
    expect(find.byTooltip('下一条'), findsOneWidget);
  });

  testWidgets('partial dates remain honest and are marked incomplete',
      (tester) async {
    final footprint = _footprint('partial', FlexibleTime.year(2023));
    final result = const FootprintNavigationService().startSession(
      footprints: [footprint],
      trips: const [],
      selectedFootprintId: footprint.id,
    );

    await _pumpCard(
      tester,
      footprint: footprint,
      result: result,
      onPrevious: null,
      onNext: null,
    );

    expect(
      find.textContaining('全部足迹 · 1 / 1 · 日期不完整'),
      findsOneWidget,
    );
    expect(find.text('2023年 · 日期不完整'), findsOneWidget);
    expect(find.textContaining('2023年1月1日'), findsNothing);
  });

  testWidgets('unavailable data keeps header and offers retry and close',
      (tester) async {
    final footprint = _footprint('missing', FlexibleTime.date(2024, 5, 2));
    final result = const FootprintNavigationService().startSession(
      footprints: [footprint],
      trips: const [],
      selectedFootprintId: footprint.id,
    );
    var retries = 0;
    var closes = 0;

    await _pumpCard(
      tester,
      footprint: null,
      result: result,
      onPrevious: null,
      onNext: null,
      onRetry: () => retries++,
      onClose: () => closes++,
    );

    expect(find.textContaining('全部足迹 · 1 / 1'), findsOneWidget);
    expect(find.textContaining('足迹信息暂不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.tap(find.text('关闭').last);
    expect(retries, 1);
    expect(closes, 1);
  });

  testWidgets('arrow keys only act while focus is inside navigation card',
      (tester) async {
    final footprints = [
      _footprint('a', FlexibleTime.date(2025, 1, 1)),
      _footprint('b', FlexibleTime.date(2025, 1, 2)),
      _footprint('c', FlexibleTime.date(2025, 1, 3)),
    ];
    final result = const FootprintNavigationService().startSession(
      footprints: footprints,
      trips: const [],
      selectedFootprintId: 'b',
    );
    var previousCount = 0;
    var nextCount = 0;

    await _pumpCard(
      tester,
      footprint: footprints[1],
      result: result,
      previousTitle: 'A',
      nextTitle: 'C',
      onPrevious: () => previousCount++,
      onNext: () => nextCount++,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(nextCount, 0);
    await tester.tap(find.byTooltip('上一条'));
    await tester.pump();
    expect(previousCount, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(nextCount, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(previousCount, 2);
  });

  testWidgets('200 percent text scale keeps core navigation free of overflow',
      (tester) async {
    final footprint = _footprint(
      'scaled',
      FlexibleTime.date(2025, 7, 20),
      note: '一段用于验证放大文字布局的较长足迹笔记',
    );
    final result = const FootprintNavigationService().startSession(
      footprints: [footprint],
      trips: const [],
      selectedFootprintId: footprint.id,
    );

    await _pumpCard(
      tester,
      footprint: footprint,
      result: result,
      onPrevious: null,
      onNext: null,
      textScaler: const TextScaler.linear(2),
      width: 340,
    );

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('上一条'), findsOneWidget);
    expect(find.byTooltip('下一条'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
  });
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required Footprint? footprint,
  required FootprintNavigationResult result,
  required VoidCallback? onPrevious,
  required VoidCallback? onNext,
  VoidCallback? onClose,
  VoidCallback? onRetry,
  String? previousTitle,
  String? nextTitle,
  TextScaler textScaler = TextScaler.noScaling,
  double width = 420,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(800, 600),
          textScaler: textScaler,
        ),
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: width,
              child: FootprintInfoCard(
                footprint: footprint,
                navigationResult: result,
                linkedPhotos: const [],
                previousTitle: previousTitle,
                nextTitle: nextTitle,
                onPrevious: onPrevious,
                onNext: onNext,
                onClose: onClose ?? () {},
                onRetry: onRetry ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Footprint _footprint(
  String id,
  FlexibleTime time, {
  String? note,
}) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: 31,
    lng: 121,
    city: '上海',
    note: note,
  ).withVisitTime(time);
}
