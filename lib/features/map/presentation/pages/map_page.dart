import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/footprint_catalog_service.dart';
import '../../../../core/services/footprint_navigation_models.dart';
import '../../../../core/services/footprint_route_service.dart';
import '../../../../core/services/location_service.dart';
import '../../../../core/services/travel_playback_models.dart';
import '../../../../data/models/admin_settings.dart';
import '../../../../data/models/footprint.dart';
import '../../../../data/models/photo.dart';
import '../../../../data/models/trip.dart';
import '../../../../shared/widgets/empty_view.dart';
import '../controllers/footprint_map_navigation_controller.dart';
import '../controllers/map_playback_coordinator.dart';
import '../controllers/travel_playback_controller.dart';
import '../models/travel_playback_state.dart';
import '../providers/map_providers.dart';
import '../widgets/footprint_info_card.dart';
import '../widgets/footprint_map_marker.dart';
import '../widgets/footprint_route_disclaimer.dart';
import '../widgets/poi_search_sheet.dart';
import '../widgets/travel_playback_controls.dart';
import '../widgets/travel_playback_disclaimer.dart';
import '../widgets/travel_playback_trip_selector.dart';

/// 地图首页
///
/// Web、桌面和高德接入前的移动端先使用开放在线底图。
/// 离线模式与网络异常时保留本地足迹预览作为兜底。
class MapPage extends ConsumerWidget {
  const MapPage({
    super.key,
    this.playbackTestController,
    this.playbackScheduler,
    this.includeOnlineTileLayer = true,
  });

  /// Non-visual hooks used only by real-Page integration tests until Phase C
  /// provides the production Playback controls.
  final MapPagePlaybackTestController? playbackTestController;
  final TravelPlaybackScheduler? playbackScheduler;
  final bool includeOnlineTileLayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final footprints = ref.watch(footprintRepositoryProvider).getAll();
    final trips = ref.watch(tripRepositoryProvider).getAll();
    final photos = ref.watch(photoRepositoryProvider).getAll();
    final settings = ref.watch(adminSettingsRepositoryProvider).get();
    return _MapScaffold(
      footprints: footprints,
      trips: trips,
      photos: photos,
      selectedId: ref.watch(selectedFootprintIdProvider),
      onSelect: (id) {
        ref.read(selectedFootprintIdProvider.notifier).state = id;
      },
      settings: settings,
      notice: _noticeFor(settings),
      showOnlineMap: settings.mapMode != MapDisplayMode.preview &&
          settings.mapMode != MapDisplayMode.offlineOpenMap,
      playbackTestController: playbackTestController,
      playbackScheduler: playbackScheduler,
      includeOnlineTileLayer: includeOnlineTileLayer,
    );
  }

  String _noticeFor(AdminSettings settings) {
    return switch (settings.mapMode) {
      MapDisplayMode.onlineOpenMap => '在线开放底图已加载。长按地图可在任意位置新建打卡。',
      MapDisplayMode.preview => '当前使用不依赖网络的足迹预览地图。',
      MapDisplayMode.onlineAmap => AppConstants.hasAmapKey
          ? '高德 Key 已配置；原生地图接入前暂使用在线开放底图。'
          : '高德 Key 未配置；当前使用在线开放底图。',
      MapDisplayMode.offlineOpenMap => settings.hasOfflinePack
          ? '${settings.offlinePackFormat.label} 已登记；离线渲染接入前使用足迹预览。'
          : '未导入离线地图包，当前使用足迹预览地图。',
    };
  }
}

/// Test-visible command/observation surface for exercising the production
/// MapPage coordinator without adding temporary controls to the product UI.
class MapPagePlaybackTestController {
  _MapScaffoldState? _state;

  bool get isAttached => _state != null;
  TravelPlaybackState get playbackState =>
      _requireState()._playbackController.state;
  FootprintMapNavigationState get navigationState =>
      _requireState()._navigationController.state;
  int get activeDwellTimerCount =>
      _requireState()._playbackController.activeDwellTimerCount;
  int get selectionInvocationCount =>
      _requireState()._playbackCoordinator.debugSelectionInvocationCount;
  int get selectionAckCount =>
      _requireState()._playbackCoordinator.debugSelectionAckCount;
  bool get mapReady =>
      _requireState()._onlineMapKey.currentState?.debugMapReady == true;
  bool get cameraAnimating =>
      _requireState()._onlineMapKey.currentState?.debugCameraAnimating == true;

  MapPlaybackStartResult startPlayback(String requestedTripId) {
    return _requireState()._playbackCoordinator.startPlayback(requestedTripId);
  }

  void setCurrentOutsideSafeViewport(bool outside) {
    _requireState()
        ._navigationController
        .setCurrentOutsideSafeViewport(outside);
  }

  void deliverCameraStable(FootprintMapCameraStableFact fact) {
    _requireState()._playbackCoordinator.handleCameraStable(fact);
  }

  void reconcilePlaybackData({
    required Iterable<Footprint> footprints,
    required Iterable<Trip> trips,
  }) {
    _requireState()._playbackCoordinator.updateData(
          footprints: footprints,
          trips: trips,
        );
  }

  void _attach(_MapScaffoldState state) {
    _state = state;
  }

  void _detach(_MapScaffoldState state) {
    if (identical(_state, state)) _state = null;
  }

  _MapScaffoldState _requireState() {
    final state = _state;
    if (state == null) {
      throw StateError('MapPagePlaybackTestController is not attached.');
    }
    return state;
  }
}

class _PendingPlaybackAnnouncement {
  const _PendingPlaybackAnnouncement({
    required this.label,
    required this.playbackGeneration,
    required this.playbackTripId,
    required this.epoch,
  });

  final String label;
  final int playbackGeneration;
  final String? playbackTripId;
  final int epoch;
}

class _MapScaffold extends StatefulWidget {
  const _MapScaffold({
    required this.footprints,
    required this.trips,
    required this.photos,
    required this.selectedId,
    required this.onSelect,
    required this.settings,
    required this.notice,
    required this.showOnlineMap,
    required this.playbackTestController,
    required this.playbackScheduler,
    required this.includeOnlineTileLayer,
  });

  final List<Footprint> footprints;
  final List<Trip> trips;
  final List<Photo> photos;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final AdminSettings settings;
  final String notice;
  final bool showOnlineMap;
  final MapPagePlaybackTestController? playbackTestController;
  final TravelPlaybackScheduler? playbackScheduler;
  final bool includeOnlineTileLayer;

  @override
  State<_MapScaffold> createState() => _MapScaffoldState();
}

