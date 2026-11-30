import 'dart:async';
import 'dart:math' as math;

import 'package:cockpit_module/cockpit_module.dart' show HostMenu;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'home/home_page.dart';
import 'home/shell_drawer.dart';
import 'library/mode_library_page.dart';
import 'motion.dart';
import 'settings/settings_page.dart';
import 'shell_models.dart';
import 'shell_scope.dart';
import 'shell_theme.dart';
import 'voice/ai_dock.dart';
import 'voice/voice_page.dart';

/// The shell's own screens: Home (`/`), a mode's Library (`/mode/:mode`),
/// Settings (`/settings`) and voice mode (`/voice`, pops `true` to type
/// instead).
List<RouteBase> shellRoutes() => [..._homeRoutes(), ..._overRoutes()];

/// Home's tab: the chat and the modes' Libraries.
List<RouteBase> _homeRoutes() => [
  GoRoute(path: '/', builder: (_, _) => const ShellHomePage()),
  GoRoute(
    path: '/mode/:mode',
    redirect: (_, state) =>
        ShellMode.byName(state.pathParameters['mode']) == null ? '/' : null,
    pageBuilder: (_, state) => _page(
      state,
      ModeLibraryPage(mode: ShellMode.byName(state.pathParameters['mode'])!),
    ),
  ),
];

/// Over every tab, full screen: Settings and voice mode.
List<RouteBase> _overRoutes() => [
  GoRoute(
    path: '/settings',
    pageBuilder: (_, state) => _page(state, const ShellSettingsPage()),
  ),
  GoRoute(
    path: '/voice',
    pageBuilder: (_, state) => CustomTransitionPage<bool>(
      key: state.pageKey,
      transitionDuration: const Duration(milliseconds: 650),
      reverseTransitionDuration: const Duration(milliseconds: 450),
      child: const VoicePage(),
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    ),
  ),
];

Page<void> _page(GoRouterState state, Widget child) => CustomTransitionPage(
  key: state.pageKey,
  transitionDuration: const Duration(milliseconds: 520),
  reverseTransitionDuration: const Duration(milliseconds: 380),
  transitionsBuilder: shellPageTransition,
  child: child,
);

/// The Octopilot app: the shell's screens plus [moduleRoutes].
class OctopilotShellApp extends StatefulWidget {
  const OctopilotShellApp({
    super.key,
    required this.services,
    this.moduleRoutes = const [],
    this.links,
    this.initialLocation = '/',
    this.textScale = 0.92,
    this.overlay,
    this.aiDock = true,
    this.lastLocations = const {},
    this.onModuleLocation,
  });

  /// Where each module was left last time (module id → location): its tab
  /// opens there the first time it's visited.
  final Map<String, String> lastLocations;

  /// Told where the user is in a module as they move (to remember it).
  final void Function(String moduleId, String location)? onModuleLocation;

  /// The AI orb's pill at the foot of every page but Home.
  final bool aiDock;

  final ShellServices services;
  final List<RouteBase> moduleRoutes;

  /// Places to open as they come (a tapped notification's `/study/…`).
  final Stream<String>? links;

  final String initialLocation;

  /// Wraps every screen (e.g. an in-app notification banner on top).
  final Widget Function(BuildContext context, Widget child)? overlay;

  /// How big text is drawn, for every screen (modules too). The phone's own
  /// larger-text setting is followed up to its normal size, no further, so
  /// screens keep their layout.
  final double textScale;

  @override
  State<OctopilotShellApp> createState() => _OctopilotShellAppState();
}

class _OctopilotShellAppState extends State<OctopilotShellApp> {
  late final _tabs = shellTabs(widget.moduleRoutes, widget.services.modules);

