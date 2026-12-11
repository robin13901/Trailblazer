import 'package:auto_explore/features/coverage/data/undriven_fetch_progress_provider.dart';
import 'package:auto_explore/features/coverage/presentation/coverage_overlay_bridge.dart';
import 'package:auto_explore/features/coverage/presentation/undriven_fetch_banner.dart';
import 'package:auto_explore/features/coverage/presentation/undriven_overlay_bridge.dart';
import 'package:auto_explore/features/map/domain/follow_mode.dart';
import 'package:auto_explore/features/map/presentation/providers/camera_state_provider.dart';
import 'package:auto_explore/features/map/presentation/providers/location_permission_provider.dart';
import 'package:auto_explore/features/map/presentation/providers/more_pane_open_provider.dart';
import 'package:auto_explore/features/map/presentation/providers/region_outline_provider.dart';
import 'package:auto_explore/features/map/presentation/widgets/align_north_button.dart';
import 'package:auto_explore/features/map/presentation/widgets/bottom_nav_shell.dart';
import 'package:auto_explore/features/map/presentation/widgets/focus_area_pill.dart';
import 'package:auto_explore/features/map/presentation/widgets/live_trail_bridge.dart';
import 'package:auto_explore/features/map/presentation/widgets/map_widget.dart';
import 'package:auto_explore/features/map/presentation/widgets/more_pane.dart';
import 'package:auto_explore/features/map/presentation/widgets/permission_denial_banner.dart';
import 'package:auto_explore/features/map/presentation/widgets/recenter_button.dart';
import 'package:auto_explore/features/map/presentation/widgets/region_outline_bridge.dart';
import 'package:auto_explore/features/map/presentation/widgets/region_outline_dismiss_chip.dart';
import 'package:auto_explore/features/map/presentation/widgets/regions_search_reset_on_leave.dart';
import 'package:auto_explore/features/map/presentation/widgets/settings_glass_button.dart';
import 'package:auto_explore/features/map/presentation/widgets/tracking_camera_sync.dart';
import 'package:auto_explore/features/map/presentation/widgets/trip_fab.dart';
import 'package:auto_explore/features/map/presentation/widgets/trip_path_bridge.dart';
import 'package:auto_explore/features/map/presentation/widgets/trip_path_dismiss_chip.dart';
import 'package:auto_explore/features/map/presentation/widgets/wakelock_sync.dart';
import 'package:auto_explore/features/regions/presentation/providers/region_sheet_open_provider.dart';
import 'package:auto_explore/features/regions/presentation/widgets/region_stats_fab.dart';
import 'package:auto_explore/features/startup/data/global_recalc_progress_provider.dart';
import 'package:auto_explore/features/startup/presentation/widgets/global_recalc_banner.dart';
import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/presentation/providers/tracking_state_provider.dart';
import 'package:auto_explore/features/trips/presentation/widgets/live_tracking_panel.dart';
import 'package:auto_explore/features/trips/presentation/widgets/trip_stats_fab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

/// Layout constants for the bottom chrome row.
///
/// Pill, FAB, and recenter are all 64 dp. Spacing between elements
/// (screen-edge ↔ FAB, FAB ↔ pill, FAB ↔ recenter vertical) is 12 dp.
const double _fabSize = 64;
const double _chromeGap = 12;
// Lowered from 12 → 4 (on-device feedback 2026-07-18): sits the nav pill + FAB
// row a little closer to the bottom safe-area edge. SafeArea still clears the
// home indicator, so 4 dp keeps a small breathing gap without floating high.
const double _navRowBottomInset = 4;

/// Top-chrome vertical inset from the safe-area top.
///
/// Plan 04-16-1 (2026-07-08 UX polish): mirrors [_navRowBottomInset] so the
/// settings button + focus pill sit the same distance below the status bar
/// as the bottom-nav pill sits above the system nav bar (was `top: 44`).
/// SafeArea already handles status-bar clearance; the extra 32 dp was
/// cosmetic and visually asymmetric.
const double _chromeRowTopInset = 12;

