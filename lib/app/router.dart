/// Navigation: four sections, each keeping its own state when you switch between them.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/account/account_forms.dart';
import '../features/account/session_reminder.dart';
import '../features/map/map_layers.dart';
import '../features/map/map_screen.dart';
import '../features/me/me_screen.dart';
import '../features/plan/plan_screen.dart';
import '../features/recording/free_recording.dart';
import '../features/recording/recording_widgets.dart';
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
class _Shell extends ConsumerStatefulWidget {
  const _Shell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> {
  int? _pressed;

  void _go(int slot) {
    FocusManager.instance.primaryFocus?.unfocus();
    final shell = widget.shell;
    if (slot == 2) {
      if (ref.read(mapLayersProvider).radar) ref.read(mapLayersProvider.notifier).setRadar(false);
      if (ref.read(recordingProvider).recording || ref.read(pausedHikeProvider) != null) {
        ref.read(recordFlowProvider.notifier).close();
      } else {
        ref.read(recordFlowProvider.notifier).open();
      }
      if (shell.currentIndex != 0) shell.goBranch(0);
      return;
    }
    final flow = ref.read(recordFlowProvider.notifier);
    if (slot == 0 &&
        (ref.read(recordingProvider).recording || ref.read(pausedHikeProvider) != null)) {
      flow.browse();
    } else {
      flow.close();
    }
    final index = slot > 2 ? slot - 1 : slot;
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    final scheme = Theme.of(context).colorScheme;
    final supported = ref.watch(freeRecordingSupportedProvider);
    final recording =
        ref.watch(recordingProvider.select((s) => s.recording)) ||
        ref.watch(pausedHikeProvider) != null;
    final flow = ref.watch(recordFlowProvider);
    final active =
        shell.currentIndex == 0 &&
            (flow != RecordFlow.browse && (flow != RecordFlow.closed || recording)) &&
            !ref.watch(mapLayersProvider.select((s) => s.radar))
        ? 2
        : shell.currentIndex + (shell.currentIndex >= 2 ? 1 : 0);
    final opaque =
        (ref.watch(opaqueGlassProvider).value ?? true) || MediaQuery.highContrastOf(context);
    final liquid =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        !opaque &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.accessibleNavigationOf(context);
    final labels = [
      context.words('Map', 'Mappa'),
      context.words('Plan', 'Pianifica'),
      context.words('Record', 'Registra'),
      context.words('Tracks', 'Attività'),
      context.words('Me', 'Profilo'),
    ];
    final glyphs = sections.map((s) => s.glyph).toList()..insert(2, Glyph.record);
    Widget destination(int i, {double? height}) {
      final enabled = i != 2 || supported;
      final selected = i == active;
      final phone = height != null;
      final button = Semantics(
        selected: selected,
        button: true,
        enabled: enabled,
        child: InkWell(
          onTap: enabled ? () => _go(i) : null,
          onHighlightChanged: (down) {
            if (mounted && (down || _pressed == i)) setState(() => _pressed = down ? i : null);
          },
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: scheme.primary.withValues(alpha: .08),
          focusColor: scheme.primary.withValues(alpha: .16),
          customBorder: const StadiumBorder(),
          child: Container(
            constraints: BoxConstraints(minHeight: height ?? 56, minWidth: 44),
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: phone
                ? null
                : ShapeDecoration(
                    shape: StadiumBorder(
                      side: selected || _pressed == i
                          ? BorderSide(color: scheme.primary)
                          : BorderSide.none,
                    ),
                  ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                LineIcon(
                  glyphs[i],
                  size: phone ? 24 : 20,
                  color: !enabled
                      ? scheme.onSurfaceVariant
                      : i == 2
                      ? scheme.primary
                      : scheme.onSurface,
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    labels[i],
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: phone ? 12 : 11,
                      letterSpacing: 0,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return enabled
          ? button
          : Tooltip(
              message: context.words(
                'Recording requires iOS',
                'Registrazione disponibile solo su iOS',
              ),
              child: button,
            );
    }

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= wideLayout) {
          final dock = Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (var i = 0; i < 5; i++) destination(i)],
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
              radius: 40,
              child: Padding(
                padding: EdgeInsets.all(compact ? 2 : 5),
                child: Stack(
                  children: [
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < 5; i++)
                            Expanded(child: destination(i, height: tabHeight)),
                        ],
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedAlign(
                          alignment: Alignment((_pressed ?? active) / 2 - 1, 0),
                          curve: Curves.easeOutCubic,
                          duration: liquid ? const Duration(milliseconds: 220) : Duration.zero,
                          child: FractionallySizedBox(
                            widthFactor: .2,
                            heightFactor: 1,
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final rim = Border.all(
                                  color: liquid
                                      ? Colors.white.withValues(alpha: _pressed == null ? .55 : .9)
                                      : scheme.primary,
                                  width: opaque ? 2 : 1,
                                );
                                final surface = DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(box.maxHeight / 2),
                                    border: rim,
                                    gradient: liquid
                                        ? LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              Colors.white.withValues(alpha: .28),
                                              Colors.white.withValues(alpha: 0),
                                              Colors.white.withValues(alpha: .14),
                                            ],
                                          )
                                        : null,
                                  ),
                                );
                                if (!liquid) return surface;
                                return TweenAnimationBuilder<double>(
                                  duration: const Duration(milliseconds: 140),
                                  tween: Tween(end: _pressed == null ? 1.0 : 1.09),
                                  builder: (context, zoom, child) => RawMagnifier(
                                    size: box.biggest,
                                    magnificationScale: zoom,
                                    clipBehavior: Clip.antiAlias,
                                    decoration: const MagnifierDecoration(shape: StadiumBorder()),
                                    child: child,
                                  ),
                                  child: surface,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
