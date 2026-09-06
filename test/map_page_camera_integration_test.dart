import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:travel_mate/data/models/flexible_time.dart';
import 'package:travel_mate/data/models/footprint.dart';
import 'package:travel_mate/data/models/trip.dart';
import 'package:travel_mate/features/map/presentation/controllers/footprint_map_navigation_controller.dart';
import 'package:travel_mate/features/map/presentation/pages/map_page.dart';
import 'package:travel_mate/features/map/presentation/widgets/footprint_info_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('real FlutterMap camera integration', () {
    testWidgets('programmatic MapController events do not cancel themselves',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      expect(key.currentState!.controller.selectNext(), isTrue);
      final generation = key.currentState!.controller.state.cameraGeneration;
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump();
      await tester.pump(
        FootprintMapNavigationController.cameraAnimationDuration +
            const Duration(milliseconds: 50),
      );
      await tester.pump();

      final state = key.currentState!;
      expect(
        state.mapEvents.any(
          (event) => event.source == MapEventSource.mapController,
        ),
        isTrue,
      );
      expect(state.userGestureCount, 0);
      expect(state.controller.state.cameraGeneration, generation);
      expect(state.controller.state.executingCameraTarget, isNull);
      expect(state.controller.state.cameraPhase, FootprintMapCameraPhase.idle);
      expect(state.controller.currentFootprintId, 'b');
      expect(tester.takeException(), isNull);
    });

    testWidgets('real drag interrupts page animation and preserves selection',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      final navigationGeneration =
          key.currentState!.controller.state.cameraGeneration;
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 30));
      expect(key.currentState!.mapState.debugCameraAnimating, isTrue);
      expect(
        key.currentState!.controller.state.executingCameraTarget?.footprintId,
        'b',
      );

      await tester.timedDrag(
        find.byType(FlutterMap),
        const Offset(100, 0),
        const Duration(milliseconds: 180),
      );
      await tester.pump();

      final state = key.currentState!;
      expect(state.userGestureCount, greaterThan(0));
      expect(
        state.controller.state.cameraGeneration,
        greaterThan(navigationGeneration),
      );
      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(state.controller.state.executingCameraTarget, isNull);
      expect(state.controller.state.pendingLatestTarget, isNull);
      expect(state.controller.state.readyCameraTarget, isNull);
      expect(state.controller.currentFootprintId, 'b');
      expect(state.controller.state.navigationResult.currentIndex, 1);

      await tester.pump(const Duration(milliseconds: 500));
      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(state.controller.state.executingCameraTarget, isNull);
      expect(state.controller.currentFootprintId, 'b');
      expect(tester.takeException(), isNull);
    });

    testWidgets('real scroll wheel interrupts an executing camera target',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 30));
      final generation = key.currentState!.controller.state.cameraGeneration;

      final center = tester.getCenter(find.byType(FlutterMap));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump();

      expect(
        key.currentState!.mapEvents
            .any((event) => event.source == MapEventSource.scrollWheel),
        isTrue,
      );
      expect(
        key.currentState!.controller.state.cameraGeneration,
        greaterThan(generation),
      );
      expect(
        key.currentState!.controller.state.cameraPhase,
        FootprintMapCameraPhase.gestureOverride,
      );
      expect(key.currentState!.controller.currentFootprintId, 'b');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pending refresh executes only the latest current coordinate',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.returnToCurrentFootprint();
      final oldTarget = key.currentState!.controller.state.pendingLatestTarget!;
      key.currentState!.refreshCoordinate('a', 31.2304, 121.5337);

      expect(
        key.currentState!.controller.state.pendingLatestTarget?.lng,
        121.5337,
      );
      expect(
        key.currentState!.controller.state.cameraGeneration,
        greaterThan(oldTarget.generation),
      );
      expect(key.currentState!.startedTargets, isEmpty);

      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump();
      await tester.pump(
        FootprintMapNavigationController.cameraAnimationDuration +
            const Duration(milliseconds: 50),
      );
      await tester.pump();

      expect(key.currentState!.startedTargets, hasLength(1));
      expect(key.currentState!.startedTargets.single.footprintId, 'a');
      expect(key.currentState!.startedTargets.single.lat, 31.2304);
      expect(key.currentState!.startedTargets.single.lng, 121.5337);
      expect(key.currentState!.controller.currentFootprintId, 'a');
      expect(
        key.currentState!.mapState.debugMapController.camera.center.longitude,
        isNot(closeTo(oldTarget.lng, 0.000001)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('active animation refresh cancels old coordinates',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 35));
      final oldTarget = key.currentState!.startedTargets.single;
      expect(key.currentState!.mapState.debugCameraAnimating, isTrue);

      key.currentState!.refreshCoordinate('b', 31.2304, 121.4137);
      await tester.pump();

      expect(key.currentState!.mapState.debugCameraAnimating, isFalse);
      expect(key.currentState!.controller.state.executingCameraTarget, isNull);
      expect(
        key.currentState!.controller.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );

      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump();
      await tester.pump(
        FootprintMapNavigationController.cameraAnimationDuration +
            const Duration(milliseconds: 50),
      );
      await tester.pump();

      final state = key.currentState!;
      expect(state.startedTargets, hasLength(2));
      expect(state.startedTargets.last.footprintId, 'b');
      expect(state.startedTargets.last.lat, 31.2304);
      expect(state.startedTargets.last.lng, 121.4137);
      expect(state.controller.currentFootprintId, 'b');
      expect(state.controller.state.navigationResult.currentIndex, 1);
      expect(
        state.mapState.debugSafeViewport.contains(
          state.mapState.debugMapController.camera.latLngToScreenOffset(
            const LatLng(31.2304, 121.4137),
          ),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('dynamic Reduce Motion cancels animation and moves once',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 35));
      final oldTarget = key.currentState!.startedTargets.single;
      expect(key.currentState!.mapState.debugCameraAnimating, isTrue);

      key.currentState!.setSystemReduceMotion(true);
      await tester.pump();
      await tester.pump();

      final state = key.currentState!;
      expect(state.controller.state.reduceMotion, isTrue);
      expect(state.mapState.debugCameraAnimating, isFalse);
      expect(state.startedTargets, hasLength(2));
      expect(state.controller.state.executingCameraTarget, isNull);
      expect(state.controller.state.cameraPhase, FootprintMapCameraPhase.idle);
      expect(
        state.controller.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );

      final startsAfterImmediateMove = state.startedTargets.length;
      final generationAfterImmediateMove =
          state.controller.state.cameraGeneration;
      state.setSystemReduceMotion(false);
      await tester.pump();
      await tester.pump();

      expect(state.controller.state.reduceMotion, isFalse);
      expect(state.startedTargets, hasLength(startsAfterImmediateMove));
      expect(
        state.controller.state.cameraGeneration,
        generationAfterImmediateMove,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Online to Preview clears targets and never resumes stale work',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 30));
      final oldTarget = key.currentState!.startedTargets.single;

      key.currentState!.setMapMode(FootprintMapMode.preview);
      await tester.pump();

      final previewState = key.currentState!;
      expect(find.byType(FootprintPreviewMap), findsOneWidget);
      expect(find.byType(FlutterMap), findsNothing);
      expect(
        previewState.controller.state.cameraPhase,
        FootprintMapCameraPhase.notApplicable,
      );
      expect(previewState.controller.state.pendingLatestTarget, isNull);
      expect(previewState.controller.state.readyCameraTarget, isNull);
      expect(previewState.controller.state.executingCameraTarget, isNull);
      expect(previewState.controller.currentFootprintId, 'b');
      expect(previewState.controller.state.navigationResult.currentIndex, 1);
      expect(find.byType(FootprintInfoCard), findsOneWidget);
      expect(
        previewState.controller.completeCamera(
          generation: oldTarget.generation,
          footprintId: oldTarget.footprintId,
        ),
        isFalse,
      );
      expect(
        previewState.controller.state.cameraPhase,
        FootprintMapCameraPhase.notApplicable,
      );

      previewState.setMapMode(FootprintMapMode.online);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump();

      final onlineState = key.currentState!;
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(
        onlineState.startedTargets.last.generation,
        onlineState.controller.state.cameraGeneration,
      );
      expect(
        onlineState.startedTargets.last.generation,
        greaterThan(oldTarget.generation),
      );
      expect(onlineState.startedTargets.last.footprintId, 'b');
      expect(tester.takeException(), isNull);
    });

    testWidgets('delayed map readiness executes only latest refreshed target',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key, showMap: false);

      key.currentState!.controller.selectNext();
      key.currentState!.refreshCoordinate('b', 31.2304, 121.4037);
      await tester.pump(const Duration(milliseconds: 101));
      expect(
        key.currentState!.controller.state.readyCameraTarget?.lng,
        121.4037,
      );
      expect(key.currentState!.startedTargets, isEmpty);

      key.currentState!.setShowMap(true);
      await tester.pump();
      await tester.pump();

      expect(key.currentState!.mapState.debugMapReady, isTrue);
      expect(key.currentState!.startedTargets, hasLength(1));
      expect(key.currentState!.startedTargets.single.footprintId, 'b');
      expect(key.currentState!.startedTargets.single.lng, 121.4037);
      expect(key.currentState!.controller.state.pendingLatestTarget, isNull);
      expect(key.currentState!.controller.state.readyCameraTarget, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dispose cancels coalescing animation and late callbacks',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);

      key.currentState!.controller.selectNext();
      await tester.pump(const Duration(milliseconds: 101));
      await tester.pump(const Duration(milliseconds: 30));
      expect(key.currentState!.mapState.debugCameraAnimating, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull);
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('safe viewport responds once to resized card area',
        (tester) async {
      final key = GlobalKey<_CameraHarnessState>();
      await _pumpHarness(tester, key);
      final state = key.currentState!;
      final initialRect = state.mapState.debugSafeViewport;
      final reportsBeforeResize = state.safeViewportReports.length;

      state.setCardHeight(300);
      await tester.pump();
      await tester.pump();

      final resizedRect = state.mapState.debugSafeViewport;
      expect(resizedRect.height, lessThan(initialRect.height));
      expect(resizedRect.bottom, lessThan(initialRect.bottom));
      expect(
        state.safeViewportReports.length,
        greaterThan(reportsBeforeResize),
      );
      expect(state.controller.currentFootprintId, 'a');
      expect(
        state.controller.state.isCurrentFootprintOutsideSafeViewport,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _pumpHarness(
  WidgetTester tester,
  GlobalKey<_CameraHarnessState> key, {
  bool showMap = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _CameraHarness(
      key: key,
      showMap: showMap,
    ),
  );
  await tester.pump();
  expect(key.currentState, isNotNull);
  if (showMap) {
    expect(key.currentState!.mapState.debugMapReady, isTrue);
  }
}

class _CameraHarness extends StatefulWidget {
  const _CameraHarness({
    super.key,
    required this.showMap,
  });

  final bool showMap;

  @override
  State<_CameraHarness> createState() => _CameraHarnessState();
}

class _CameraHarnessState extends State<_CameraHarness> {
  final mapKey = GlobalKey<FootprintOnlineMapState>();
  final mapEvents = <MapEvent>[];
  final startedTargets = <FootprintMapCameraTarget>[];
  final safeViewportReports = <bool>[];
  late final FootprintMapNavigationController controller;
  late List<Footprint> footprints;
  var userGestureCount = 0;
  var systemReduceMotion = false;
  var showMap = true;
  var cardHeight = 190.0;

  FootprintOnlineMapState get mapState => mapKey.currentState!;

  @override
  void initState() {
    super.initState();
    footprints = _footprints();
    showMap = widget.showMap;
    controller = FootprintMapNavigationController(
      footprints: footprints,
      trips: _trips,
      selectedFootprintId: 'a',
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void refreshCoordinate(String id, double lat, double lng) {
    footprints = [
      for (final footprint in footprints)
        footprint.id == id ? footprint.copyWith(lat: lat, lng: lng) : footprint,
    ];
    controller.updateData(footprints: footprints, trips: _trips);
    if (mounted) setState(() {});
  }

  void setSystemReduceMotion(bool value) {
    setState(() => systemReduceMotion = value);
  }

  void setMapMode(FootprintMapMode mode) {
    controller.setMapMode(mode);
    if (mounted) setState(() {});
  }

  void setShowMap(bool value) {
    setState(() => showMap = value);
  }

  void setCardHeight(double value) {
    setState(() => cardHeight = value);
  }

  Footprint? _currentFootprint() {
    for (final footprint in footprints) {
      if (footprint.id == controller.currentFootprintId) return footprint;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final navigationState = controller.state;
    final current = _currentFootprint();
    final map = navigationState.mapMode == FootprintMapMode.online && showMap
        ? FootprintOnlineMap(
            key: mapKey,
            footprints: footprints,
            trips: _trips,
            navigationState: navigationState,
            onSelectMarker: controller.selectMarker,
            onClearSelection: controller.closeSelection,
            onUserGesture: () {
              userGestureCount += 1;
              controller.userGestureStarted();
            },
            onSafeViewportChanged: (outside) {
              safeViewportReports.add(outside);
              controller.setCurrentOutsideSafeViewport(outside);
            },
            onCameraExecutionStarted: (target) {
              final accepted = controller.beginCameraExecution(target);
              if (accepted) startedTargets.add(target);
              return accepted;
            },
            onCameraExecutionFailed: ({
              required generation,
              required footprintId,
              required reason,
            }) {
              return controller.failCameraExecutionWithFact(
                generation: generation,
                footprintId: footprintId,
                reason: reason,
              );
            },
            onCameraComplete: ({
              required generation,
              required footprintId,
              required kind,
            }) {
              return controller.completeCameraWithFact(
                generation: generation,
                footprintId: footprintId,
                kind: kind,
              );
            },
            safePadding: EdgeInsets.fromLTRB(60, 60, 60, cardHeight + 12),
            notice: 'Widget camera test',
            includeTileLayer: false,
            onMapEventObserved: mapEvents.add,
          )
        : navigationState.mapMode == FootprintMapMode.preview
            ? FootprintPreviewMap(
                footprints: footprints,
                trips: _trips,
                navigationResult: navigationState.navigationResult,
                reduceMotion: navigationState.reduceMotion,
                onSelectMarker: controller.selectMarker,
                onClearSelection: controller.closeSelection,
                notice: 'Widget preview test',
              )
            : const ColoredBox(color: Colors.white);

    return MaterialApp(
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            disableAnimations: systemReduceMotion,
            accessibleNavigation: false,
          ),
          child: child!,
        );
      },
      home: _MotionPreferenceBridge(
        onChanged: controller.setReduceMotion,
        child: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(child: map),
              if (current != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: cardHeight,
                    child: FootprintInfoCard(
                      footprint: current,
                      navigationResult: navigationState.navigationResult,
                      linkedPhotos: const [],
                      previousTitle:
                          navigationState.navigationResult.previousFootprintId,
                      nextTitle:
                          navigationState.navigationResult.nextFootprintId,
                      onPrevious: navigationState
                                  .navigationResult.previousFootprintId ==
                              null
                          ? null
                          : controller.selectPrevious,
                      onNext:
                          navigationState.navigationResult.nextFootprintId ==
                                  null
                              ? null
                              : controller.selectNext,
                      onClose: controller.closeSelection,
                      onRetry: () => controller.updateData(
                        footprints: footprints,
                        trips: _trips,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MotionPreferenceBridge extends StatefulWidget {
  const _MotionPreferenceBridge({
    required this.onChanged,
    required this.child,
  });

  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<_MotionPreferenceBridge> createState() =>
      _MotionPreferenceBridgeState();
}

class _MotionPreferenceBridgeState extends State<_MotionPreferenceBridge> {
  bool? _lastValue;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    final value = media.disableAnimations || media.accessibleNavigation;
    if (_lastValue == value) return;
    _lastValue = value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged(value);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

List<Footprint> _footprints() => [
      _footprint('a', 1, 31.2304, 121.4737),
      _footprint('b', 2, 31.2304, 121.5237),
      _footprint('c', 3, 31.2304, 121.4237),
    ];

Footprint _footprint(
  String id,
  int day,
  double lat,
  double lng,
) {
  return Footprint(
    id: id,
    name: id.toUpperCase(),
    lat: lat,
    lng: lng,
    tripId: 'trip',
  ).withVisitTime(FlexibleTime.date(2025, 1, day));
}

final _trips = [
  Trip(
    id: 'trip',
    title: 'Camera Trip',
    startDate: DateTime(2025),
    endDate: DateTime(2025, 1, 31),
    footprintIds: const ['a', 'b', 'c'],
  ),
];