/// Reserved vertical slot for a two-line GlassPill banner (label + count line
/// + progress bar + 10 dp top/bottom padding ≈ 68–72 dp rendered). Used as
/// the offset applied to the dismiss chips when a fetch banner is visible so
/// they don't overlap it.
const double _bannerSlotHeight = 80;

/// Phase-2 Map screen — chrome overlays on top of the base [MapWidget].
///
/// When [navigationShell] is provided (production: wired via
/// StatefulShellRoute), this screen reads the active tab index and drives
/// [BottomNavShell] via the shell's `goBranch` method. Chrome overlays
/// (focus pill, settings button, FAB, recenter) are hidden on non-map tabs
/// so that the Trips and Regions screens can own the full viewport.
///
/// When [navigationShell] is null (isolated widget tests), a self-managed
/// [_LocalBottomNav] is used so the screen remains testable standalone.
///
/// Layout (Stack, back → front):
///   1. [MapWidget] fills the entire screen.
///   2. Non-map tab content (full-screen, opaque, masks the map).
///   3. Map-tab-only chrome: settings button, focus pill, FAB.
///   4. Bottom chrome: glass pill nav, More button, FAB / stats, recenter,
///      live panel (hidden while a region sheet or the More pane is open).
///   5. [MorePaneLayer] (dismiss barrier + pane) while the More pane is open.
///
/// UI-06: deliberately has NO [AppBar].
class MapScreen extends ConsumerWidget {
  const MapScreen({this.navigationShell, super.key});

  /// Shell from [StatefulShellRoute.indexedStack].
  ///
  /// When non-null, [BottomNavShell] is driven by the shell's
  /// `currentIndex` and `goBranch` method.
  final StatefulNavigationShell? navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = navigationShell?.currentIndex ?? 0;
    final isMapTab = currentIndex == 0;
    // The Trips tab (index 1) and Regions tab (index 2) each reuse the FAB
    // slot for their own stats button.
    final isTripsTab = currentIndex == 1;
    final isRegionsTab = currentIndex == 2;
    // Hide the bottom nav pill while a region detail sheet is open so the
    // glass pill does not overlap the sheet card (on-device feedback
    // 2026-07-13).
    final regionSheetOpen = ref.watch(regionSheetOpenProvider);
    // XFin-style More pane (2026-12-11): while open, ALL floating bottom chrome
    // hides, the map is frozen and a dismiss barrier + the pane sit on top.
    final morePaneOpen = ref.watch(morePaneOpenProvider);
    // Whether a region outline is currently drawn. The trip-path dismiss chip
    // normally sits at the SAME spot as the region-outline chip; only when an
    // outline is ALSO showing does it drop to the second row so the two don't
    // overlap (both can be visible at once). On-device feedback 2026-07-22.
    final outlineActive = ref.watch(regionOutlineProvider) != null;
    // Whether a fetch banner is currently visible (undriven overlay load or
    // the one-time startup recalc). Both banners occupy the same slot directly
    // below the focus pill. When either is active the dismiss chips must be
    // pushed further down to avoid overlapping the banner.
    final bannerActive =
        ref.watch(undrivenFetchProgressProvider) != null ||
        ref.watch(globalRecalcProgressProvider) != null;
    // Base top position for the dismiss-chip row: immediately below the focus
    // pill when idle, below the banner slot when a banner is showing.
    final chipBaseTop = bannerActive
        ? _chromeRowTopInset + 56 + _chromeGap + _bannerSlotHeight + _chromeGap
        : _chromeRowTopInset + 56.0 + _chromeGap;

