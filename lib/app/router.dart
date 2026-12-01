/// Navigation: four sections, each keeping its own state when you switch between them.
library;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/account/account_forms.dart';
import '../features/map/map_screen.dart';
import '../features/me/me_screen.dart';
import '../features/plan/plan_screen.dart';
import '../features/record/record_screen.dart';

/// One section of the app.
class Section {
  const Section(
    this.path,
    this.label,
    this.icon,
    this.selectedIcon,
    this.screen, {
    this.routes = const [],
  });

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final Widget Function() screen;

  /// Screens inside the section (e.g. `/me/login`).
  final List<RouteBase> routes;
}

/// The sections, in navigation order.
final sections = <Section>[
  Section('/map', 'Map', Icons.map_outlined, Icons.map, MapScreen.new),
  Section('/plan', 'Plan', Icons.route_outlined, Icons.route, PlanScreen.new),
  Section(
    '/record',
    'Record',
    Icons.fiber_manual_record_outlined,
    Icons.fiber_manual_record,
    RecordScreen.new,
  ),
  Section(
    '/me',
    'Me',
    Icons.person_outline,
    Icons.person,
    MeScreen.new,
    routes: [
      GoRoute(path: 'login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: 'register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: 'verify', builder: (_, _) => const VerifyScreen()),
      GoRoute(path: 'recover', builder: (_, _) => const RecoverScreen()),
      GoRoute(path: 'username', builder: (_, _) => const ChangeScreen.username()),
      GoRoute(path: 'password', builder: (_, _) => const ChangeScreen.password()),
    ],
  ),
];

/// The router, starting at [initialLocation].
GoRouter buildRouter({String initialLocation = '/map'}) => GoRouter(
  initialLocation: initialLocation,
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => _Shell(shell: shell),
      branches: [
        for (final section in sections)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: section.path,
                builder: (context, state) => section.screen(),
                routes: section.routes,
              ),
            ],
          ),
      ],
    ),
  ],
);

/// Bottom navigation on phones, a side rail on wide screens (tablets, the web).
class _Shell extends StatelessWidget {
  const _Shell({required this.shell});

  final StatefulNavigationShell shell;

  static const _wide = 800.0;

  void _go(int index) => shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: shell.currentIndex,
              onDestinationSelected: _go,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final s in sections)
                  NavigationRailDestination(
                    icon: Icon(s.icon),
                    selectedIcon: Icon(s.selectedIcon),
                    label: Text(s.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: shell),
          ],
        ),
      );
    }
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: _go,
        destinations: [
          for (final s in sections)
            NavigationDestination(
              icon: Icon(s.icon),
              selectedIcon: Icon(s.selectedIcon),
              label: s.label,
            ),
        ],
      ),
    );
  }
}
