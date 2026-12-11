import 'package:auto_explore/app.dart';
import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/core/prefs/app_prefs.dart';
import 'package:auto_explore/core/routing/app_router.dart';
import 'package:auto_explore/features/admin/data/admin_bundle_refresher.dart';
import 'package:auto_explore/features/admin/data/admin_region_providers.dart';
import 'package:auto_explore/features/coverage/data/coverage_overlay_providers.dart';
import 'package:auto_explore/features/coverage/data/coverage_providers.dart';
import 'package:auto_explore/features/map/data/tile_provider_config.dart';
import 'package:auto_explore/features/map/presentation/providers/location_permission_provider.dart';
import 'package:auto_explore/features/map/presentation/providers/map_style_provider.dart';
import 'package:auto_explore/features/map/presentation/providers/more_pane_open_provider.dart';
import 'package:auto_explore/features/map/presentation/widgets/bottom_nav_shell.dart';
import 'package:auto_explore/features/map/presentation/widgets/focus_area_pill.dart';
import 'package:auto_explore/features/onboarding/data/onboarding_flag_repository.dart';
import 'package:auto_explore/features/onboarding/data/permission_service_provider.dart';
import 'package:auto_explore/features/regions/domain/region_coverage.dart';
import 'package:auto_explore/features/regions/presentation/providers/region_browser_provider.dart';
import 'package:auto_explore/features/settings/data/backup_service_provider.dart';
import 'package:auto_explore/features/settings/data/file_platform_provider.dart';
import 'package:auto_explore/features/startup/data/global_recalc_progress_provider.dart';
import 'package:auto_explore/features/trips/domain/trip_list_item.dart';
import 'package:auto_explore/features/trips/presentation/providers/inbox_providers.dart';
import 'package:auto_explore/features/trips/presentation/widgets/history_empty_state.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/odometer_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicle_setup_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../helpers/fake_maplibre_platform.dart';
import '../onboarding/fakes/fake_permission_service.dart';
import '../settings/fakes/fake_backup_service.dart';
import '../settings/fakes/fake_file_platform.dart';

/// Stub notifier that returns [PermissionStatus.granted] without hitting the
/// permission_handler platform channel.
class _FakeLocationPermissionNotifier extends AsyncNotifier<PermissionStatus>
    implements LocationPermissionNotifier {
  @override
  Future<PermissionStatus> build() async => PermissionStatus.granted;

  @override
  Future<PermissionStatus> requestOnce() async => PermissionStatus.granted;

  @override
  Future<void> refresh() async {}
}

/// Minimal [AdminBundleRefresher] fake — never hits Overpass.
class _FakeAdminBundleRefresher implements AdminBundleRefresher {
  @override
  dynamic noSuchMethod(Invocation invocation) async => null;

  @override
  Future<void> refreshFromOverpass() async {}
}

/// Stub [GlobalRecalcNotifier] that stays null so `GlobalRecalcBanner` renders
/// nothing. The full [App] runs `_runStartupMigrations()` on the first frame,
/// which drives this provider to a non-null state via its `start*/update*`
/// calls; a non-null state renders a `LinearProgressIndicator` in the banner
/// (indeterminate while a phase is in flight) whose animation makes
/// `pumpAndSettle` never settle (the headless recompute never completes to
/// clear it). EVERY mutator is no-op'd so the state is provably held at null and
/// the banner stays a `SizedBox.shrink()` regardless of which migration phase
/// (rematch / recompute / tile-fetch / overlay / geometry-backfill) fires.
class _NullGlobalRecalcNotifier extends GlobalRecalcNotifier {
  @override
  GlobalRecalcState? build() => null;

  @override
  void startRematching(int total) {}

  @override
  void updateRematching(int done, int total) {}

  @override
  void startRecomputing() {}

  @override
  void updateRecomputing(int done, int total) {}

  @override
  void startOverlayFetch() {}

  @override
  void updateOverlayFetch(int done, int total) {}

  @override
  void clearOverlayFetch() {}

  @override
  void startGeometryBackfill() {}

