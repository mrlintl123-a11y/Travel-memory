import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/presentation/pages/admin_page.dart';
import '../../features/auth/presentation/pages/login_page.dart';
import '../../features/auth/presentation/pages/register_page.dart';
import '../../features/discover/presentation/pages/discover_page.dart';
import '../../features/footprint/presentation/pages/footprint_create_page.dart';
import '../../features/footprint/presentation/pages/footprint_detail_page.dart';
import '../../features/footprint/presentation/pages/footprint_geocoding_maintenance_page.dart';
import '../../features/footprint/presentation/pages/footprint_list_page.dart';
import '../../features/guide/presentation/pages/guide_detail_page.dart';
import '../../features/guide/presentation/pages/guide_edit_page.dart';
import '../../features/guide/presentation/pages/guide_list_page.dart';
import '../../features/home/presentation/pages/main_scaffold.dart';
import '../../features/map/presentation/pages/checkin_places_page.dart';
import '../../features/map/presentation/pages/map_readiness_page.dart';
import '../../features/map/presentation/pages/map_page.dart';
import '../../features/onboarding/presentation/pages/onboarding_page.dart';
import '../../features/permission/presentation/pages/permission_request_page.dart';
import '../../features/photo/presentation/pages/photo_gallery_page.dart';
import '../../features/photo/presentation/pages/photo_detail_page.dart';
import '../../features/photo/presentation/pages/photo_footprint_draft_page.dart';
import '../../features/photo/presentation/pages/photo_import_page_route.dart';
import '../../features/profile/presentation/pages/profile_page.dart';
import '../../features/settings/presentation/pages/settings_page.dart';
import '../../features/share/presentation/pages/share_preview_page.dart';
import '../../features/share/presentation/pages/poster_preview_page_route.dart';
import '../../features/share/presentation/widgets/poster_painter.dart';
import '../../features/splash/presentation/pages/splash_page.dart';
import '../../features/trip/presentation/pages/trip_detail_page.dart';
import '../../features/trip/presentation/pages/trip_edit_page.dart';
import '../../features/trip/presentation/pages/trip_list_page.dart';
import '../../features/trip/presentation/pages/trip_suggestion_page.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/place_search_service.dart';
import 'route_names.dart';