class _MapScaffoldState extends State<_MapScaffold>
    with WidgetsBindingObserver {
  final _onlineMapKey = GlobalKey<FootprintOnlineMapState>();
  final _infoCardKey = GlobalKey();
  late final FootprintMapNavigationController _navigationController;
  late final TravelPlaybackController _playbackController;
  late final MapPlaybackCoordinator _playbackCoordinator;
  double _infoCardHeight = 0;
  bool _disposing = false;
  Timer? _playbackAnnouncementTimer;
  DateTime? _lastAutomaticAnnouncementAt;
  _PendingPlaybackAnnouncement? _pendingAutomaticAnnouncement;
  String? _playbackAnnouncement;
  int _playbackAnnouncementSerial = 0;
  int _playbackAnnouncementEpoch = 0;
  bool _announceNextAutomaticImmediately = false;
  String? _observedPlaybackTripId;

  FootprintMapMode get _mapMode =>
      widget.showOnlineMap ? FootprintMapMode.online : FootprintMapMode.preview;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _navigationController = FootprintMapNavigationController(
      footprints: widget.footprints,
      trips: widget.trips,
      selectedFootprintId: widget.selectedId,
      mapMode: _mapMode,
      onStateChanged: _handleNavigationStateChanged,
      onCurrentFootprintChanged: _handleCurrentFootprintChanged,
    );
    _playbackController = TravelPlaybackController(
      readNavigationCurrentId: () => _navigationController.currentFootprintId,
      scheduler: widget.playbackScheduler,
      onStateChanged: _handlePlaybackStateChanged,
      onEffect: (effect) => _playbackCoordinator.handlePlaybackEffect(effect),
      onUiEvent: (event) => _playbackCoordinator.handlePlaybackUiEvent(event),
    );
    _playbackCoordinator = MapPlaybackCoordinator(
      navigationController: _navigationController,
      playbackController: _playbackController,
      footprints: widget.footprints,
      trips: widget.trips,
      isMapReady: () => _onlineMapKey.currentState?.debugMapReady == true,
      isMounted: () => mounted,
      onPlaybackUiEvent: _handlePlaybackUiEvent,
    );
    widget.playbackTestController?._attach(this);
    _playbackCoordinator.handleMapModeChanged(_mapMode);
    if (widget.selectedId != null &&
        _navigationController.currentFootprintId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelect(null);
      });
    } else if (_navigationController.currentFootprintId != null &&
        _mapMode == FootprintMapMode.online) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _navigationController.returnToCurrentFootprint();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    _playbackCoordinator.handleReduceMotionChanged(
      media.disableAnimations || media.accessibleNavigation,
    );
  }

  @override
  void didUpdateWidget(covariant _MapScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.playbackTestController,
      widget.playbackTestController,
    )) {
      oldWidget.playbackTestController?._detach(this);
      widget.playbackTestController?._attach(this);
    }
    _playbackCoordinator.handleMapModeChanged(_mapMode);
    _playbackCoordinator.updateData(
      footprints: widget.footprints,
      trips: widget.trips,
    );
    if (widget.selectedId != _navigationController.currentFootprintId) {
      _playbackCoordinator.handleExternalSelection(widget.selectedId);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _playbackCoordinator.handleLifecycleChanged(
        FootprintMapLifecycle.active,
      );
    } else {
      _playbackCoordinator.handleLifecycleChanged(
        FootprintMapLifecycle.inactive,
      );
    }
  }

  @override
  void dispose() {
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    widget.playbackTestController?._detach(this);
    _invalidatePlaybackAnnouncements(updateUi: false);
    _playbackCoordinator.dispose();
    _playbackController.dispose();
    _navigationController.dispose();
    super.dispose();
  }

  void _handleNavigationStateChanged() {
    if (!mounted) return;
    setState(() {});
    _scheduleCardMeasurement();
  }

  void _handlePlaybackStateChanged(TravelPlaybackState state) {
    final sessionInvalidated = _observedPlaybackTripId != null &&
        (state.playbackTripId != _observedPlaybackTripId ||
            state.status == TravelPlaybackStatus.idle ||
            state.status == TravelPlaybackStatus.disposed);
    _observedPlaybackTripId = state.playbackTripId;
    if (sessionInvalidated) {
      _invalidatePlaybackAnnouncements();
    }
    if (mounted && !_disposing) {
      setState(() {});
      _scheduleCardMeasurement();
    }
  }

  void _handleCurrentFootprintChanged(String? footprintId) {
    if (widget.selectedId != footprintId) widget.onSelect(footprintId);
    _playbackCoordinator.handleNavigationCurrentChanged(footprintId);
  }

  void _scheduleCardMeasurement() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _infoCardKey.currentContext?.findRenderObject() as RenderBox?;
      final nextHeight = box?.hasSize == true ? box!.size.height : 0.0;
      if ((nextHeight - _infoCardHeight).abs() < 1) return;
      setState(() => _infoCardHeight = nextHeight);
    });
  }

  void _selectMarker(String footprintId) {
    _playbackCoordinator.handleMarkerSelectionRequested(footprintId);
  }

  void _closeSelection() {
    if (_playbackController.state.playbackTripId != null) {
      _invalidatePlaybackAnnouncements();
    }
    _playbackCoordinator.handleCardCloseRequested();
  }

  void _reconcileData() {
    _playbackCoordinator.updateData(
      footprints: widget.footprints,
      trips: widget.trips,
    );
  }

  Footprint? _footprintById(String? id) {
    if (id == null) return null;
    for (final footprint in widget.footprints) {
      if (footprint.id == id) return footprint;
    }
    return null;
  }

  List<Photo> _linkedPhotos(Footprint? footprint) {
    if (footprint == null) return const [];
    return [
      for (final photo in widget.photos)
        if (footprint.photoIds.contains(photo.id) ||
            photo.footprintId == footprint.id)
          photo,
    ];
  }

  String? _tripLabelFor(Footprint? footprint) {
    if (footprint == null) return null;
    final relationships = FootprintTripRelationshipIndex.build(
      footprints: widget.footprints,
      trips: widget.trips,
    );
    final tripId = relationships.validTripIdByFootprintId[footprint.id];
    return tripId == null
        ? null
        : relationships.validTripsById[tripId]?.title.trim();
  }

  Trip? _tripById(String? id) {
    if (id == null) return null;
    for (final trip in widget.trips) {
      if (trip.id == id) return trip;
    }
    return null;
  }

  String _tripTitle(String? id) {
    final title = _tripById(id)?.title.trim();
    return title == null || title.isEmpty ? '未命名行程' : title;
  }

  Future<void> _handlePlaybackEntry() async {
    final playbackState = _playbackController.state;
    if (playbackState.playbackTripId != null) {
      if (!_playbackCoordinator.restorePlaybackCard()) {
        _showPlaybackMessage('暂时无法恢复回放卡片，请稍后再试。');
      }
      return;
    }

    final candidates = _playbackCoordinator.buildTripCandidates();
    final scope = _navigationController.state.navigationResult.scope;
    if (scope.kind == FootprintNavigationScopeKind.trip &&
        scope.tripId != null) {
      final candidate = _candidateById(candidates, scope.tripId!);
      if (candidate?.isPlayable == true) {
        _startPlayback(scope.tripId!);
      } else {
        _showPlaybackMessage(_unavailableCandidateMessage(candidate));
      }
      return;
    }

    final directTripId = _playbackCoordinator.resolveDirectEntryTripId();
    if (directTripId != null) {
      _startPlayback(directTripId);
      return;
    }

    final selectedTripId = await showTravelPlaybackTripSelector(
      context: context,
      options: [
        for (final candidate in candidates)
          TravelPlaybackTripOption(
            tripId: candidate.tripId,
            title: candidate.title,
            playableCount: candidate.playableCount,
            excludedCount: candidate.excludedCount,
            enabled: candidate.isPlayable,
          ),
      ],
    );
    if (!mounted || selectedTripId == null) return;
    _startPlayback(selectedTripId);
  }

  MapPlaybackTripCandidate? _candidateById(
    List<MapPlaybackTripCandidate> candidates,
    String tripId,
  ) {
    for (final candidate in candidates) {
      if (candidate.tripId == tripId) return candidate;
    }
    return null;
  }

  void _startPlayback(String tripId) {
    _invalidatePlaybackAnnouncements();
    _announceNextAutomaticImmediately = true;
    final result = _playbackCoordinator.startPlayback(tripId);
    if (result.started) {
      _showPlaybackMessage(TravelPlaybackDisclaimer.text);
      return;
    }
    _announceNextAutomaticImmediately = false;
    _showPlaybackMessage(_startFailureMessage(result));
  }

  String _startFailureMessage(MapPlaybackStartResult result) {
    final failure = result.snapshotBuildResult?.failure;
    if (failure != null) {
      return switch (failure) {
        TravelPlaybackSnapshotFailure.insufficientPlayableFootprints =>
          '该行程只有 1 条可回放足迹，至少需要 2 条。',
        TravelPlaybackSnapshotFailure.noPlayableFootprints =>
          '该行程没有可回放足迹。请先补充有日期和位置的足迹。',
        TravelPlaybackSnapshotFailure.tripNotFound => '未找到该行程，无法开始回放。',
        TravelPlaybackSnapshotFailure.ambiguousTrip => '行程信息不明确，暂时无法开始回放。',
        TravelPlaybackSnapshotFailure.invalidTripRelationship ||
        TravelPlaybackSnapshotFailure.invalidRequestedScope =>
          '该行程的足迹关系已变化，暂时无法开始回放。',
      };
    }
    return switch (result.playbackStartResult) {
      TravelPlaybackStartResult.alreadyActive => '已有回放正在进行，请先停止当前回放。',
      TravelPlaybackStartResult.inactive => '应用恢复后即可开始回放。',
      TravelPlaybackStartResult.disposed => '回放暂时不可用，请重新进入地图。',
      TravelPlaybackStartResult.invalidSnapshot => '该行程至少需要 2 条有日期和位置的足迹。',
      TravelPlaybackStartResult.started || null => '暂时无法开始回放，请稍后再试。',
    };
  }

  String _unavailableCandidateMessage(MapPlaybackTripCandidate? candidate) {
    if (candidate == null) return '未找到该行程，无法开始回放。';
    if (candidate.playableCount == 1) {
      return '该行程只有 1 条可回放足迹，至少需要 2 条。';
    }
    if (candidate.playableCount == 0) {
      return '该行程没有可回放足迹。请先补充有日期和位置的足迹。';
    }
    return '该行程暂时无法开始回放。';
  }

  void _showPlaybackMessage(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposing || !messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    });
  }

  void _togglePlayback() {
    final status = _playbackController.state.status;
    switch (status) {
      case TravelPlaybackStatus.preparing:
      case TravelPlaybackStatus.playing:
        _playbackCoordinator.pausePlayback();
      case TravelPlaybackStatus.paused:
        _announceNextAutomaticImmediately = true;
        _playbackCoordinator.resumePlayback();
      case TravelPlaybackStatus.completed:
        _invalidatePlaybackAnnouncements();
        _announceNextAutomaticImmediately = true;
        _playbackCoordinator.replayPlayback();
      case TravelPlaybackStatus.idle:
      case TravelPlaybackStatus.disposed:
        break;
    }
  }

  void _stopPlayback() {
    _invalidatePlaybackAnnouncements();
    _playbackCoordinator.stopPlayback();
  }

  int? _playbackControlIndex(
    TravelPlaybackState state,
    String? navigationCurrentId,
  ) {
    return state.resolveCurrentPlaybackIndex(navigationCurrentId) ??
        state.resumeIndex;
  }

  void _handlePlaybackUiEvent(TravelPlaybackUiEvent event) {
    if (!mounted || _disposing) return;
    switch (event.type) {
      case TravelPlaybackUiEventType.automaticCurrentPresented:
        final label = _playbackItemAnnouncement(event.footprintId);
        if (label == null) return;
        if (_announceNextAutomaticImmediately ||
            _isFinalPlaybackItem(event.footprintId) ||
            _playbackController.state.speed == TravelPlaybackSpeed.half ||
            _playbackController.state.speed == TravelPlaybackSpeed.normal) {
          _announceNextAutomaticImmediately = false;
          _announcePlaybackNow(label);
        } else {
          _queueFastPlaybackAnnouncement(event, label);
        }
      case TravelPlaybackUiEventType.manualSelectionPresented:
        final label = _playbackItemAnnouncement(event.footprintId);
        if (label != null) _announcePlaybackNow(label);
      case TravelPlaybackUiEventType.playbackCompleted:
        final item = _playbackItemAnnouncement(event.footprintId);
        _announcePlaybackNow(
          item == null ? '回放已完成' : '回放已完成，$item',
        );
      case TravelPlaybackUiEventType.playbackPaused:
        _invalidatePlaybackAnnouncements();
      case TravelPlaybackUiEventType.speedChanged:
        return;
      case TravelPlaybackUiEventType.selectionRejected:
        _invalidatePlaybackAnnouncements();
        final message = _selectionRejectedMessage(
          event.selectionRejectionReason,
        );
        if (message != null) _showPlaybackMessage(message);
        return;
      case TravelPlaybackUiEventType.cameraFailure:
        return;
      case TravelPlaybackUiEventType.sessionUnavailable:
        _invalidatePlaybackAnnouncements();
        _showPlaybackMessage('这个行程现在无法继续回放。');
    }
  }

  String? _selectionRejectedMessage(
    TravelPlaybackSelectionRejectionReason? reason,
  ) {
    return switch (reason) {
      TravelPlaybackSelectionRejectionReason.stale => null,
      TravelPlaybackSelectionRejectionReason.outsideScope ||
      TravelPlaybackSelectionRejectionReason.invalidRelationship =>
        '当前足迹不属于这次回放行程，回放已暂停。',
      TravelPlaybackSelectionRejectionReason.notFound ||
      TravelPlaybackSelectionRejectionReason.invalidCoordinate ||
      TravelPlaybackSelectionRejectionReason.navigationUnavailable ||
      TravelPlaybackSelectionRejectionReason.unknown ||
      null =>
        '当前足迹暂时无法定位，回放已暂停。',
    };
  }

  String? _playbackItemAnnouncement(String? footprintId) {
    final footprint = _footprintById(footprintId);
    final state = _playbackController.state;
    final index = state.resolveCurrentPlaybackIndex(footprintId);
    if (footprint == null || index == null || state.playableCount == 0) {
      return null;
    }
    final title =
        const FootprintCatalogService().buildItem(footprint).displayTitle;
    return '第 ${index + 1} 项，共 ${state.playableCount} 项，$title';
  }

  bool _isFinalPlaybackItem(String? footprintId) {
    final state = _playbackController.state;
    final index = state.resolveCurrentPlaybackIndex(footprintId);
    return index != null && index == state.playableCount - 1;
  }

  void _queueFastPlaybackAnnouncement(
    TravelPlaybackUiEvent event,
    String label,
  ) {
    const interval = Duration(seconds: 4);
    final now = DateTime.now();
    final last = _lastAutomaticAnnouncementAt;
    if (last == null || now.difference(last) >= interval) {
      _announcePlaybackNow(label);
      return;
    }
    _pendingAutomaticAnnouncement = _PendingPlaybackAnnouncement(
      label: label,
      playbackGeneration: event.playbackGeneration,
      playbackTripId: _playbackController.state.playbackTripId,
      epoch: _playbackAnnouncementEpoch,
    );
    _playbackAnnouncementTimer ??= Timer(
      interval - now.difference(last),
      () {
        _playbackAnnouncementTimer = null;
        final pending = _pendingAutomaticAnnouncement;
        _pendingAutomaticAnnouncement = null;
        final state = _playbackController.state;
        if (pending != null &&
            mounted &&
            !_disposing &&
            pending.epoch == _playbackAnnouncementEpoch &&
            pending.playbackGeneration == state.generation &&
            pending.playbackTripId == state.playbackTripId &&
            state.status == TravelPlaybackStatus.playing) {
          _announcePlaybackNow(pending.label);
        }
      },
    );
  }

  void _announcePlaybackNow(String label) {
    _cancelPendingPlaybackAnnouncement();
    _lastAutomaticAnnouncementAt = DateTime.now();
    setState(() {
      _playbackAnnouncement = label;
      _playbackAnnouncementSerial++;
    });
  }

  void _cancelPendingPlaybackAnnouncement() {
    _playbackAnnouncementTimer?.cancel();
    _playbackAnnouncementTimer = null;
    _pendingAutomaticAnnouncement = null;
    _playbackAnnouncementEpoch++;
  }

  void _invalidatePlaybackAnnouncements({bool updateUi = true}) {
    _cancelPendingPlaybackAnnouncement();
    _announceNextAutomaticImmediately = false;
    if (_playbackAnnouncement == null) return;
    if (updateUi && mounted && !_disposing) {
      setState(() => _playbackAnnouncement = null);
    } else {
      _playbackAnnouncement = null;
    }
  }

  Future<void> _openPoiSearch() async {
    final selection = await showModalBottomSheet<PoiSearchSelection>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const PoiSearchSheet(),
    );
    if (!mounted || selection == null) return;

    final result = selection.result;
    if (selection.action == PoiSearchAction.create) {
      await context.push(
        RouteNames.footprintCreate,
        extra: {
          'lat': result.lat,
          'lng': result.lng,
          'name': result.name,
          'place': result.place,
        },
      );
      return;
    }

    if (widget.showOnlineMap) {
      _onlineMapKey.currentState?.focusPoi(result);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('当前为足迹预览地图，已选择「${result.name}」')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final navigationState = _navigationController.state;
    final navigationResult = navigationState.navigationResult;
    final currentId = navigationResult.currentFootprintId;
    final current = _footprintById(currentId);
    final previous = _footprintById(navigationResult.previousFootprintId);
    final next = _footprintById(navigationResult.nextFootprintId);
    final playbackState = _playbackController.state;
    final hasPlaybackSession = playbackState.playbackTripId != null &&
        playbackState.status != TravelPlaybackStatus.idle &&
        playbackState.status != TravelPlaybackStatus.disposed;
    final playbackIndex = _playbackControlIndex(playbackState, currentId);
    final playbackPrevious =
        hasPlaybackSession && playbackIndex != null && playbackIndex > 0
            ? () => _playbackCoordinator.handleManualStep(
                  TravelPlaybackStepDirection.previous,
                )
            : null;
    final playbackNext = hasPlaybackSession &&
            playbackIndex != null &&
            playbackIndex < playbackState.playableCount - 1
        ? () => _playbackCoordinator.handleManualStep(
              TravelPlaybackStepDirection.next,
            )
        : null;
    if (currentId != null) _scheduleCardMeasurement();

    return Scaffold(
      appBar: AppBar(
        title: const Text('地图'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: _openPoiSearch,
            tooltip: '搜索地点',
          ),
          IconButton(
            icon: const Icon(Icons.layers_outlined),
            onPressed: () => context.push(RouteNames.mapReadiness),
            tooltip: '地图整备',
          ),
          IconButton(
            icon: const Icon(Icons.where_to_vote_outlined),
            onPressed: () => context.push(RouteNames.checkinPlaces),
            tooltip: '我打卡的地点',
          ),
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            onPressed: () => context.push(RouteNames.photoImport),
            tooltip: '导入相册',
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cardToolsReady = currentId != null && _infoCardHeight > 0;
          final safePadding = EdgeInsets.fromLTRB(
            84,
            84,
            90,
            currentId == null
                ? 40
                : _infoCardHeight + MediaQuery.paddingOf(context).bottom + 12,
          );
          return Stack(
            children: [
              Positioned.fill(
                child: widget.showOnlineMap
                    ? FootprintOnlineMap(
                        key: _onlineMapKey,
                        footprints: widget.footprints,
                        trips: widget.trips,
                        navigationState: navigationState,
                        onSelectMarker: _selectMarker,
                        onClearSelection: _closeSelection,
                        onUserGesture:
                            _playbackCoordinator.handleUserMapInteraction,
                        onSafeViewportChanged:
                            _navigationController.setCurrentOutsideSafeViewport,
                        onCameraExecutionStarted:
                            _navigationController.beginCameraExecution,
                        onCameraExecutionFailed: ({
                          required generation,
                          required footprintId,
                          required reason,
                        }) {
                          final fact =
                              _navigationController.failCameraExecutionWithFact(
                            generation: generation,
                            footprintId: footprintId,
                            reason: reason,
                          );
                          _playbackCoordinator.handleCameraFailure(fact);
                          return fact;
                        },
                        onCameraComplete: ({
                          required generation,
                          required footprintId,
                          required kind,
                        }) {
                          final fact =
                              _navigationController.completeCameraWithFact(
                            generation: generation,
                            footprintId: footprintId,
                            kind: kind,
                          );
                          _playbackCoordinator.handleCameraStable(fact);
                          return fact;
                        },
                        safePadding: safePadding,
                        notice: widget.notice,
                        includeTileLayer: widget.includeOnlineTileLayer,
                        onMapReadyObserved: _playbackCoordinator.handleMapReady,
                      )
                    : FootprintPreviewMap(
                        footprints: widget.footprints,
                        trips: widget.trips,
                        navigationResult: navigationResult,
                        reduceMotion: navigationState.reduceMotion,
                        onSelectMarker: _selectMarker,
                        onClearSelection: _closeSelection,
                        notice: widget.notice,
                      ),
              ),
              if (currentId == null || cardToolsReady)
                Positioned(
                  right: 12,
                  top: currentId == null ? 76 : null,
                  bottom: currentId == null ? null : _infoCardHeight + 12,
                  child: _MapToolTray(
                    footprints: widget.footprints,
                    settings: widget.settings,
                    playbackStatus: playbackState.status,
                    onPlayback: _handlePlaybackEntry,
                    horizontal: currentId != null,
                  ),
                ),
              if (currentId == null || cardToolsReady)
                Positioned(
                  left: currentId == null ? null : 220,
                  right: currentId == null ? 12 : null,
                  bottom: currentId == null ? 54 : _infoCardHeight + 84,
                  child: FloatingActionButton(
                    key: const ValueKey('map_add_footprint'),
                    heroTag: 'map_add',
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textOnPrimary,
                    onPressed: () => context.push(RouteNames.footprintCreate),
                    child: const Icon(Icons.add_location_alt_outlined),
                  ),
                ),
              if (currentId != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SizedBox(
                    key: _infoCardKey,
                    child: FootprintInfoCard(
                      footprint: current,
                      navigationResult: navigationResult,
                      linkedPhotos: _linkedPhotos(current),
                      previousTitle: previous == null
                          ? null
                          : const FootprintCatalogService()
                              .buildItem(previous)
                              .displayTitle,
                      nextTitle: next == null
                          ? null
                          : const FootprintCatalogService()
                              .buildItem(next)
                              .displayTitle,
                      tripLabel: _tripLabelFor(current),
                      playbackHeader: hasPlaybackSession
                          ? TravelPlaybackControls(
                              state: playbackState,
                              navigationCurrentId: currentId,
                              tripTitle:
                                  _tripTitle(playbackState.playbackTripId),
                              onPrevious: playbackPrevious,
                              onTogglePlayback: _togglePlayback,
                              onNext: playbackNext,
                              onStop: _stopPlayback,
                              onSpeedChanged:
                                  _playbackCoordinator.setPlaybackSpeed,
                              onClose: _closeSelection,
                            )
                          : null,
                      onPlaybackPrevious:
                          hasPlaybackSession ? playbackPrevious : null,
                      onPlaybackToggle:
                          hasPlaybackSession ? _togglePlayback : null,
                      onPlaybackNext: hasPlaybackSession ? playbackNext : null,
                      onPlaybackStop: hasPlaybackSession ? _stopPlayback : null,
                      onPrevious: navigationResult.previousFootprintId == null
                          ? null
                          : () => _playbackCoordinator.handleManualStep(
                                TravelPlaybackStepDirection.previous,
                              ),
                      onNext: navigationResult.nextFootprintId == null
                          ? null
                          : () => _playbackCoordinator.handleManualStep(
                                TravelPlaybackStepDirection.next,
                              ),
                      onReturnToCurrent: navigationState
                              .isCurrentFootprintOutsideSafeViewport
                          ? _playbackCoordinator.handleReturnToCurrentRequested
                          : null,
                      onClose: _closeSelection,
                      onRetry: _reconcileData,
                    ),
                  ),
                ),
              if (_playbackAnnouncement != null)
                Positioned(
                  left: 0,
                  top: 0,
                  child: Semantics(
                    key: ValueKey(
                      'playback_announcement_$_playbackAnnouncementSerial',
                    ),
                    liveRegion: true,
                    label: _playbackAnnouncement!,
                    child: const SizedBox.shrink(),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class FootprintOnlineMap extends StatefulWidget {
  const FootprintOnlineMap({
    super.key,
    required this.footprints,
    required this.trips,
    required this.navigationState,
    required this.onSelectMarker,
    required this.onClearSelection,
    required this.onUserGesture,
    required this.onSafeViewportChanged,
    required this.onCameraExecutionStarted,
    required this.onCameraExecutionFailed,
    required this.onCameraComplete,
    required this.safePadding,
    required this.notice,
    this.includeTileLayer = true,
    this.onMapEventObserved,
    this.onMapReadyObserved,
  });

  final List<Footprint> footprints;
  final List<Trip> trips;
  final FootprintMapNavigationState navigationState;
  final ValueChanged<String> onSelectMarker;
  final VoidCallback onClearSelection;
  final VoidCallback onUserGesture;
  final ValueChanged<bool> onSafeViewportChanged;
  final bool Function(FootprintMapCameraTarget target) onCameraExecutionStarted;
  final FootprintMapCameraFailureFact? Function({
    required int generation,
    required String footprintId,
    required FootprintMapCameraFailureReason reason,
  }) onCameraExecutionFailed;
  final FootprintMapCameraStableFact? Function({
    required int generation,
    required String footprintId,
    required FootprintMapCameraStableKind kind,
  }) onCameraComplete;
  final EdgeInsets safePadding;
  final String notice;
  final bool includeTileLayer;
  final ValueChanged<MapEvent>? onMapEventObserved;
  final VoidCallback? onMapReadyObserved;

  @override
  State<FootprintOnlineMap> createState() => FootprintOnlineMapState();
}

class FootprintOnlineMapState extends State<FootprintOnlineMap>
    with SingleTickerProviderStateMixin {
  final MapController _mapController = MapController();
  final Set<String> _loadedTileKeys = <String>{};
  Timer? _tileLoadingTimer;
  Timer? _gestureBurstTimer;
  late final AnimationController _cameraAnimationController;
  Animation<LatLng>? _cameraCenterAnimation;
  Animation<double>? _cameraZoomAnimation;
  Animation<Offset>? _cameraOffsetAnimation;
  FootprintMapCameraTarget? _executingCameraTarget;
  var _cameraMoveAccepted = false;
  var _mapReady = false;
  var _locating = false;
  var _tileFailureCount = 0;
  var _tileRetrySeed = 0;
  var _tileSourceIndex = 0;
  var _showTileError = false;
  LatLng? _currentLocation;
  PoiSearchResult? _selectedPoi;

  MapController get debugMapController => _mapController;
  bool get debugCameraAnimating => _cameraAnimationController.isAnimating;
  FootprintMapCameraTarget? get debugExecutingCameraTarget =>
      _executingCameraTarget;
  bool get debugMapReady => _mapReady;
  Rect get debugSafeViewport =>
      _safeViewport(_mapController.camera.nonRotatedSize);

  @override
  void initState() {
    super.initState();
    _cameraAnimationController = AnimationController(
      vsync: this,
      duration: FootprintMapNavigationController.cameraAnimationDuration,
    )..addListener(_tickCameraAnimation);
  }

  List<String> get _tileSources {
    final values = <String>[
      AppConstants.openMapTileUrl,
      AppConstants.openMapFallbackTileUrl,
    ];
    return values
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList();
  }

  String get _tileUrlTemplate {
    final sources = _tileSources;
    final safeIndex = _tileSourceIndex.clamp(0, sources.length - 1).toInt();
    return sources[safeIndex];
  }

  String? get _fallbackTileUrlTemplate {
    final sources = _tileSources;
    if (sources.length < 2) return null;
    return sources[(_tileSourceIndex + 1) % sources.length];
  }

  String get _notice {
    if (_showTileError) {
      return '底图瓦片暂未加载成功，已保留本地足迹路线；可点重试切换备用源。';
    }
    if (_loadedTileKeys.isEmpty) {
      return '正在加载在线开放底图；足迹点和路线已可先查看。';
    }
    return widget.notice;
  }

  List<Footprint> get _validFootprints =>
      mapMarkerFootprints(widget.footprints);

  @override
  void didUpdateWidget(covariant FootprintOnlineMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.navigationState.cameraGeneration !=
        oldWidget.navigationState.cameraGeneration) {
      _stopCameraAnimation();
    }
    final target = widget.navigationState.readyCameraTarget;
    if (target != null &&
        target.generation !=
            oldWidget.navigationState.readyCameraTarget?.generation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _executeCameraTarget(target);
      });
    } else if (widget.safePadding != oldWidget.safePadding ||
        widget.navigationState.currentFootprintId !=
            oldWidget.navigationState.currentFootprintId ||
        _currentCoordinatesChanged(oldWidget)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportCurrentOutsideSafeViewport();
      });
    }
  }

  bool _currentCoordinatesChanged(FootprintOnlineMap oldWidget) {
    final id = widget.navigationState.currentFootprintId;
    if (id == null || id != oldWidget.navigationState.currentFootprintId) {
      return false;
    }
    Footprint? previous;
    Footprint? current;
    for (final footprint in oldWidget.footprints) {
      if (footprint.id == id) previous = footprint;
    }
    for (final footprint in widget.footprints) {
      if (footprint.id == id) current = footprint;
    }
    return previous?.lat != current?.lat || previous?.lng != current?.lng;
  }

  @override
  void dispose() {
    _tileLoadingTimer?.cancel();
    _gestureBurstTimer?.cancel();
    _cameraAnimationController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  Footprint? _selectedFootprint() {
    for (final item in _validFootprints) {
      if (item.id == widget.navigationState.currentFootprintId) return item;
    }
    return null;
  }

  List<FootprintRouteGroup> _routeGroups() {
    final scope = widget.navigationState.navigationResult.scope;
    return mapFootprintRouteGroups(
      footprints: widget.footprints,
      trips: widget.trips,
      tripId:
          scope.kind == FootprintNavigationScopeKind.trip ? scope.tripId : null,
    );
  }

  void focusPoi(PoiSearchResult poi) {
    final point = LatLng(poi.lat, poi.lng);
    _stopCameraAnimation();
    setState(() {
      _selectedPoi = poi;
    });
    widget.onClearSelection();
    if (_mapReady) {
      _mapController.move(point, 15);
    }
  }

  CameraFit? _initialFit() {
    if (widget.navigationState.currentFootprintId != null ||
        _validFootprints.length < 2) {
      return null;
    }
    return CameraFit.coordinates(
      coordinates: [
        for (final item in _validFootprints) LatLng(item.lat, item.lng),
      ],
      padding: widget.safePadding,
      maxZoom: 13,
      minZoom: 2,
    );
  }

  void _executeCameraTarget(FootprintMapCameraTarget target) {
    if (!_mapReady ||
        !mounted ||
        widget.navigationState.mapMode != FootprintMapMode.online ||
        target.generation != widget.navigationState.cameraGeneration ||
        target.footprintId != widget.navigationState.currentFootprintId ||
        widget.navigationState.lifecycle != FootprintMapLifecycle.active) {
      return;
    }
    if (!widget.onCameraExecutionStarted(target)) return;
    _stopCameraAnimation();
    final camera = _mapController.camera;
    final point = LatLng(target.lat, target.lng);
    final safeRect = _safeViewport(camera.nonRotatedSize);
    final markerOffset = camera.latLngToScreenOffset(point);
    if (safeRect.contains(markerOffset) && camera.zoom >= 12) {
      widget.onCameraComplete(
        generation: target.generation,
        footprintId: target.footprintId,
        kind: FootprintMapCameraStableKind.alreadyInsideSafeViewport,
      );
      return;
    }

    final targetZoom = camera.zoom < 12 ? target.targetZoom : camera.zoom;
    final mapCenter = camera.nonRotatedSize.center(Offset.zero);
    final safeCenter = safeRect.center;
    final finalOffset = safeCenter - mapCenter;
    final projectedDistance =
        (camera.projectAtZoom(point) - camera.projectAtZoom(camera.center))
            .distance;
    final farThreshold = camera.nonRotatedSize.longestSide.isFinite
        ? camera.nonRotatedSize.longestSide * 2
        : 0;
    final useImmediateMove = widget.navigationState.reduceMotion ||
        farThreshold <= 0 ||
        projectedDistance > farThreshold;

    _executingCameraTarget = target;
    _cameraMoveAccepted = false;
    if (useImmediateMove) {
      final accepted = _mapController.move(
        point,
        targetZoom,
        offset: finalOffset,
        id: 'footprint-camera-${target.generation}',
      );
      _executingCameraTarget = null;
      if (accepted) {
        widget.onCameraComplete(
          generation: target.generation,
          footprintId: target.footprintId,
          kind: FootprintMapCameraStableKind.immediateMove,
        );
      } else {
        widget.onCameraExecutionFailed(
          generation: target.generation,
          footprintId: target.footprintId,
          reason: FootprintMapCameraFailureReason.moveRejected,
        );
      }
      return;
    }

    final curve = CurvedAnimation(
      parent: _cameraAnimationController,
      curve: Curves.easeOutCubic,
    );
    _cameraCenterAnimation = LatLngTween(
      begin: camera.center,
      end: point,
    ).animate(curve);
    _cameraZoomAnimation = Tween<double>(
      begin: camera.zoom,
      end: targetZoom,
    ).animate(curve);
    _cameraOffsetAnimation = Tween<Offset>(
      begin: Offset.zero,
      end: finalOffset,
    ).animate(curve);
    _cameraAnimationController.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted ||
          _cameraAnimationController.status != AnimationStatus.completed) {
        return;
      }
      final completedTarget = _executingCameraTarget;
      _executingCameraTarget = null;
      if (completedTarget == null) return;
      if (_cameraMoveAccepted) {
        widget.onCameraComplete(
          generation: completedTarget.generation,
          footprintId: completedTarget.footprintId,
          kind: FootprintMapCameraStableKind.cameraAnimated,
        );
      } else {
        widget.onCameraExecutionFailed(
          generation: completedTarget.generation,
          footprintId: completedTarget.footprintId,
          reason:
              FootprintMapCameraFailureReason.animationProducedNoAcceptedMove,
        );
      }
    });
  }

  void _tickCameraAnimation() {
    final center = _cameraCenterAnimation?.value;
    final zoom = _cameraZoomAnimation?.value;
    final offset = _cameraOffsetAnimation?.value;
    final target = _executingCameraTarget;
    if (!_mapReady ||
        center == null ||
        zoom == null ||
        offset == null ||
        target == null) {
      return;
    }
    _cameraMoveAccepted = _mapController.move(
          center,
          zoom,
          offset: offset,
          id: 'footprint-camera-${target.generation}',
        ) ||
        _cameraMoveAccepted;
  }

  void _stopCameraAnimation() {
    if (_cameraAnimationController.isAnimating) {
      _cameraAnimationController.stop();
    }
    _cameraCenterAnimation = null;
    _cameraZoomAnimation = null;
    _cameraOffsetAnimation = null;
    _executingCameraTarget = null;
    _cameraMoveAccepted = false;
  }

  Rect _safeViewport(Size size) {
    final width = (size.width - widget.safePadding.horizontal)
        .clamp(1.0, double.infinity)
        .toDouble();
    final height = (size.height - widget.safePadding.vertical)
        .clamp(1.0, double.infinity)
        .toDouble();
    return Rect.fromLTWH(
      widget.safePadding.left.clamp(0, size.width).toDouble(),
      widget.safePadding.top.clamp(0, size.height).toDouble(),
      width,
      height,
    );
  }

  void _reportCurrentOutsideSafeViewport() {
    if (!_mapReady) return;
    final selected = _selectedFootprint();
    if (selected == null) {
      widget.onSafeViewportChanged(false);
      return;
    }
    final camera = _mapController.camera;
    final outside = !_safeViewport(camera.nonRotatedSize).contains(
      camera.latLngToScreenOffset(LatLng(selected.lat, selected.lng)),
    );
    widget.onSafeViewportChanged(outside);
  }

  void _handleMapEvent(MapEvent event) {
    widget.onMapEventObserved?.call(event);
    if (!_isUserCameraEvent(event.source)) return;
    _stopCameraAnimation();
    if (_gestureBurstTimer == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onUserGesture();
      });
    }
    _gestureBurstTimer?.cancel();
    _gestureBurstTimer = Timer(const Duration(milliseconds: 120), () {
      _gestureBurstTimer = null;
      if (mounted) _reportCurrentOutsideSafeViewport();
    });
  }

  bool _isUserCameraEvent(MapEventSource source) {
    return switch (source) {
      MapEventSource.dragStart ||
      MapEventSource.onDrag ||
      MapEventSource.dragEnd ||
      MapEventSource.multiFingerGestureStart ||
      MapEventSource.onMultiFinger ||
      MapEventSource.multiFingerEnd ||
      MapEventSource.flingAnimationController ||
      MapEventSource.doubleTap ||
      MapEventSource.doubleTapHold ||
      MapEventSource.doubleTapZoomAnimationController ||
      MapEventSource.scrollWheel ||
      MapEventSource.cursorKeyboardRotation ||
      MapEventSource.keyboard =>
        true,
      _ => false,
    };
  }

  LatLng _initialCenter() {
    final selected = _selectedFootprint();
    if (selected != null) return LatLng(selected.lat, selected.lng);
    if (_validFootprints.isNotEmpty) {
      final first = _validFootprints.first;
      return LatLng(first.lat, first.lng);
    }
    return const LatLng(
      AppConstants.defaultMapCenterLat,
      AppConstants.defaultMapCenterLng,
    );
  }

  void _handleTileError() {
    _tileFailureCount += 1;
    if (_tileFailureCount < 3 || !mounted || _showTileError) return;
    setState(() => _showTileError = true);
  }

  void _retryTiles() {
    final sources = _tileSources;
    setState(() {
      if (sources.length > 1) {
        _tileSourceIndex = (_tileSourceIndex + 1) % sources.length;
      }
      _tileFailureCount = 0;
      _loadedTileKeys.clear();
      _showTileError = false;
      _tileRetrySeed += 1;
    });
    _startTileWatchdog();
  }

  void _startTileWatchdog() {
    _tileLoadingTimer?.cancel();
    _tileLoadingTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || _loadedTileKeys.isNotEmpty || _showTileError) return;
      setState(() => _showTileError = true);
    });
  }

  Widget _trackTile(BuildContext context, Widget tileWidget, TileImage tile) {
    if (tile.loadFinishedAt != null && !tile.loadError) {
      final key = tile.coordinates.toString();
      if (!_loadedTileKeys.contains(key)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _loadedTileKeys.contains(key)) return;
          setState(() {
            _loadedTileKeys.add(key);
            _showTileError = false;
          });
        });
      }
    }
    return tileWidget;
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    _stopCameraAnimation();
    widget.onUserGesture();
    final camera = _mapController.camera;
    _mapController.move(
      camera.center,
      (camera.zoom + delta).clamp(2, 18).toDouble(),
    );
  }

  void _fitFootprints() {
    if (!_mapReady) return;
    _stopCameraAnimation();
    widget.onUserGesture();
    final points = [
      for (final item in _validFootprints) LatLng(item.lat, item.lng),
    ];
    if (points.length > 1) {
      _mapController.fitCamera(
        CameraFit.coordinates(
          coordinates: points,
          padding: widget.safePadding,
          maxZoom: 13,
          minZoom: 2,
        ),
      );
      return;
    }
    if (points.length == 1) {
      _mapController.move(points.first, 13);
      return;
    }
    _mapController.move(
      const LatLng(
        AppConstants.defaultMapCenterLat,
        AppConstants.defaultMapCenterLng,
      ),
      AppConstants.defaultMapZoom,
    );
  }

  Future<void> _locateMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final position = await LocationService.instance.getCurrentPosition();
      if (!mounted) return;
      if (position == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未获得定位权限，请检查浏览器或系统设置')),
        );
        return;
      }
      final point = LatLng(position.latitude, position.longitude);
      setState(() => _currentLocation = point);
      if (_mapReady) {
        _stopCameraAnimation();
        widget.onUserGesture();
        _mapController.move(point, 14);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂时无法获取当前位置')),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _showCreateSheet(LatLng point) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _MapSheetScaffold(
        title: '在这里打卡',
        icon: Icons.add_location_alt_outlined,
        children: [
          const Text('已选择地图位置，可直接创建足迹并补充地点名称、类型和笔记。'),
          const SizedBox(height: 12),
          _MapInfoRow(
            label: '坐标',
            value:
                '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(sheetContext);
              context.push(
                RouteNames.footprintCreate,
                extra: {'lat': point.latitude, 'lng': point.longitude},
              );
            },
            icon: const Icon(Icons.where_to_vote_outlined),
            label: const Text('创建打卡地点'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final routeGroups = _routeGroups();
    final selected = _selectedFootprint();
    final systemBottom = MediaQuery.paddingOf(context).bottom;
    final cardControlsReady =
        widget.navigationState.currentFootprintId != null &&
            widget.safePadding.bottom > systemBottom + 13;
    final initialZoom = selected != null
        ? 14.0
        : _validFootprints.length == 1
            ? 13.0
            : AppConstants.defaultMapZoom;

    return Stack(
      children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _initialCenter(),
              initialZoom: initialZoom,
              initialCameraFit: _initialFit(),
              minZoom: 2,
              maxZoom: 18,
              backgroundColor: AppColors.memoryMapTint,
              keepAlive: true,
              onMapReady: () {
                setState(() => _mapReady = true);
                if (widget.includeTileLayer) _startTileWatchdog();
                widget.onMapReadyObserved?.call();
                final target = widget.navigationState.readyCameraTarget;
                if (target != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _executeCameraTarget(target);
                  });
                } else {
                  _reportCurrentOutsideSafeViewport();
                }
              },
              onTap: (_, __) {
                widget.onClearSelection();
                if (_selectedPoi != null) {
                  setState(() => _selectedPoi = null);
                }
              },
              onMapEvent: _handleMapEvent,
              onSecondaryTap: (_, point) => _showCreateSheet(point),
              onLongPress: (_, point) => _showCreateSheet(point),
            ),
            children: [
              if (widget.includeTileLayer)
                TileLayer(
                  key: ValueKey(_tileRetrySeed),
                  urlTemplate: _tileUrlTemplate,
                  fallbackUrl: _fallbackTileUrlTemplate,
                  userAgentPackageName: 'com.travel.mate.travel_mate',
                  maxNativeZoom: 19,
                  errorTileCallback: (_, __, ___) => _handleTileError(),
                  tileBuilder: _trackTile,
                ),
              if (routeGroups.any((group) => group.footprints.length > 1))
                PolylineLayer(
                  polylines: [
                    for (final group in routeGroups)
                      if (group.footprints.length > 1)
                        Polyline(
                          points: [
                            for (final item in group.footprints)
                              LatLng(item.lat, item.lng),
                          ],
                          color: AppColors.surface,
                          strokeWidth: 6,
                        ),
                    for (final group in routeGroups)
                      if (group.footprints.length > 1)
                        Polyline(
                          points: [
                            for (final item in group.footprints)
                              LatLng(item.lat, item.lng),
                          ],
                          color: AppColors.memoryRoute,
                          strokeWidth: 3,
                        ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  for (final item in _validFootprints)
                    Marker(
                      point: LatLng(item.lat, item.lng),
                      width: 52,
                      height: 52,
                      child: Center(
                        child: FootprintMapMarker(
                          footprint: item,
                          selected: item.id ==
                              widget.navigationState.currentFootprintId,
                          reduceMotion: widget.navigationState.reduceMotion,
                          onTap: () => widget.onSelectMarker(item.id),
                        ),
                      ),
                    ),
                  if (_currentLocation != null)
                    Marker(
                      point: _currentLocation!,
                      width: 28,
                      height: 28,
                      child: const _CurrentLocationMarker(),
                    ),
                  if (_selectedPoi != null)
                    Marker(
                      point: LatLng(_selectedPoi!.lat, _selectedPoi!.lng),
                      width: 44,
                      height: 44,
                      child: const _PoiSearchMarker(),
                    ),
                ],
              ),
              RichAttributionWidget(
                showFlutterMapAttribution: false,
                attributions: [
                  TextSourceAttribution(
                    'OpenStreetMap contributors',
                    onTap: () => launchUrl(
                      Uri.parse('https://www.openstreetmap.org/copyright'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Positioned(
          left: 16,
          top: 16,
          right: 16,
          child: _PreviewNotice(
            notice: _notice,
            count: _validFootprints.length,
            preview: false,
          ),
        ),
        Positioned(
          left: 12,
          top: cardControlsReady ? null : 82,
          bottom: cardControlsReady
              ? widget.safePadding.bottom - systemBottom + 72
              : null,
          child: _MapNavigationControls(
            locating: _locating,
            onZoomIn: () => _zoomBy(1),
            onZoomOut: () => _zoomBy(-1),
            onFit: _fitFootprints,
            onLocate: _locateMe,
            horizontal: cardControlsReady,
          ),
        ),
        if (_validFootprints.isEmpty && _selectedPoi == null)
          const Positioned(
            left: 16,
            right: 84,
            bottom: 34,
            child: _OnlineMapEmptyPrompt(),
          ),
        if (_showTileError)
          Positioned(
            left: 16,
            right: 84,
            bottom: _validFootprints.isEmpty ? 152 : 34,
            child: _TileErrorBanner(onRetry: _retryTiles),
          ),
        if (_selectedPoi != null)
          Positioned(
            left: 16,
            right: 84,
            bottom: _showTileError ? 112 : 34,
            child: _PoiSearchCard(
              poi: _selectedPoi!,
              onCreate: () => context.push(
                RouteNames.footprintCreate,
                extra: {
                  'lat': _selectedPoi!.lat,
                  'lng': _selectedPoi!.lng,
                  'name': _selectedPoi!.name,
                  'place': _selectedPoi!.place,
                },
              ),
              onClose: () => setState(() => _selectedPoi = null),
            ),
          ),
      ],
    );
  }
}

class _PoiSearchMarker extends StatelessWidget {
  const _PoiSearchMarker();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.accent, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: const Icon(
        Icons.travel_explore,
        color: AppColors.accent,
        size: 22,
      ),
    );
  }
}

class _PoiSearchCard extends StatelessWidget {
  const _PoiSearchCard({
    required this.poi,
    required this.onCreate,
    required this.onClose,
  });

  final PoiSearchResult poi;
  final VoidCallback onCreate;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            const Icon(Icons.travel_explore, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    poi.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    poi.address,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onCreate,
              icon: const Icon(Icons.add_location_alt_outlined),
              tooltip: '创建足迹',
            ),
            IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close),
              tooltip: '关闭',
            ),
          ],
        ),
      ),
    );
  }
}

