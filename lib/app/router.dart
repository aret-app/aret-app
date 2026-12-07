/// Navigation: four sections, each keeping its own state when you switch between them.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/account/account_forms.dart';
import '../features/account/session_reminder.dart';
import '../features/map/map_screen.dart';
import '../features/me/me_screen.dart';
import '../features/plan/plan_screen.dart';
import '../features/tracks/tracks_screen.dart';
import 'language.dart';
import 'map_with_panel.dart';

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
  const Section('/map', 'Map', Icons.map_outlined, Icons.map, MapScreen.new),
  const Section('/plan', 'Plan', Icons.route_outlined, Icons.route, PlanScreen.new),
  const Section('/tracks', 'Tracks', Icons.timeline_outlined, Icons.timeline, TracksScreen.new),
  Section(
    '/me',
    'Me',
    Icons.person_outline,
    Icons.person,
    MeScreen.new,
    routes: [
      GoRoute(path: 'username', builder: (_, _) => const ChangeScreen.username()),
      GoRoute(path: 'password', builder: (_, _) => const ChangeScreen.password()),
    ],
  ),
];

/// Pages open without a login: logging in, signing up, recovering, verifying the email, and the
/// developer tools (a dev build is pointed at its backend before anyone can log in).
const openWithoutLogin = {'/login', '/register', '/recover', '/verify', '/dev'};

/// The router, starting at [initialLocation]. While [signedOut] is true, every other page leads to
/// the login page: Aret needs an account.
/// The developer tools page exists only with [devTools] (dev builds): in a release build `/dev`
/// doesn't exist, so nobody can reach the backend address or the JWT details.
GoRouter buildRouter({
  String initialLocation = '/map',
  required ValueListenable<bool> signedOut,
  bool devTools = false,
}) => GoRouter(
  initialLocation: initialLocation,
  refreshListenable: signedOut,
  redirect: (context, state) =>
      signedOut.value && !openWithoutLogin.contains(state.matchedLocation) ? '/login' : null,
  routes: [
    GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
    GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
    GoRoute(path: '/verify', builder: (_, _) => const VerifyScreen()),
    GoRoute(path: '/recover', builder: (_, _) => const RecoverScreen()),
    if (devTools)
      GoRoute(
        path: '/dev',
        builder: (context, _) => AccountPage(
          title: context.words('Developer tools', 'Strumenti per sviluppatori'),
          children: const [DeveloperTools()],
        ),
      ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => SessionReminder(child: _Shell(shell: shell)),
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

  void _go(int index) => shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context) {
    String label(Section section) => switch (section.path) {
      '/map' => context.words('Map', 'Mappa'),
      '/plan' => context.words('Plan', 'Pianifica'),
      '/tracks' => context.words('Tracks', 'Attività'),
      _ => context.words('Me', 'Profilo'),
    };
    final size = MediaQuery.sizeOf(context);
    if (size.width >= wideLayout) {
      return Scaffold(
        body: Row(
          children: [
            // Scrolls when even the icons don't fit (a banner above a phone in landscape)
            LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: NavigationRail(
                      selectedIndex: shell.currentIndex,
                      onDestinationSelected: _go,
                      // Phones in landscape are too short for four labelled destinations
                      labelType: size.height >= 480
                          ? NavigationRailLabelType.all
                          : NavigationRailLabelType.none,
                      destinations: [
                        for (final s in sections)
                          NavigationRailDestination(
                            icon: Icon(s.icon),
                            selectedIcon: Icon(s.selectedIcon),
                            label: Text(label(s)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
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
              label: label(s),
            ),
        ],
      ),
    );
  }
}