  late final GoRouter _router = GoRouter(
    initialLocation: widget.initialLocation,
    routes: [
      // Home and every module are tabs: each keeps its own pages, so a
      // module opens where it was left (the sidebar switches tabs).
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _ShellFrame(
          shell: shell,
          services: widget.services,
          tabIds: [for (final t in _tabs) t.moduleId],
        ),
        branches: [
          for (final t in _tabs)
            StatefulShellBranch(
              routes: t.routes,
              initialLocation: _startOf(t),
            ),
        ],
      ),
      ..._overRoutes(),
    ],
  );

  /// A tab's first page: where its module was left, if that's still one
  /// of its pages; else its root.
  String _startOf(ShellTab t) {
    final id = t.moduleId;
    final last = id == null ? null : widget.lastLocations[id];
    if (last != null) {
      final m = widget.services.moduleFor(last);
      if (m?.id == id) return last;
    }
    return t.root;
  }

  StreamSubscription<String>? _links;
  String? _lastReported;

  void _routed() {
    final location = _router.routerDelegate.currentConfiguration.uri.toString();
    final module = widget.services.moduleFor(location);
    // After this frame: listeners may be building.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.services.currentModule.value = module?.id);
    if (module != null && location != _lastReported) {
      _lastReported = location;
      widget.onModuleLocation?.call(module.id, location);
    }
  }

  @override
  void initState() {
    super.initState();
    _router.routerDelegate.addListener(_routed);
    _links = widget.links?.listen((to) {
      if (to.startsWith('/')) _router.go(to);
    });
  }

  @override
  void dispose() {
    _links?.cancel();
    _router.routerDelegate.removeListener(_routed);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: widget.services.themeMode,
      builder: (context, mode, _) => MaterialApp.router(
        title: 'Octopilot',
        debugShowCheckedModeBanner: false,
        theme: buildShellTheme(Brightness.light),
        darkTheme: buildShellTheme(Brightness.dark),
        themeMode: mode,
        routerConfig: _router,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final system = math.min(media.textScaler.scale(1), 1.0);
          return MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(system * widget.textScale),
            ),
            child: ShellScope(
              services: widget.services,
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  Positioned.fill(
                    child: widget.overlay?.call(context, child!) ?? child!,
                  ),
                  // The AI orb as a glowing pill on every page but Home.
                  if (widget.aiDock)
                    Positioned.fill(
                      child: ValueListenableBuilder(
                        valueListenable: widget.services.voiceId,
                        builder: (_, _, _) => ShellAiDock(router: _router),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One tab of the app: Home ([moduleId] null) or a module, its pages, and
/// its root.
class ShellTab {
  const ShellTab({required this.moduleId, required this.root, required this.routes});
  final String? moduleId;
  final String root;
  final List<RouteBase> routes;
}

/// Home, then a tab for each module that has pages, in [modules]' order.
/// A module's pages are the top-level routes under its path (or one of its
/// [ShellModuleEntry.alsoPaths]); anything else stays on Home's tab.
List<ShellTab> shellTabs(List<RouteBase> moduleRoutes, List<ShellModuleEntry> modules) {
  final home = <RouteBase>[..._homeRoutes()];
  final byModule = <String, List<RouteBase>>{};
  for (final r in moduleRoutes) {
    final path = r is GoRoute ? r.path : null;
    ShellModuleEntry? owner;
    if (path != null) {
      for (final m in modules) {
        if (m.available && m.owns(path)) {
          owner = m;
          break;
        }
      }
    }
    if (owner == null) {
      home.add(r);
    } else {
      (byModule[owner.id] ??= []).add(r);
    }
  }
  return [
    ShellTab(moduleId: null, root: '/', routes: home),
    for (final m in modules)
      if (byModule[m.id] case final routes?) ShellTab(moduleId: m.id, root: m.path!, routes: routes),
  ];
}

/// Around every tab: the sidebar (one for the whole app, opened by any
/// page's [HostMenu]), and back on a module's first page going Home rather
/// than closing the app.
class _ShellFrame extends StatefulWidget {
  const _ShellFrame({required this.shell, required this.services, required this.tabIds});
  final StatefulNavigationShell shell;
  final ShellServices services;
  final List<String?> tabIds;

  @override
  State<_ShellFrame> createState() => _ShellFrameState();
}

class _ShellFrameState extends State<_ShellFrame> {
  final _scaffold = GlobalKey<ScaffoldState>();

  void _openMenu() => _scaffold.currentState?.openDrawer();

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    widget.services.attachTabs(shell, widget.tabIds);
    return PopScope(
      canPop: shell.currentIndex == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) shell.goBranch(0);
      },
      child: Scaffold(
        key: _scaffold,
        drawer: const ShellDrawer(),
        // Pages swipe sideways (days, months, slides); the menu opens from
        // its button.
        drawerEnableOpenDragGesture: false,
        // Each page's own Scaffold makes room for the keyboard.
        resizeToAvoidBottomInset: false,
        body: HostMenu(open: _openMenu, child: shell),
      ),
    );
  }
}