class _MapNavigationControls extends StatelessWidget {
  const _MapNavigationControls({
    required this.locating,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
    required this.onLocate,
    this.horizontal = false,
  });

  final bool locating;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final VoidCallback onLocate;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      child: Flex(
        direction: horizontal ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const ValueKey('map_zoom_in'),
            onPressed: onZoomIn,
            icon: const Icon(Icons.add),
            tooltip: '放大地图',
          ),
          _MapControlDivider(horizontal: horizontal),
          IconButton(
            key: const ValueKey('map_zoom_out'),
            onPressed: onZoomOut,
            icon: const Icon(Icons.remove),
            tooltip: '缩小地图',
          ),
          _MapControlDivider(horizontal: horizontal),
          IconButton(
            key: const ValueKey('map_fit_footprints'),
            onPressed: onFit,
            icon: const Icon(Icons.center_focus_strong_outlined),
            tooltip: '查看全部足迹',
          ),
          _MapControlDivider(horizontal: horizontal),
          IconButton(
            key: const ValueKey('map_locate_me'),
            onPressed: locating ? null : onLocate,
            icon: locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.my_location),
            tooltip: '定位到我',
          ),
        ],
      ),
    );
  }
}

class _MapControlDivider extends StatelessWidget {
  const _MapControlDivider({required this.horizontal});

  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    return horizontal
        ? const SizedBox(height: 32, child: VerticalDivider(width: 1))
        : const SizedBox(width: 32, child: Divider(height: 1));
  }
}

