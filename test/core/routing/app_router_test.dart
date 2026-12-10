import 'package:auto_explore/app.dart';
import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/map/presentation/providers/location_permission_provider.dart';
import 'package:auto_explore/features/map/presentation/widgets/bottom_nav_shell.dart';
import 'package:auto_explore/features/onboarding/data/onboarding_flag_repository.dart';
import 'package:auto_explore/features/onboarding/data/permission_service_provider.dart';
import 'package:auto_explore/features/trips/data/background_geolocation_facade_provider.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicle_setup_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../features/onboarding/fakes/fake_permission_service.dart';
import '../../helpers/fake_background_geolocation_facade.dart';
import '../../helpers/fake_maplibre_platform.dart';

/// Stub notifier that returns [PermissionStatus.granted] without calling
/// the permission_handler platform channel.
class _FakeLocationPermissionNotifier extends AsyncNotifier<PermissionStatus>
    implements LocationPermissionNotifier {
  @override
  Future<PermissionStatus> build() async => PermissionStatus.granted;

  @override
  Future<PermissionStatus> requestOnce() async => PermissionStatus.granted;

  @override
  Future<void> refresh() async {}
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    // Fake the MapLibre platform channel so MapWidget doesn't throw
    // MissingPluginException when MapScreen is loaded after onboarding.
    final prev = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = prev);
    MapLibrePlatform.createInstance = FakeMapLibrePlatform.new;
  });

  testWidgets('first launch: splash -> onboarding -> map shell', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Schema v12 startup gate: a vehicle exists, no legacy trips.
          vehicleSetupRequiredCheckProvider.overrideWithValue(
            () async => false,
          ),
          locationPermissionProvider.overrideWith(
            _FakeLocationPermissionNotifier.new,
          ),
          permissionServiceProvider.overrideWithValue(FakePermissionService()),
          backgroundGeolocationFacadeProvider.overrideWithValue(
            FakeBackgroundGeolocationFacade(),
          ),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));

    // Splash resolved into onboarding page 1 (3-page permission ladder).
    expect(
      find.textContaining('Standort während der Nutzung von Trailblazer'),
      findsOneWidget,
    );

    // Tap page 1 Continue.
    await tester.tap(find.text('Weiter').first);
    await tester.pumpAndSettle();

    // Page 2: Enable background location.
    expect(find.text('Standort im Hintergrund aktivieren'), findsOneWidget);
    await tester.tap(find.text('Standort im Hintergrund aktivieren'));
    await tester.pumpAndSettle();

    // Page 3: final step (Continue / Enable).
    final finalLabel = find.text('Weiter');
    final enableLabel = find.text('Aktivieren');
    if (finalLabel.evaluate().isNotEmpty) {
      await tester.tap(finalLabel);
    } else {
      await tester.tap(enableLabel);
    }
    await tester.pumpAndSettle();

    // MapScreen is active — BottomNavShell is the Dart-only landmark.
    expect(find.byType(BottomNavShell), findsOneWidget);
    expect(
      find.textContaining('Standort während der Nutzung von Trailblazer'),
      findsNothing,
    );
  });

  testWidgets('second launch: skips onboarding, lands on map shell', (
    tester,
  ) async {
    // Pre-set the onboarding_done flag to simulate a repeat launch.
    final repo = OnboardingFlagRepository(SharedPreferencesAsync());
    await repo.markDone();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Schema v12 startup gate: a vehicle exists, no legacy trips.
          vehicleSetupRequiredCheckProvider.overrideWithValue(
            () async => false,
          ),
          locationPermissionProvider.overrideWith(
            _FakeLocationPermissionNotifier.new,
          ),
          permissionServiceProvider.overrideWithValue(FakePermissionService()),
          backgroundGeolocationFacadeProvider.overrideWithValue(
            FakeBackgroundGeolocationFacade(),
          ),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));

    expect(find.byType(BottomNavShell), findsOneWidget);
    expect(
      find.textContaining('Standort während der Nutzung von Trailblazer'),
      findsNothing,
    );
  });

  testWidgets(
    'launch with no vehicle (or legacy trips): splash -> vehicle setup',
    (tester) async {
      final repo = OnboardingFlagRepository(SharedPreferencesAsync());
      await repo.markDone();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vehicleSetupRequiredCheckProvider.overrideWithValue(
              () async => true,
            ),
            vehiclesProvider.overrideWith(
              (ref) => Stream.value(const <Vehicle>[]),
            ),
            unassignedTripCountProvider.overrideWith((ref) => Stream.value(0)),
            locationPermissionProvider.overrideWith(
              _FakeLocationPermissionNotifier.new,
            ),
            permissionServiceProvider.overrideWithValue(
              FakePermissionService(),
            ),
            backgroundGeolocationFacadeProvider.overrideWithValue(
              FakeBackgroundGeolocationFacade(),
            ),
          ],
          child: const App(),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));

      expect(find.byType(VehicleSetupScreen), findsOneWidget);
      expect(find.byType(BottomNavShell), findsNothing);
    },
  );
}
