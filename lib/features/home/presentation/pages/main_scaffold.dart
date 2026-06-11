import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/route_names.dart';
import '../../../../app/theme/app_colors.dart';

/// 底部导航主壳
class MainScaffold extends StatelessWidget {
  const MainScaffold({super.key, required this.child});

  final Widget child;

  static const _tabs = [
    _TabItem(
      route: RouteNames.map,
      label: '地图',
      activeIcon: Icons.public,
      icon: Icons.public_outlined,
    ),
    _TabItem(
      route: RouteNames.footprint,
      label: '足迹',
      activeIcon: Icons.bookmark,
      icon: Icons.bookmark_outline,
    ),
    _TabItem(
      route: RouteNames.trip,
      label: '行程',
      activeIcon: Icons.luggage,
      icon: Icons.luggage_outlined,
    ),
    _TabItem(
      route: RouteNames.discover,
      label: '发现',
      activeIcon: Icons.travel_explore,
      icon: Icons.travel_explore_outlined,
    ),
    _TabItem(
      route: RouteNames.profile,
      label: '我的',
      activeIcon: Icons.person,
      icon: Icons.person_outline,
    ),
  ];

  int _indexForLocation(String location) {
    for (var i = 0; i < _tabs.length; i++) {
      if (location.startsWith(_tabs[i].route)) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final index = _indexForLocation(location);

    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => context.go(_tabs[i].route),
        destinations: [
          for (final tab in _tabs)
            NavigationDestination(
              icon: Icon(tab.icon, color: AppColors.textTertiary),
              selectedIcon: Icon(tab.activeIcon, color: AppColors.primary),
              label: tab.label,
            ),
        ],
      ),
    );
  }
}

class _TabItem {
  const _TabItem({
    required this.route,
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String route;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}