/// 全局路由 Provider
final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: RouteNames.splash,
    debugLogDiagnostics: true,
    redirect: (context, state) {
      final location = state.uri.path;
      final auth = ref.read(authRepositoryProvider);
      final isAuthRoute = location.startsWith('/auth');
      final isPublicRoute = location == RouteNames.splash ||
          location == RouteNames.onboarding ||
          location == RouteNames.permission;

      if (!auth.hasSession && !isPublicRoute && !isAuthRoute) {
        return RouteNames.authLogin;
      }
      if (auth.hasSession && isAuthRoute) {
        return RouteNames.map;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: RouteNames.splash,
        name: 'splash',
        builder: (context, state) => const SplashPage(),
      ),
      GoRoute(
        path: RouteNames.onboarding,
        name: 'onboarding',
        builder: (context, state) => const OnboardingPage(),
      ),
      GoRoute(
        path: RouteNames.permission,
        name: 'permission',
        builder: (context, state) => const PermissionRequestPage(),
      ),
      GoRoute(
        path: RouteNames.authLogin,
        name: 'authLogin',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: RouteNames.authRegister,
        name: 'authRegister',
        builder: (context, state) => const RegisterPage(),
      ),
      ShellRoute(
        builder: (context, state, child) => MainScaffold(child: child),
        routes: [
          GoRoute(
            path: RouteNames.map,
            name: 'map',
            builder: (context, state) => const MapPage(),
          ),
          GoRoute(
            path: RouteNames.footprint,
            name: 'footprint',
            builder: (context, state) => const FootprintListPage(),
          ),
          GoRoute(
            path: RouteNames.trip,
            name: 'trip',
            builder: (context, state) => const TripListPage(),
          ),
          GoRoute(
            path: RouteNames.discover,
            name: 'discover',
            builder: (context, state) => const DiscoverPage(),
          ),
          GoRoute(
            path: RouteNames.profile,
            name: 'profile',
            builder: (context, state) => const ProfilePage(),
          ),
        ],
      ),

      // 行程
      GoRoute(
        path: '${RouteNames.tripDetail}/:id',
        name: 'tripDetail',
        builder: (context, state) =>
            TripDetailPage(tripId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: RouteNames.tripEdit,
        name: 'tripEdit',
        builder: (context, state) {
          final extra = state.extra;
          return TripEditPage(tripId: extra is String ? extra : null);
        },
      ),
      GoRoute(
        path: RouteNames.tripSuggestions,
        name: 'tripSuggestions',
        builder: (context, state) => const TripSuggestionPage(),
      ),

      // 足迹
      GoRoute(
        path: '${RouteNames.footprintDetail}/:id',
        name: 'footprintDetail',
        builder: (context, state) =>
            FootprintDetailPage(footprintId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: RouteNames.footprintCreate,
        name: 'footprintCreate',
        builder: (context, state) {
          // 接收地图长按 / POI 搜索的预填坐标
          final extra = state.extra;
          double? lat;
          double? lng;
          String? name;
          PlaceSearchResult? place;
          if (extra is Map) {
            final footprintId = extra['footprintId'] as String?;
            lat = (extra['lat'] as num?)?.toDouble();
            lng = (extra['lng'] as num?)?.toDouble();
            name = extra['name'] as String?;
            place = extra['place'] as PlaceSearchResult?;
            return FootprintCreatePage(
              footprintId: footprintId,
              initialLat: lat,
              initialLng: lng,
              initialName: name,
              initialPlace: place,
            );
          }
          return FootprintCreatePage(
            initialLat: lat,
            initialLng: lng,
            initialName: name,
            initialPlace: place,
          );
        },
      ),
      GoRoute(
        path: RouteNames.checkinPlaces,
        name: 'checkinPlaces',
        builder: (context, state) => const CheckinPlacesPage(),
      ),
      GoRoute(
        path: RouteNames.mapReadiness,
        name: 'mapReadiness',
        builder: (context, state) => const MapReadinessPage(),
      ),
      GoRoute(
        path: RouteNames.footprintLocationMaintenance,
        name: 'footprintLocationMaintenance',
        builder: (context, state) => const FootprintGeocodingMaintenancePage(),
      ),

      // 相册
      GoRoute(
        path: RouteNames.photoImport,
        name: 'photoImport',
        builder: (context, state) => const PhotoImportPage(),
      ),
      GoRoute(
        path: RouteNames.photoGallery,
        name: 'photoGallery',
        builder: (context, state) => const PhotoGalleryPage(),
      ),
      GoRoute(
        path: '${RouteNames.photoDetail}/:id',
        name: 'photoDetail',
        builder: (context, state) =>
            PhotoDetailPage(photoId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: RouteNames.photoFootprintDraft,
        name: 'photoFootprintDraft',
        builder: (context, state) {
          final extra = state.extra;
          final photoIds = extra is List
              ? extra.whereType<String>().toList()
              : const <String>[];
          return PhotoFootprintDraftPage(photoIds: photoIds);
        },
      ),

      // 攻略
      GoRoute(
        path: RouteNames.guideList,
        name: 'guideList',
        builder: (context, state) => const GuideListPage(),
      ),
      GoRoute(
        path: '${RouteNames.guideDetail}/:id',
        name: 'guideDetail',
        builder: (context, state) =>
            GuideDetailPage(guideId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: RouteNames.guideEdit,
        name: 'guideEdit',
        builder: (context, state) {
          final extra = state.extra;
          return GuideEditPage(guideId: extra is String ? extra : null);
        },
      ),

      // 分享
      GoRoute(
        path: RouteNames.sharePreview,
        name: 'sharePreview',
        builder: (context, state) {
          final extra = state.extra;
          return SharePreviewPage(
            data: extra is PosterData ? extra : null,
          );
        },
      ),
      GoRoute(
        path: RouteNames.posterPreview,
        name: 'posterPreview',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is PosterData) {
            return PosterPreviewPage(data: extra);
          }
          return const SharePreviewPage();
        },
      ),

      // 设置
      GoRoute(
        path: RouteNames.settings,
        name: 'settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: RouteNames.admin,
        name: 'admin',
        builder: (context, state) => const AdminPage(),
      ),
    ],
  );
});