  @override
  void updateGeometryBackfill(int done, int total) {}

  @override
  void clear() {}
}

/// Pumps the full [App] with onboarding already complete and all platform
/// channels faked, then settles past the splash screen.
///
/// Returns after the router has settled on the map shell (`/`).
Future<void> pumpAppAtMapShell(WidgetTester tester) async {
  // Pre-set the onboarding_done flag so splash navigates directly to `/`.
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final repo = OnboardingFlagRepository(SharedPreferencesAsync());
  await repo.markDone();

  // Stamp every one-shot startup-migration version to current so
  // App._runStartupMigrations() skips them all. Without this the stamps are
  // absent (0/null) in the fresh in-memory prefs, so on the first frame EACH
  // migration runs — the matcher re-match and coverage recompute spawn their
  // background ISOLATES, whose open ReceivePorts keep `pumpAndSettle` from ever
  // settling (10-minute timeout) and whose teardown leaves a pending timer.
  // This routing test does not exercise migrations, so skipping them is correct.
  final prefs = AppPrefs(SharedPreferencesAsync());
  await prefs.setStuckFetchRecoveryVersion(
    AppPrefs.kCurrentStuckFetchRecoveryVersion,
  );
  await prefs.setMatcherRematchVersion(AppPrefs.kCurrentMatcherRematchVersion);
  await prefs.setCoverageRecomputeVersion(
    AppPrefs.kCurrentCoverageRecomputeVersion,
  );
  await prefs.setWayGeometryBackfillVersion(
    AppPrefs.kCurrentWayGeometryBackfillVersion,
  );

  // In-memory DB so SettingsScreen (and its child sections) can render
  // without hitting the drift_flutter path_provider channel.
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        // Schema v12 startup gate: a vehicle exists, no legacy trips.
        vehicleSetupRequiredCheckProvider.overrideWithValue(() async => false),
        locationPermissionProvider.overrideWith(
          _FakeLocationPermissionNotifier.new,
        ),
        // Fixture MapTiler config with a non-empty key so mapStyleUrlProvider
        // returns a well-formed URL (no debug assertion trip).
        tileProviderConfigProvider.overrideWithValue(
          const TileProviderConfig(
            lightStyle: MapTilerStyle.dataviz,
            darkStyle: MapTilerStyle.datavizDark,
            apiKey: 'test-key',
          ),
        ),
        // Trips tab (06-05) mounts the real TripsScreen, whose Inbox/History
        // tabs watch Drift-backed streams + compute()-backed reverse-geocoding.
        // Override the three inbox streams with empty/zero so the tab settles
        // instantly to its empty state instead of hanging pumpAndSettle on a
        // never-completing DB/isolate future.
        inboxTripsProvider.overrideWith(
          (ref) => Stream.value(const <TripListItem>[]),
        ),
        historyTripsProvider.overrideWith(
          (ref) => Stream.value(const <TripListItem>[]),
        ),
        inFlightCountProvider.overrideWith((ref) => Stream.value(0)),
        // RegionsScreen (08-05) mounts regionBrowserProvider which loads
        // AdminRegionLookup (asset bundle) — override so the tab settles
        // instantly to the empty state instead of hanging pumpAndSettle on the
        // asset-bundle load (12 MB, not available in headless tests).
        regionBrowserProvider.overrideWith(
          (ref) => Stream.value(const <RegionCoverage>[]),
        ),
        // In-memory DB so DB-backed providers (map chrome, settings) can
        // render without a real Drift file.
        appDatabaseProvider.overrideWithValue(db),
        // Schema v12: per-vehicle providers — stub the active vehicle so no
        // DB-backed stream is opened under fake_async (pending-timer trap).
        activeVehicleIdProvider.overrideWithValue(1),
        // Settings (pushed in one test) lists the vehicles — stub the stream.
        vehiclesProvider.overrideWith((ref) => Stream.value(const <Vehicle>[])),
        // The Kilometer screen (pushed from the More pane in one test) reads
        // the active vehicle + its readings — stub both streams so no Drift
        // watch is opened (pending-timer trap).
        activeVehicleProvider.overrideWith((ref) => Stream.value(null)),
        activeVehicleOdometerReadingsProvider.overrideWith(
          (ref) => Stream.value(const <OdometerReading>[]),
        ),
        // tripsUnionBoundsProvider is a StreamProvider wrapping a Drift watch
        // query. With an in-memory DB now wired, the stream successfully opens
        // and Drift schedules a cleanup timer on dispose, which the test
        // harness treats as a pending-timer failure. Override with an empty
        // stream so no Drift stream subscription is ever created here.
        tripsUnionBoundsProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        // drivenWayIntervalsRevisionProvider (2026-07-30) is a StreamProvider
        // wrapping DrivenWayIntervalsDao.watchRevision() — another Drift
        // .watch() over the in-memory DB, now watched by
        // coverageOverlayDataProvider. Same pending-timer trap as
        // tripsUnionBoundsProvider above: Drift schedules a StreamQueryStore
        // cleanup timer on dispose. Override with an empty stream so no Drift
        // subscription is ever created here.
        drivenWayIntervalsRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        // drivenWayGeometryRevisionProvider (v10, 2026-08-15) is the second
        // Drift .watch() that coverageOverlayDataProvider subscribes to
        // (DrivenWayGeometryDao.watchRevision()). Same StreamQueryStore
        // cleanup-timer trap as drivenWayIntervalsRevisionProvider above — it
        // was added after this test's stub list and never mirrored here, so its
        // Drift watch left a pending timer at teardown ("A Timer is still
        // pending…"). Override with an empty stream so no Drift subscription is
        // created.
        drivenWayGeometryRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        // FocusAreaPill → FocusPillNotifier.build() ref.listens
        // coverageCacheStreamProvider, a Drift .watch() over the in-memory DB.
        // On dispose Drift schedules a StreamQueryStore cleanup timer, which the
        // harness flags as a pending timer (same reason tripsUnionBoundsProvider
        // above is stubbed). Override with an empty stream so no Drift watch
        // subscription is created.
        coverageCacheStreamProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        // SettingsScreen sections that hit platform channels:
        backupServiceProvider.overrideWithValue(FakeBackupService()),
        filePlatformProvider.overrideWithValue(FakeFilePlatform()),
        permissionServiceProvider.overrideWithValue(FakePermissionService()),
        // DataManagementSection calls adminBundleRefresherProvider — avoid
        // the real Overpass HTTP client + path_provider channels.
        adminBundleRefresherProvider.overrideWithValue(
          _FakeAdminBundleRefresher(),
        ),
        // App._runStartupMigrations() sets globalRecalcProgressProvider non-null
        // on the first frame, which makes GlobalRecalcBanner render an
        // indeterminate LinearProgressIndicator that animates forever →
        // pumpAndSettle never settles. Hold it null so the banner stays hidden.
        globalRecalcProgressProvider.overrideWith(
          _NullGlobalRecalcNotifier.new,
        ),
      ],
      child: const App(),
    ),
  );
  await tester.pumpAndSettle(const Duration(seconds: 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final prev = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = prev);
    MapLibrePlatform.createInstance = FakeMapLibrePlatform.new;
  });

  group('Router shell — StatefulShellRoute tab navigation (02-06)', () {
    testWidgets(
      'map shell lands on Map tab: FocusAreaPill + BottomNavShell visible',
      (tester) async {
        await pumpAppAtMapShell(tester);

        // Map tab active: chrome is visible.
        expect(find.byType(FocusAreaPill), findsOneWidget);
        expect(find.byType(BottomNavShell), findsOneWidget);
        // Onboarding text + the Inbox empty-state are NOT present on the map.
        expect(find.text('Welcome to Trailblazer'), findsNothing);
        expect(find.text('Keine Fahrten ausstehend'), findsNothing);
      },
    );

    testWidgets('tapping Trips tab shows TripsScreen and hides map chrome', (
      tester,
    ) async {
      await pumpAppAtMapShell(tester);

      // Tap the Trips tab inside the bottom pill.
      await tester.tap(find.text('Fahrten'));
      await tester.pumpAndSettle();

      // Real TripsScreen is visible: the Inbox/History sub-tabs were removed
      // (2026-07-13), so with empty history the HistoryEmptyState renders.
      // The nav labels ('Trips') remain in the bottom pill.
      expect(find.byType(HistoryEmptyState), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      // Bottom nav pill is still visible (always rendered).
      expect(find.byType(BottomNavShell), findsOneWidget);
      // Chrome is hidden on non-map tabs.
      expect(find.byType(FocusAreaPill), findsNothing);
    });

    testWidgets('tapping Map tab returns chrome + hides TripsScreen', (
      tester,
    ) async {
      await pumpAppAtMapShell(tester);

      // Navigate to Trips, then back to Map.
      await tester.tap(find.text('Fahrten'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Karte'));
      await tester.pumpAndSettle();

      // Map chrome is visible again.
      expect(find.byType(FocusAreaPill), findsOneWidget);
      // TripsScreen empty-state is gone.
      expect(find.text('Keine Fahrten ausstehend'), findsNothing);
    });

    testWidgets('tapping Regions tab shows RegionsScreen placeholder', (
      tester,
    ) async {
      await pumpAppAtMapShell(tester);

      await tester.tap(find.text('Regionen'));
      await tester.pumpAndSettle();

      // RegionsScreen (08-05) replaced the stub — shows the empty-state
      // message when no regions have been driven yet.
      expect(
        find.text(
          'Noch keine befahrenen Regionen.\nFahre eine Strecke, um Regionen zu sehen.',
        ),
        findsOneWidget,
      );
      expect(find.byType(FocusAreaPill), findsNothing);
    });

    testWidgets('tapping settings button navigates to /settings', (
      tester,
    ) async {
      // Expand the surface so the SettingsScreen ListView mounts all sections
      // eagerly — the Phase 9 screen has 5 sections; 'ABOUT' is the 5th and
      // is lazy-off-viewport in the default 800×600 test surface.
      await tester.binding.setSurfaceSize(const Size(800, 4000));
      addTearDown(() => tester.binding.setSurfaceSize(const Size(800, 600)));

      await pumpAppAtMapShell(tester);

      // Settings button is visible on Map tab.
      // The button's Semantics label is 'Settings'.
      await tester.tap(find.bySemanticsLabel('Einstellungen'));
      await tester.pumpAndSettle();

      // Assert we landed on the Settings screen — the About section header
      // ('ABOUT') is a stable landmark surfaced in Phase 2 for map-attribution
      // credits (Protomaps / OSM). Content beneath will grow in Phase 10.
      expect(find.text('ÜBER'), findsOneWidget);
    });

    testWidgets(
      'More pane: a destination opened from Trips returns to Trips with the '
      'pane still open',
      (tester) async {
        await pumpAppAtMapShell(tester);
        await tester.tap(find.text('Fahrten'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('more-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('more-pane')), findsOneWidget);

        await tester.tap(find.byKey(const Key('more-pane-/odometer')));
        await tester.pumpAndSettle();
        expect(find.byType(OdometerScreen), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(OdometerScreen)),
        );
        expect(container.read(morePaneOpenProvider), isTrue);

        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();

        expect(find.byType(OdometerScreen), findsNothing);
        expect(
          container.read(appRouterProvider).state.matchedLocation,
          '/trips',
        );
        expect(find.byType(HistoryEmptyState), findsOneWidget);
        expect(find.byKey(const Key('more-pane')), findsOneWidget);
        // Bottom chrome stays hidden until the pane is dismissed.
        expect(find.byType(BottomNavShell), findsNothing);

        // Android back closes the pane instead of leaving the screen.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(morePaneOpenProvider), isFalse);
        expect(find.byType(BottomNavShell), findsOneWidget);
        expect(find.byType(HistoryEmptyState), findsOneWidget);
      },
    );
  });
}