    // Bottom spacing for the nav-pill / FAB row. Previously a full SafeArea
    // bottom inset + _navRowBottomInset; halved on-device feedback 2026-10-18
    // so the pill sits closer to the bottom edge.
    final bottomSafeInset = MediaQuery.viewPaddingOf(context).bottom;
    final navRowBottomPadding = (bottomSafeInset + _navRowBottomInset) / 2;

    // Android back closes an open More pane instead of leaving the screen.
    return PopScope(
      canPop: !morePaneOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && morePaneOpen) {
          ref.read(morePaneOpenProvider.notifier).close();
        }
      },
      child: Scaffold(
        // UI-06: no AppBar.
        body: Stack(
          children: [
            // Full-screen map — mounted ONLY while the Map tab is active. On
            // Trips/Regions the MapWidget is replaced by a cheap themed
            // placeholder so MapLibre's ~500 MB GL surface is released while the
            // map isn't visible (memory fix, 2026-07-10). The live camera is
            // persisted to cameraStateProvider on every idle, and MapWidget
            // seeds its initial position from it, so returning to the Map tab
            // restores the exact view (brief tile refetch aside).
            //
            // While the More pane is open the map is frozen (no gestures). The
            // IgnorePointer is ALWAYS in the tree so toggling it never remounts
            // the map (MapLibre re-creation is expensive and loses state).
            if (isMapTab)
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: morePaneOpen,
                  child: const MapWidget(),
                ),
              )
            else
              Positioned.fill(
                child: ColoredBox(color: Theme.of(context).colorScheme.surface),
              ),

            // Headless listener: drives cameraStateProvider on tracking
            // transitions. No visible UI — renders a SizedBox.shrink. Wrapped
            // in a zero-size top-left Positioned so it does NOT (a) size the
            // Stack (a non-Positioned Stack child would collapse the Stack
            // to that child's size) and (b) intercept hit-testing on the
            // chrome layered on top (a bare Positioned defaults to filling
            // the parent).
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: TrackingCameraSync(),
            ),

            // Headless listener: holds a screen wakelock while a trip is
            // recording so the display never sleeps mid-drive (issue #4).
            // OUTSIDE the isMapTab block (zero-size Positioned) so the wakelock
            // persists across tab switches — the screen stays on even if the
            // user leaves the Map tab mid-recording.
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: WakelockSync(),
            ),

            // Headless coverage overlay bridge: watches the style-load tick,
            // coverage data, and preset — drives the MapLibre GeoJSON source +
            // line layer via CoverageOverlayApplier. Placed OUTSIDE the
            // isMapTab block so it persists across tab switches and keeps
            // listening while the user browses Trips / Regions. Zero-size
            // Positioned mirrors the TrackingCameraSync placement so it
            // does not size the Stack or intercept hit-tests.
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: CoverageOverlayBridge(),
            ),

            // Headless undriven-ways overlay bridge: paints the on-demand blue
            // "roads I haven't driven" overlay for a region the user picked via
            // the region detail sheet. Independent source+layer, inserted below
            // the orange coverage layer. Zero-size Positioned OUTSIDE the isMapTab
            // block (same pattern as CoverageOverlayBridge) so it re-adds after
            // the map remounts on the return to the Map tab.
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: UndrivenOverlayBridge(),
            ),

            // Headless live dashed-trail bridge: paints the raw driven GPS path
            // as a dashed line while recording (provisional feedback), removed on
            // stop so the solid post-trip matched coverage takes over. Zero-size
            // Positioned OUTSIDE the isMapTab block so it keeps accumulating the
            // trail even if the user browses another tab mid-drive.
            //
            // The line is drawn ONE FIX BEHIND the true position so its tip
            // coincides with the native MapLibre puck (which follows closely but
            // slightly behind its own cadence) — a single visible dot at the tip.
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: LiveTrailBridge(),
            ),

            // Headless region-outline bridge: draws the actual boundary of a
            // region the user picked via "Auf Karte anzeigen" (dashed neutral
            // border + faint fill), dismissed by the on-map X chip. Zero-size
            // Positioned OUTSIDE the isMapTab block so it re-adds correctly after
            // the map remounts on the return to the Map tab.
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: RegionOutlineBridge(),
            ),

            // Headless trip-path bridge: draws the on-road line of a trip the
            // user picked via "Auf Karte anzeigen" in the trip detail sheet,
            // in a distinct turquoise (NOT a coverage preset color), dismissed
            // by the trip X chip. Zero-size Positioned OUTSIDE the isMapTab
            // block so it re-adds correctly after the map remounts on return
            // to the Map tab (same pattern as RegionOutlineBridge).
            const Positioned(
              top: 0,
              left: 0,
              width: 0,
              height: 0,
              child: TripPathBridge(),
            ),

            // Headless reset: clears the Regions search query when the user
            // leaves the Regions tab (branch 2 → other). Only meaningful with a
            // real shell; in isolated widget tests (navigationShell == null)
            // there is no tab index to observe. Zero-size Positioned mirrors the
            // other sync widgets so it neither sizes the Stack nor intercepts
            // hit-tests.
            if (navigationShell != null)
              Positioned(
                top: 0,
                left: 0,
                width: 0,
                height: 0,
                child: RegionsSearchResetOnLeave(currentIndex: currentIndex),
              ),

            // Non-map tabs render their Scaffold (opaque background) over the
            // map when the shell index is > 0.
            if (navigationShell != null && !isMapTab)
              Positioned.fill(child: navigationShell!),

            // Map-tab-only chrome (hidden on Trips / Regions).
            if (isMapTab) ...[
              // Denial banner — top of map, below status bar, above other chrome.
              // Visible when Always location (or Android 13+ notification) is
              // not granted. Invalidates on AppLifecycleState.resumed.
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: PermissionDenialBanner(),
                  ),
                ),
              ),

              // Top-left settings button — sits _chromeRowTopInset below the
              // safe-area top, mirroring the bottom-nav pill's inset from the
              // safe-area bottom (Plan 04-16-1).
              Positioned(
                top: _chromeRowTopInset,
                left: 16,
                child: SafeArea(
                  child: SettingsGlassButton(
                    // Only wire navigation when the full shell is present.
                    // When navigationShell is null (isolated widget tests),
                    // onTap is left null so the button renders without crashing.
                    // Use push (not go) so the shell stays alive beneath the
                    // Settings screen and MapWidget is not disposed.
                    onTap: navigationShell != null
                        ? () => context.push('/settings')
                        : null,
                  ),
                ),
              ),

              // Top-center focus-area pill stub — same top inset as the
              // settings button for symmetry (Plan 04-16-1).
              const Positioned(
                top: _chromeRowTopInset,
                left: 0,
                right: 0,
                child: SafeArea(child: Center(child: FocusAreaPill())),
              ),

              // One-time global recalc banner (2026-07-26) — sits just below the
              // focus pill on launch, showing the re-match + coverage-rebuild
              // progress so the app never looks frozen. Renders nothing once the
              // startup migration clears globalRecalcProgressProvider. Horizontal
              // insets keep it off the settings / align-north buttons.
              const Positioned(
                top: _chromeRowTopInset + 56 + _chromeGap,
                left: 40,
                right: 40,
                child: SafeArea(child: Center(child: GlobalRecalcBanner())),
              ),

              // On-demand undriven-ways fetch banner — same row as the recalc
              // banner (the two never run at once: one is the startup migration,
              // the other a user-triggered region lookup). Renders nothing when
              // idle.
              const Positioned(
                top: _chromeRowTopInset + 56 + _chromeGap,
                left: 40,
                right: 40,
                child: SafeArea(child: Center(child: UndrivenFetchBanner())),
              ),

              // Region-outline dismiss chip — centered just below the focus pill
              // (or below the fetch banner when one is active). Only visible while
              // a region boundary is drawn on the map.
              Positioned(
                top: chipBaseTop,
                left: 0,
                right: 0,
                child: const SafeArea(
                  child: Center(child: RegionOutlineDismissChip()),
                ),
              ),

              // Trip-path dismiss chip — sits at the SAME position as the region
              // chip (on-device feedback 2026-07-22). Only when a region outline
              // is ALSO shown does it drop one chip-row (~40 dp + a gap) so the
              // two chips don't overlap; both can be visible at once (a trip line
              // and a region outline can be drawn together).
              Positioned(
                top: outlineActive
                    ? chipBaseTop + 40 + _chromeGap
                    : chipBaseTop,
                left: 0,
                right: 0,
                child: const SafeArea(
                  child: Center(child: TripPathDismissChip()),
                ),
              ),

              // Top-right glass align-north button — mirrors the top-left
              // settings button (Plan 04-19). The built-in MapLibre compass
              // was disabled in MapWidget; this custom glass button owns the
              // top-right corner now. Icon rotates counter to the map
              // bearing so it always points to true north.
              const Positioned(
                top: _chromeRowTopInset,
                right: 16,
                child: SafeArea(child: AlignNorthButton()),
              ),
            ],

            // Bottom chrome — nav pill + FAB + (optional) recenter, all in
            // a single Column so their positions are structurally guaranteed
            // to line up (identical Row structure on each line).
            //
            // Hidden entirely while a region detail sheet is open so the glass
            // nav pill does not overlap the sheet card (2026-07-13), and while
            // the More pane is open (pill, More, FAB / stats, recenter, live
            // panel all hide — 2026-12-11).
            if (!regionSheetOpen && !morePaneOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Padding(
                  padding: EdgeInsets.only(bottom: navRowBottomPadding),
                  child: _BottomChrome(
                    navShell: navigationShell != null
                        ? BottomNavShell(
                            currentIndex: currentIndex,
                            onTap: navigationShell!.goBranch,
                            frosted: !isMapTab,
                          )
                        : const _LocalBottomNav(),
                    showFab: isMapTab,
                    showTripStats: isTripsTab,
                    showStats: isRegionsTab,
                    showRecenter: isMapTab,
                    showPanel: isMapTab,
                    frostedChrome: !isMapTab,
                  ),
                ),
              ),

            // More pane + dismiss barrier, topmost. The pane sits flush in the
            // More button's slot: left = row side inset, bottom = row bottom
            // padding, so pane bottom-left == button bottom-left.
            if (morePaneOpen)
              Positioned.fill(
                child: MorePaneLayer(
                  bottomOffset: navRowBottomPadding,
                  leftOffset: _chromeGap,
                  frosted: !isMapTab,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Phase-2 self-managed 3-tab pill.
///
/// Used when [MapScreen.navigationShell] is null — i.e., in isolated widget
/// tests that pump [MapScreen] directly without a [GoRouter] shell. In
/// production, the shell-driven path replaces this entirely.
class _LocalBottomNav extends StatefulWidget {
  const _LocalBottomNav();

  @override
  State<_LocalBottomNav> createState() => _LocalBottomNavState();
}

class _LocalBottomNavState extends State<_LocalBottomNav> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return BottomNavShell(
      currentIndex: _index,
      onTap: (i) => setState(() {
        _index = i;
      }),
    );
  }
}