class _CurrentLocationMarker extends StatelessWidget {
  const _CurrentLocationMarker();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.22),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Container(
        width: 13,
        height: 13,
        decoration: BoxDecoration(
          color: AppColors.info,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.surface, width: 2),
        ),
      ),
    );
  }
}

class _OnlineMapEmptyPrompt extends StatelessWidget {
  const _OnlineMapEmptyPrompt();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(
              Icons.add_photo_alternate_outlined,
              color: AppColors.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '地图已经就绪',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '导入照片，或长按地图创建第一个打卡点。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => context.push(RouteNames.photoImport),
              icon: const Icon(Icons.photo_library_outlined),
              tooltip: '导入照片',
            ),
          ],
        ),
      ),
    );
  }
}

class _TileErrorBanner extends StatelessWidget {
  const _TileErrorBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined, color: AppColors.error),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('底图连接不稳定，已保留本地足迹图层。'),
            ),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}

class FootprintPreviewMap extends StatelessWidget {
  const FootprintPreviewMap({
    super.key,
    required this.footprints,
    required this.trips,
    required this.navigationResult,
    required this.reduceMotion,
    required this.onSelectMarker,
    required this.onClearSelection,
    required this.notice,
  });

  final List<Footprint> footprints;
  final List<Trip> trips;
  final FootprintNavigationResult navigationResult;
  final bool reduceMotion;
  final ValueChanged<String> onSelectMarker;
  final VoidCallback onClearSelection;
  final String notice;

