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
import 'glass.dart';
import 'language.dart';
import 'map_with_panel.dart';

/// One section of the app.
class Section {
  const Section(this.path, this.glyph, this.screen, {this.routes = const []});

  final String path;
  final Glyph glyph;
  final Widget Function() screen;

  /// Screens inside the section (e.g. `/me/login`).
  final List<RouteBase> routes;
}

/// The sections, in navigation order.
final sections = <Section>[
  const Section('/map', Glyph.map, MapScreen.new),
  const Section('/plan', Glyph.plan, PlanScreen.new),
  Section(
    '/tracks',
    Glyph.activity,
    TracksScreen.new,
    routes: [
      GoRoute(
        path: ':id',
        builder: (_, state) => TrackDetailScreen(id: state.pathParameters['id']!),
      ),
    ],
  ),
  Section(
    '/me',
    Glyph.profile,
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
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= wideLayout) {
          final dock = Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, section) in sections.indexed)
                  _destination(context, index, label(section)),
              ],
            ),
          );
          return Scaffold(
            body: Row(
              children: [
                SafeArea(
                  right: false,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: SizedBox(width: 96, child: Glass(radius: 26, child: dock)),
                  ),
                ),
                Expanded(child: shell),
              ],
            ),
          );
        }
        // The maps run to the window's bottom edge under the floating glass (product owner,
        // 2026-12-25): the body gets the bar's whole height as its bottom padding, which the pages,
        // panels, controls and fixed actions keep clear
        final enlarged = MediaQuery.textScalerOf(context).scale(12) > 16;
        final compact = box.maxHeight < 700 || enlarged;
        final tabHeight = enlarged
            ? 48.0
            : compact
            ? 54.0
            : 60.0;
        final inset = compact ? 8.0 : 12.0;
        return Scaffold(
          extendBody: true,
          body: shell,
          bottomNavigationBar: SafeArea(
            key: const ValueKey('navigation-footer'),
            top: false,
            minimum: EdgeInsets.fromLTRB(inset, compact ? 4 : 8, inset, 8),
            child: Glass(
              radius: compact ? 26 : 32,
              child: Padding(
                padding: EdgeInsets.all(compact ? 2 : 5),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, section) in sections.indexed)
                        Expanded(
                          child: _destination(context, index, label(section), tabHeight: tabHeight),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _destination(BuildContext context, int index, String label, {double? tabHeight}) {
    final phone = tabHeight != null;
    final active = index == shell.currentIndex;
    final scheme = Theme.of(context).colorScheme;
    final color = active
        ? scheme.primary
        : phone
        ? scheme.onSurface
        : scheme.onSurfaceVariant;
    final enlarged = phone && MediaQuery.textScalerOf(context).scale(12) > 16;
    final radius = BorderRadius.circular(phone ? tabHeight / 2 : 21);
    final button = InkWell(
      onTap: () => _go(index),
      borderRadius: radius,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: tabHeight ?? 48, minWidth: 44),
        child: Padding(
          padding: phone ? EdgeInsets.zero : const EdgeInsets.fromLTRB(1, 6, 1, 1),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              LineIcon(sections[index].glyph, size: phone ? 24 : 17, color: color),
              SizedBox(height: phone ? 2 : 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: phone ? 12 : 10,
                  letterSpacing: 0,
                  height: enlarged ? 1.05 : 1.2,
                  fontWeight: FontWeight.w600,
                  fontVariations: [FontVariation.weight(phone && !active ? 500 : 650)],
                  color: color,
                ),
              ),
              if (!phone) ...[
                const SizedBox(height: 3),
                Container(
                  width: 11,
                  height: 2,
                  decoration: BoxDecoration(
                    color: active ? color : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Semantics(
      selected: active,
      button: true,
      child: phone && active
          ? Ink(
              decoration: BoxDecoration(
                borderRadius: radius,
                color: scheme.primary.withValues(alpha: .12),
              ),
              child: button,
            )
          : button,
    );
  }
}