/// Fixed-slot bottom chrome — live-panel (conditional), nav pill centered,
/// More button on the left (opens the More pane: Fahrzeuge / Tanken /
/// Kilometer), FAB anchored to the right, recenter button above the FAB.
///
/// Three-row Column:
///
///   Row 0 (live panel row): [phantom L | gap | LIVE PANEL (centered) | gap | phantom R ]
///   Row 1 (recenter row):   [phantom L | gap | phantom center | gap | RECENTER slot ]
///   Row 2 (main row):       [  MORE    | gap |     PILL      | gap |   FAB slot   ]
///
/// Both phantom-slot rows share IDENTICAL widths (`_fabSize`, flex, `_fabSize`)
/// so the recenter and FAB are structurally guaranteed to have the same X range.
///
/// `Flexible` is deliberately AVOIDED on the pill — it has intrinsic
/// size, and Flexible/Expanded caused transient 0-width layouts during
/// SnackBar / navigation transitions, which crashed
/// `liquid_glass_renderer` inside `Picture.toImageSync(0, h)`.
class _BottomChrome extends StatelessWidget {
  const _BottomChrome({
    required this.navShell,
    required this.showFab,
    required this.showTripStats,
    required this.showStats,
    required this.showRecenter,
    required this.showPanel,
    required this.frostedChrome,
  });