  @override
  Widget build(BuildContext context) {
    final validFootprints = mapMarkerFootprints(footprints);
    if (validFootprints.isEmpty) {
      return Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: const CustomPaint(
                painter: _PreviewMapPainter(routePointGroups: []),
              ),
            ),
          ),
          Positioned.fill(
            child: EmptyView(
              icon: Icons.add_photo_alternate_outlined,
              title: '把照片变成足迹地图',
              subtitle: '$notice\n导入带定位的照片后，系统会按地点生成圆点和路线。',
              action: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.push(RouteNames.photoImport),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('导入照片'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => context.push(RouteNames.footprintCreate),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('手动添加地点'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final bounds = _PreviewBounds.from(validFootprints);
    final routeGroups = mapFootprintRouteGroups(
      footprints: footprints,
      trips: trips,
      tripId: navigationResult.scope.kind == FootprintNavigationScopeKind.trip
          ? navigationResult.scope.tripId
          : null,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClearSelection,
      child: Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            final points = [
              for (final fp in validFootprints) bounds.positionOf(fp, size),
            ];
            final routePointGroups = [
              for (final group in routeGroups)
                [
                  for (final fp in group.footprints)
                    bounds.positionOf(fp, size),
                ],
            ];
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _PreviewMapPainter(
                      routePointGroups: routePointGroups,
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  top: 16,
                  right: 16,
                  child: _PreviewNotice(
                    notice: notice,
                    count: validFootprints.length,
                    preview: true,
                  ),
                ),
                for (var i = 0; i < validFootprints.length; i++)
                  Positioned(
                    left: points[i].dx - 24,
                    top: points[i].dy - 24,
                    child: FootprintMapMarker(
                      footprint: validFootprints[i],
                      selected: validFootprints[i].id ==
                          navigationResult.currentFootprintId,
                      reduceMotion: reduceMotion,
                      onTap: () => onSelectMarker(validFootprints[i].id),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PreviewNotice extends StatelessWidget {
  const _PreviewNotice({
    required this.notice,
    required this.count,
    required this.preview,
  });

  final String notice;
  final int count;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              preview ? Icons.map_outlined : Icons.public,
              color: AppColors.primary,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    preview ? '预览地图 · $notice' : notice,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  FootprintRouteDisclaimer(
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$count 个足迹',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapToolTray extends StatelessWidget {
  const _MapToolTray({
    required this.footprints,
    required this.settings,
    required this.playbackStatus,
    required this.onPlayback,
    this.horizontal = false,
  });

  final List<Footprint> footprints;
  final AdminSettings settings;
  final TravelPlaybackStatus playbackStatus;
  final VoidCallback onPlayback;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Flex(
          direction: horizontal ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          children: [
            _MapToolButton(
              key: const ValueKey('travel_playback_entry'),
              icon: switch (playbackStatus) {
                TravelPlaybackStatus.paused => Icons.pause_circle_outline,
                TravelPlaybackStatus.completed => Icons.replay_circle_filled,
                TravelPlaybackStatus.preparing ||
                TravelPlaybackStatus.playing =>
                  Icons.play_circle_fill,
                TravelPlaybackStatus.idle ||
                TravelPlaybackStatus.disposed =>
                  Icons.play_circle_outline,
              },
              label: '回放',
              semanticsLabel: '行程回放',
              active: playbackStatus != TravelPlaybackStatus.idle &&
                  playbackStatus != TravelPlaybackStatus.disposed,
              onTap: onPlayback,
              compact: horizontal,
            ),
            _MapToolButton(
              key: const ValueKey('map_tool_checkin'),
              icon: Icons.where_to_vote_outlined,
              label: '打卡',
              onTap: () => context.push(RouteNames.checkinPlaces),
              compact: horizontal,
            ),
            _MapToolButton(
              key: const ValueKey('map_tool_offline'),
              icon: Icons.offline_pin_outlined,
              label: '离线',
              onTap: () => _showOfflineSheet(context, settings),
              compact: horizontal,
            ),
            _MapToolButton(
              key: const ValueKey('map_tool_weather'),
              icon: Icons.wb_sunny_outlined,
              label: '天气',
              onTap: () => _showWeatherSheet(context, footprints),
              compact: horizontal,
            ),
            _MapToolButton(
              key: const ValueKey('map_tool_scenic'),
              icon: Icons.attractions_outlined,
              label: '景点',
              onTap: () => _showScenicSheet(context, footprints),
              compact: horizontal,
            ),
          ],
        ),
      ),
    );
  }

  void _showOfflineSheet(BuildContext context, AdminSettings settings) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _OfflineMapStatusSheet(settings: settings),
    );
  }

  void _showWeatherSheet(BuildContext context, List<Footprint> footprints) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _WeatherLayerSheet(footprints: footprints),
    );
  }

  void _showScenicSheet(BuildContext context, List<Footprint> footprints) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _ScenicSpotSheet(footprints: footprints),
    );
  }
}

