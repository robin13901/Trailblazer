import 'package:auto_explore/features/coverage/presentation/stress/stress_coverage_screen.dart';
import 'package:auto_explore/features/map/presentation/map_screen.dart';
import 'package:auto_explore/features/onboarding/presentation/onboarding_screen.dart';
import 'package:auto_explore/features/onboarding/presentation/splash_screen.dart';
import 'package:auto_explore/features/regions/presentation/regions_screen.dart';
import 'package:auto_explore/features/settings/presentation/settings_screen.dart';
import 'package:auto_explore/features/trips/presentation/trips_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/odometer_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/odometer_stats_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/refuel_stats_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/refuels_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicle_setup_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicles_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Page for a pushed top-level screen that must support the iOS edge-swipe
/// back gesture (More-pane destinations, 2026-12-11).
///
/// iOS: a [CupertinoPage] — slide transition + interactive swipe-back.
/// Elsewhere: a [NoTransitionPage] (instant swap, like `/settings`; Android
/// uses the system back button / gesture instead).
///
/// Public so later routes (e.g. the Tanken / Kilometer stats pages) reuse it.
Page<void> swipeBackPage(GoRouterState state, Widget child) {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return CupertinoPage<void>(key: state.pageKey, child: child);
  }
  return NoTransitionPage<void>(key: state.pageKey, child: child);
}

/// Top-level GoRouter.
///
/// Onboarding gating stays inside SplashScreen (see Plan 01-03).
/// Phase 2 replaces the placeholder home route with a
/// StatefulShellRoute.indexedStack so tab-switching preserves per-tab
/// state.
///
/// Shell branches:
///   0: '/'         → MapScreen (base map + glass chrome)
///   1: '/trips'    → TripsScreen (stub, Phase 6)
///   2: '/regions'  → RegionsScreen (stub, Phase 8)
///
/// `/vehicle-setup` runs before the shell when no vehicle exists or trips have
/// no vehicle yet (gated in SplashScreen). `/vehicles`, `/refuels` and
/// `/odometer` are opened from the More pane left of the nav pill.
///
/// `/settings` is a separate top-level route reachable from the top-left
/// glass button on MapScreen. It is intentionally NOT a shell branch
/// (per 02-CONTEXT.md — Settings is out of the pill).
///
/// NOTE: plain `Provider` (no `@Riverpod` code-gen) — matches the
/// project-wide decision to avoid `riverpod_generator` code-gen while
/// `custom_lint`/`riverpod_lint` are out of the toolchain
/// (see STATE.md Plan 01-01 decision).
final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/onboarding',
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: '/settings',
        // Plan 04-18 Task 6 (2026-07-08): NoTransitionPage — the default
        // MaterialPage transition (Android fade+slide) looked laggy
        // against the liquid-glass chrome per user feedback. Instant
        // swap on both push and pop.
        pageBuilder: (context, state) => NoTransitionPage(
          key: state.pageKey,
          child: const SettingsScreen(),
        ),
      ),
      // Vehicles / OdoStat merge (2026-12-10): first-launch vehicle setup and
      // the More-pane destinations. Top-level (above the shell) like
      // /settings. Setup keeps the instant transition; the More-pane
      // destinations use [swipeBackPage] so the iOS edge-swipe back works.
      GoRoute(
        path: '/vehicle-setup',
        pageBuilder: (context, state) => NoTransitionPage(
          key: state.pageKey,
          child: const VehicleSetupScreen(),
        ),
      ),
      GoRoute(
        path: '/vehicles',
        pageBuilder: (context, state) =>
            swipeBackPage(state, const VehiclesScreen()),
      ),
      GoRoute(
        path: '/refuels',
        pageBuilder: (context, state) =>
            swipeBackPage(state, const RefuelsScreen()),
      ),
      GoRoute(
        path: '/odometer',
        pageBuilder: (context, state) =>
            swipeBackPage(state, const OdometerScreen()),
      ),
      // Analysis pages (2026-12-11), pushed from the stats button of the
      // Tanken / Kilometer lists. Flat top-level routes so back pops to the
      // list (and from there to the origin tab with the More pane open).
      GoRoute(
        path: '/refuels/stats',
        pageBuilder: (context, state) =>
            swipeBackPage(state, const RefuelStatsScreen()),
      ),
      GoRoute(
        path: '/odometer/stats',
        pageBuilder: (context, state) =>
            swipeBackPage(state, const OdometerStatsScreen()),
      ),
      // Dev-only REN-04 stress harness (Plan 07-07). Loads 50k synthetic ways
      // through the production coverage overlay and measures P90 frame time.
      // `kDebugMode` const ensures tree-shaking removes route + widget in release.
      if (kDebugMode)
        GoRoute(
          path: '/settings/stress-coverage',
          builder: (context, state) => const StressCoverageScreen(),
        ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            MapScreen(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const _MapTabContent(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/trips',
                builder: (context, state) => const TripsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/regions',
                builder: (context, state) => const RegionsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

/// Sentinel widget used by the Map branch.
///
/// [MapScreen] is the shell builder itself — it owns the base map and all
/// chrome overlays. When the Map tab is active, the branch content is empty
/// because the map surface is already visible in the Stack. When Trips or
/// Regions tabs are active, [MapScreen] renders [StatefulNavigationShell]
/// directly (which shows [TripsScreen] / [RegionsScreen] with opaque
/// backgrounds masking the map).
///
/// Keeping this as an explicit, named sentinel (rather than `null` or a
/// `SizedBox`) makes the `StatefulShellRoute` branch intent clear for
/// Phase 3+ maintainers.
class _MapTabContent extends StatelessWidget {
  const _MapTabContent();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