  /// True over the Trips / Regions lists (frosted glass), false over the map.
  final bool frostedChrome;

  final Widget navShell;
  final bool showFab;
  final bool showTripStats;
  final bool showStats;
  final bool showRecenter;
  final bool showPanel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _chromeGap),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 0: live tracking panel — centered above chrome, map tab only.
          if (showPanel) ...[
            const Center(child: LiveTrackingPanel()),
            const SizedBox(height: _chromeGap),
          ],
          // Row 1: recenter above the FAB slot.
          Row(
            children: [
              const SizedBox(width: _fabSize),
              const SizedBox(width: _chromeGap),
              const Expanded(child: SizedBox.shrink()),
              const SizedBox(width: _chromeGap),
              SizedBox(
                width: _fabSize,
                height: _fabSize,
                child: showRecenter
                    ? const _RecenterOrEmpty()
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          const SizedBox(height: _chromeGap),
          // Row 2: More button (left) + pill (centered) + FAB (right).
          Row(
            children: [
              SizedBox(
                width: _fabSize,
                height: _fabSize,
                child: MoreButton(size: _fabSize, frosted: frostedChrome),
              ),
              const SizedBox(width: _chromeGap),
              Expanded(child: Center(child: navShell)),
              const SizedBox(width: _chromeGap),
              SizedBox(
                width: _fabSize,
                height: _fabSize,
                child: showFab
                    ? const TripFab()
                    : showStats
                    ? const RegionStatsFab()
                    : showTripStats
                    ? const TripStatsFab()
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Renders the recenter button, or an empty box when location isn't
/// granted / user is already in follow mode. Kept as a widget so we can
/// read providers without rebuilding `_BottomChrome` itself.
class _RecenterOrEmpty extends ConsumerWidget {
  const _RecenterOrEmpty();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final permissionAsync = ref.watch(locationPermissionProvider);
    final cameraState = ref.watch(cameraStateProvider);

    final isGranted = permissionAsync.maybeWhen(
      data: (s) => s.isGranted || s.isLimited,
      orElse: () => false,
    );
    if (!isGranted) return const SizedBox.shrink();

    final isRecording = ref.watch(trackingStateProvider) is TrackingRecording;

    if (isRecording) {
      // Issue #12c: during an active recording the desired camera is heading-up
      // follow (locationAndHeading → native trackingGps). If that is NOT active
      // — because a tab-return remount or a user pan dropped follow — show the
      // button so the user can re-lock. Only heading-up follow hides it; passive
      // `location` follow during recording still offers the re-lock (it is not
      // the recording follow mode). This is a stable rule keyed off followMode,
      // so it does not flicker: it shows exactly when follow != locationAndHeading.
      final headingUpActive =
          cameraState.followMode == FollowMode.locationAndHeading;
      return headingUpActive ? const SizedBox.shrink() : const RecenterButton();
    }

    // Not recording: keep the existing behavior — hide while passively
    // following (location or locationAndHeading), show once the user pans away.
    final isFollowing =
        cameraState.followMode == FollowMode.location ||
        cameraState.followMode == FollowMode.locationAndHeading;

    if (isFollowing) return const SizedBox.shrink();
    return const RecenterButton();
  }
}