class _MapToolButton extends StatelessWidget {
  const _MapToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticsLabel,
    this.active = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? semanticsLabel;
  final bool active;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticsLabel ?? label,
      child: ExcludeSemantics(
        child: Tooltip(
          message: semanticsLabel ?? label,
          child: SizedBox(
            width: compact ? 48 : 54,
            height: compact ? 48 : null,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: compact
                    ? Icon(
                        icon,
                        color: active ? AppColors.accent : AppColors.primary,
                        size: 20,
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              icon,
                              color:
                                  active ? AppColors.accent : AppColors.primary,
                              size: 20,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineMapStatusSheet extends StatelessWidget {
  const _OfflineMapStatusSheet({required this.settings});

  final AdminSettings settings;

  @override
  Widget build(BuildContext context) {
    return _MapSheetScaffold(
      title: '离线地图备份',
      icon: Icons.offline_pin_outlined,
      children: [
        _MapInfoRow(
          label: '当前模式',
          value: settings.mapMode.label,
        ),
        _MapInfoRow(
          label: '离线包',
          value: settings.offlinePackName ?? '未导入开放离线底图',
        ),
        if (settings.hasOfflinePack)
          _MapInfoRow(
            label: '包格式',
            value: settings.offlinePackFormat.label,
          ),
        if (settings.hasOfflinePack)
          _MapInfoRow(
            label: '路径/来源',
            value: settings.offlinePackPath ?? '未记录路径',
          ),
        _MapInfoRow(
          label: '状态',
          value: settings.offlinePackStatus,
        ),
        if (settings.offlinePackCheckedAt != null)
          _MapInfoRow(
            label: '最近登记',
            value: _formatDateTime(settings.offlinePackCheckedAt!),
          ),
        const SizedBox(height: 14),
        const Text(
          '可落地方案：优先做开放离线底图包，选择或登记 MBTiles、PMTiles、合规离线瓦片压缩包；无离线包时继续使用当前足迹预览地图。高德、Google、Apple 不作为 Web/跨平台离线瓦片下载来源。',
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.check),
                label: const Text('知道了'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  context.push(RouteNames.mapReadiness);
                },
                icon: const Icon(Icons.layers_outlined),
                label: const Text('地图整备'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    String two(int item) => item.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}

class _WeatherLayerSheet extends StatelessWidget {
  const _WeatherLayerSheet({required this.footprints});

  final List<Footprint> footprints;

  @override
  Widget build(BuildContext context) {
    final latest = footprints.isEmpty ? null : footprints.first;
    final city = latest?.city ?? latest?.country ?? '最近打卡地';
    return _MapSheetScaffold(
      title: '天气信息层',
      icon: Icons.wb_sunny_outlined,
      children: [
        _MapInfoRow(label: '显示位置', value: city),
        const _MapInfoRow(label: '当前状态', value: '本地预览，未接入实时天气 API'),
        const SizedBox(height: 14),
        const Text(
          '建议方向：在线地图模式接入城市天气 API，根据当前视野或选中足迹展示天气；离线模式保留最近一次天气快照，并明确标注更新时间。',
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.layers_outlined),
          label: const Text('先作为信息层保留'),
        ),
      ],
    );
  }
}

class _ScenicSpotSheet extends StatelessWidget {
  const _ScenicSpotSheet({required this.footprints});

  final List<Footprint> footprints;

  @override
  Widget build(BuildContext context) {
    final attractions = footprints
        .where((item) => item.type == FootprintType.attraction)
        .take(5)
        .toList();
    return _MapSheetScaffold(
      title: '景点信息层',
      icon: Icons.attractions_outlined,
      children: [
        if (attractions.isEmpty)
          const Text(
            '当前还没有景点类足迹。后续可接入 POI/景点数据，用于显示附近景点、热门路线和可打卡地点。',
          )
        else ...[
          Text(
            '已记录景点',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          for (final item in attractions)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading:
                  const Icon(Icons.place_outlined, color: AppColors.primary),
              title: Text(item.name),
              subtitle: Text(item.city ?? item.address ?? '已记录位置'),
            ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () {
            Navigator.pop(context);
            context.push(RouteNames.footprintCreate);
          },
          icon: const Icon(Icons.add_location_alt_outlined),
          label: const Text('新增景点打卡'),
        ),
      ],
    );
  }
}

class _MapSheetScaffold extends StatelessWidget {
  const _MapSheetScaffold({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(title, style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}

class _MapInfoRow extends StatelessWidget {
  const _MapInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

class _PreviewMapPainter extends CustomPainter {
  const _PreviewMapPainter({required this.routePointGroups});

  final List<List<Offset>> routePointGroups;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = AppColors.divider.withValues(alpha: 0.38)
      ..strokeWidth = 1;
    for (var x = 32.0; x < size.width; x += 56) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = 32.0; y < size.height; y += 56) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final areaPaint = Paint()
      ..color = AppColors.memoryMapTint.withValues(alpha: 0.36)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(24, 76, size.width - 48, size.height - 140),
        const Radius.circular(20),
      ),
      areaPaint,
    );

    final routePaint = Paint()
      ..color = AppColors.memoryRoute
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final points in routePointGroups) {
      if (points.length < 2) continue;
      final route = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        route.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(route, routePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewMapPainter oldDelegate) {
    return oldDelegate.routePointGroups != routePointGroups;
  }
}

class _PreviewBounds {
  const _PreviewBounds({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
  });

  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;

  factory _PreviewBounds.from(List<Footprint> footprints) {
    var minLat = footprints.first.lat;
    var maxLat = footprints.first.lat;
    var minLng = footprints.first.lng;
    var maxLng = footprints.first.lng;
    for (final fp in footprints.skip(1)) {
      minLat = fp.lat < minLat ? fp.lat : minLat;
      maxLat = fp.lat > maxLat ? fp.lat : maxLat;
      minLng = fp.lng < minLng ? fp.lng : minLng;
      maxLng = fp.lng > maxLng ? fp.lng : maxLng;
    }
    return _PreviewBounds(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );
  }

  Offset positionOf(Footprint footprint, Size size) {
    const horizontalPadding = 48.0;
    const topPadding = 104.0;
    const bottomPadding = 112.0;
    final drawableWidth = (size.width - horizontalPadding * 2)
        .clamp(
          80.0,
          double.infinity,
        )
        .toDouble();
    final drawableHeight = (size.height - topPadding - bottomPadding)
        .clamp(
          120.0,
          double.infinity,
        )
        .toDouble();

    final lngRange = (maxLng - minLng).abs();
    final latRange = (maxLat - minLat).abs();
    final xRatio = lngRange < 0.000001
        ? 0.5
        : ((footprint.lng - minLng) / lngRange).clamp(0.0, 1.0).toDouble();
    final yRatio = latRange < 0.000001
        ? 0.5
        : (1 - (footprint.lat - minLat) / latRange).clamp(0.0, 1.0).toDouble();
    return Offset(
      horizontalPadding + drawableWidth * xRatio,
      topPadding + drawableHeight * yRatio,
    );
  }
}
