// Widget tests for the vehicle feature screens (OdoStat merge): vehicles
// management, refuels, odometer, vehicle setup gate and the settings section.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/app_database_providers.dart';
import 'package:auto_explore/core/errors/result.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_action_button.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_providers.dart';
import 'package:auto_explore/features/regions/data/coverage_compute_service.dart';
import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/presentation/providers/tracking_state_provider.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:auto_explore/features/vehicles/presentation/odometer_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/refuels_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicle_setup_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicles_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/active_vehicle_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meta/meta.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../helpers/fake_tracking_notifier.dart';
import '../../../helpers/test_database.dart';

class _MockComputeService extends Mock implements CoverageComputeService {}

/// Lets Drift deliver its stream emits (real async) and pumps ~1 s of frames.
Future<void> settle(WidgetTester tester) async {
  // Multi-step DB work (e.g. a transaction followed by a navigation) needs
  // several real-time slices, each followed by a frame.
  for (var slice = 0; slice < 20; slice++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late AppDatabase db;
  late VehiclesDao dao;
  late _MockComputeService computeService;

  setUp(() async {
    // The Kilometer list reads its interpolation toggle from AppPrefs.
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    db = createInMemoryDatabase();
    dao = VehiclesDao(db);
    computeService = _MockComputeService();
    when(
      () => computeService.recompute(
        onProgress: any(named: 'onProgress'),
        onTileFetch: any(named: 'onTileFetch'),
      ),
    ).thenAnswer((_) async => const Ok(0));
  });

  // Closed inside each test by [dbTestWidgets] (Drift's advice for widget
  // tests); this is a safety net for a test that failed before that.
  tearDown(() async => db.close());

  /// [testWidgets] for screens backed by a real Drift database. After the
  /// body it unmounts the tree, lets fake time fire the zero-duration timer
  /// Drift schedules when a stream subscription closes, and closes the
  /// database — otherwise the binding reports a pending timer.
  @isTest
  void dbTestWidgets(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(db.close);
      await tester.pump(const Duration(milliseconds: 1));
    });
  }

  /// Pumps [screen] at `/` inside a router that also knows the routes the
  /// screens navigate to.
  Future<GoRouter> pumpScreen(
    WidgetTester tester,
    Widget screen, {
    bool recording = false,
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => screen),
        GoRoute(
          path: '/vehicles',
          builder: (_, _) => const VehiclesScreen(),
        ),
        GoRoute(
          path: '/vehicle-setup',
          builder: (_, _) => const Text('setup-route'),
        ),
        GoRoute(
          path: '/refuels/stats',
          builder: (_, _) => const Text('refuel-stats-route'),
        ),
        GoRoute(
          path: '/odometer/stats',
          builder: (_, _) => const Text('odometer-stats-route'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          coverageComputeServiceProvider.overrideWithValue(computeService),
          trackingStateProvider.overrideWith(
            () => FakeTrackingNotifier(
              recording ? fakeRecordingState() : const TrackingIdle(),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settle(tester);
    return router;
  }

  // Drift streams + tester: run DB work outside the fake-async zone.
  //
  // pumpAndSettle can't be used with a real (in-memory) Drift database: its
  // queries complete on real async I/O, which never happens inside the
  // widget tester's fake-async zone — a loading spinner would spin forever.
  // [settle] alternates short real-time slices (Drift emits) with frame pumps
  // (animations, dialogs, sheets advance).
  Future<T> dbWork<T>(WidgetTester tester, Future<T> Function() work) async =>
      (await tester.runAsync(work)) as T;

  group('VehiclesScreen', () {
    dbTestWidgets('lists vehicles and marks the active one', (tester) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel Astra'));
      await dbWork(tester, () => seedVehicle(db, name: 'Mercedes'));

      await pumpScreen(tester, const VehiclesScreen());

      expect(find.text('Opel Astra'), findsOneWidget);
      expect(find.text('Mercedes'), findsOneWidget);
      expect(find.text('Aktiv'), findsOneWidget);
    });

    dbTestWidgets('delete asks for confirmation with the data counts and '
        'removes the vehicle with its data', (tester) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      final mercedesId = await dbWork(
        tester,
        () => seedVehicle(db, name: 'Mercedes'),
      );
      await dbWork(
        tester,
        () => dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20261201,
            vehicleId: mercedesId,
            cost: 20,
            amount: 10,
            fuelType: FuelType.superE10,
          ),
        ),
      );

      await pumpScreen(tester, const VehiclesScreen());
      await tester.tap(find.byKey(Key('vehicle-menu-$mercedesId')));
      await settle(tester);
      await tester.tap(find.text('Löschen'));
      await settle(tester);

      expect(find.byKey(const Key('delete-vehicle-counts')), findsOneWidget);
      expect(find.textContaining('1 Tank-/Ladevorgänge'), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete-vehicle-confirm')));
      await settle(tester);

      final remaining = await dbWork(tester, dao.getAll);
      expect(remaining.map((v) => v.id), [opelId]);
      expect(await dbWork(tester, () => db.select(db.refuels).get()), isEmpty);
      verify(
        () => computeService.recompute(
          onProgress: any(named: 'onProgress'),
          onTileFetch: any(named: 'onTileFetch'),
        ),
      ).called(1);
    });

    dbTestWidgets('cancelling the delete dialog keeps everything', (
      tester,
    ) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const VehiclesScreen());

      await tester.tap(find.byKey(Key('vehicle-menu-$opelId')));
      await settle(tester);
      await tester.tap(find.text('Löschen'));
      await settle(tester);
      await tester.tap(find.text('Abbrechen'));
      await settle(tester);

      expect(await dbWork(tester, dao.getAll), hasLength(1));
    });

    dbTestWidgets('delete is refused while a trip records', (tester) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const VehiclesScreen(), recording: true);

      await tester.tap(find.byKey(Key('vehicle-menu-$opelId')));
      await settle(tester);
      await tester.tap(find.text('Löschen'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('delete-vehicle-confirm')));
      await settle(tester);

      expect(await dbWork(tester, dao.getAll), hasLength(1));
      expect(find.textContaining('Während einer Aufzeichnung'), findsOneWidget);
    });

    dbTestWidgets('adding a vehicle via the form', (tester) async {
      await pumpScreen(tester, const VehiclesScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('vehicle-form-name')),
        'Golf',
      );
      await tester.enterText(
        find.byKey(const Key('vehicle-form-mileage')),
        '12.500',
      );
      await tester.tap(find.text('Diesel'));
      await tester.tap(find.byKey(const Key('vehicle-form-save')));
      await settle(tester);

      final vehicle = (await dbWork(tester, dao.getAll)).single;
      expect(vehicle.name, 'Golf');
      expect(vehicle.initialMileage, 12500);
      expect(vehicle.propulsionType, PropulsionType.diesel);
      expect(vehicle.isActive, isTrue, reason: 'first vehicle becomes active');
    });

    dbTestWidgets('acquisition date and start mileage are optional', (
      tester,
    ) async {
      await pumpScreen(tester, const VehiclesScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('vehicle-form-name')),
        'Papas Auto',
      );
      await tester.tap(find.byKey(const Key('vehicle-form-save')));
      await settle(tester);

      final vehicle = (await dbWork(tester, dao.getAll)).single;
      expect(vehicle.name, 'Papas Auto');
      expect(vehicle.acquisitionDate, isNull);
      expect(vehicle.initialMileage, isNull);
      // The list shows no "seit …" for an unknown acquisition date.
      expect(find.textContaining('seit'), findsNothing);
    });

    dbTestWidgets('editing can clear a known acquisition date', (
      tester,
    ) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const VehiclesScreen());

      await tester.tap(find.byKey(Key('vehicle-tile-$opelId')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('optional-date-clear')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('vehicle-form-save')));
      await settle(tester);

      expect((await dbWork(tester, dao.getAll)).single.acquisitionDate, isNull);
    });

    dbTestWidgets(
      'the add button is the round glass button with a white icon',
      (
        tester,
      ) async {
        await pumpScreen(tester, const VehiclesScreen());

        final button = find.byKey(const Key('vehicle-feature-add'));
        expect(tester.widget(button), isA<GlassActionButton>());
        final icon = tester.widget<Icon>(
          find.descendant(of: button, matching: find.byType(Icon)),
        );
        final context = tester.element(button);
        expect(icon.color, Theme.of(context).colorScheme.onSurface);
        expect(icon.size, kGlassActionIconSize);
        expect(find.byType(FloatingActionButton), findsNothing);
      },
    );

    dbTestWidgets('the form rejects an empty and a duplicate name', (
      tester,
    ) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const VehiclesScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('vehicle-form-save')));
      await settle(tester);
      expect(find.text('Bitte einen Namen eingeben'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vehicle-form-name')),
        'Opel',
      );
      await tester.tap(find.byKey(const Key('vehicle-form-save')));
      await settle(tester);
      expect(find.textContaining('gibt es schon'), findsOneWidget);
      expect(await dbWork(tester, dao.getAll), hasLength(1));
    });
  });

  group('RefuelsScreen', () {
    dbTestWidgets("shows only the active vehicle's refuels", (tester) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      final mercedesId = await dbWork(
        tester,
        () => seedVehicle(db, name: 'Mercedes'),
      );
      for (final (vehicleId, cost) in [(opelId, 38.97), (mercedesId, 11.11)]) {
        await dbWork(
          tester,
          () => dao.insertRefuel(
            RefuelsCompanion.insert(
              date: 20260905,
              vehicleId: vehicleId,
              cost: cost,
              amount: 17.1,
              fuelType: FuelType.superE10,
            ),
          ),
        );
      }

      await pumpScreen(tester, const RefuelsScreen());

      expect(find.textContaining('38,97 €'), findsOneWidget);
      expect(find.textContaining('11,11 €'), findsNothing);
      expect(find.text('Opel'), findsOneWidget, reason: 'vehicle subtitle');
    });

    dbTestWidgets('a new entry can be saved for a NON-active vehicle via the '
        'form dropdown — it does not appear in the active list', (
      tester,
    ) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      final mercedesId = await dbWork(
        tester,
        () => seedVehicle(db, name: 'Mercedes'),
      );
      await pumpScreen(tester, const RefuelsScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('entry-form-vehicle')));
      await settle(tester);
      await tester.tap(find.text('Mercedes').last);
      await settle(tester);
      await tester.enterText(find.byKey(const Key('refuel-form-amount')), '30');
      await tester.enterText(
        find.byKey(const Key('refuel-form-cost')),
        '45,50',
      );
      await tester.pump();
      expect(find.text('1,52 €/l'), findsOneWidget, reason: 'live unit price');
      await tester.tap(find.byKey(const Key('refuel-form-save')));
      await settle(tester);

      final saved = (await dbWork(
        tester,
        () => db.select(db.refuels).get(),
      )).single;
      expect(saved.vehicleId, mercedesId);
      expect(saved.cost, 45.5);
      expect(saved.amount, 30);
      expect(find.textContaining('45,50 €'), findsNothing);
    });

    dbTestWidgets('the stats button opens the Tanken analysis — also for an '
        'archived vehicle', (tester) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel', archived: true));
      await pumpScreen(tester, const RefuelsScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-stats')));
      await settle(tester);
      expect(find.text('refuel-stats-route'), findsOneWidget);
    });

    dbTestWidgets('no stats button without a vehicle', (tester) async {
      await pumpScreen(tester, const RefuelsScreen());
      expect(find.byKey(const Key('vehicle-feature-stats')), findsNothing);
    });

    dbTestWidgets('invalid amounts are rejected', (tester) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const RefuelsScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('refuel-form-save')));
      await settle(tester);

      expect(find.text('Ungültig'), findsNWidgets(2));
      expect(await dbWork(tester, () => db.select(db.refuels).get()), isEmpty);
    });

    dbTestWidgets('an archived active vehicle is read-only', (tester) async {
      final opelId = await dbWork(
        tester,
        () => seedVehicle(db, name: 'Opel', archived: true),
      );
      await dbWork(
        tester,
        () => dao.insertRefuel(
          RefuelsCompanion.insert(
            date: 20260905,
            vehicleId: opelId,
            cost: 38.97,
            amount: 17.1,
            fuelType: FuelType.superE10,
          ),
        ),
      );

      await pumpScreen(tester, const RefuelsScreen());

      expect(find.textContaining('38,97 €'), findsOneWidget);
      expect(find.text('Opel · archiviert'), findsOneWidget);
      expect(find.byKey(const Key('vehicle-feature-add')), findsNothing);
      expect(find.byType(Dismissible), findsNothing);
    });
  });

  group('OdometerScreen', () {
    dbTestWidgets('lists readings newest first with the distance in between', (
      tester,
    ) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      for (final (date, value) in [(20260101, 160000), (20261001, 168000)]) {
        await dbWork(
          tester,
          () => dao.insertOdometerReading(
            OdometerReadingsCompanion.insert(
              date: date,
              vehicleId: opelId,
              value: value,
            ),
          ),
        );
      }

      await pumpScreen(tester, const OdometerScreen());

      expect(find.text('168.000 km'), findsOneWidget);
      expect(find.textContaining('+8.000 km'), findsOneWidget);
    });

    Future<int> seedReadings(
      WidgetTester tester,
      List<(int, int)> readings,
    ) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      for (final (date, value) in readings) {
        await dbWork(
          tester,
          () => dao.insertOdometerReading(
            OdometerReadingsCompanion.insert(
              date: date,
              vehicleId: opelId,
              value: value,
            ),
          ),
        );
      }
      return opelId;
    }

    dbTestWidgets('month-starts: real 1st highlighted, gaps interpolated and '
        'read-only', (tester) async {
      await seedReadings(tester, [(20260101, 160000), (20260315, 166000)]);
      await pumpScreen(tester, const OdometerScreen());

      expect(
        find.byIcon(Icons.event_available),
        findsOneWidget,
        reason: '1 Jan is a real month-start reading',
      );
      final interpolated = find.byKey(
        const Key('odometer-interpolated-20260301'),
      );
      expect(interpolated, findsOneWidget);
      expect(
        find.byKey(const Key('odometer-interpolated-20260201')),
        findsOneWidget,
      );
      expect(find.text('01.03.2026 · interpoliert'), findsOneWidget);
      expect(tester.widget<ListTile>(interpolated).onTap, isNull);
      expect(
        find.ancestor(of: interpolated, matching: find.byType(Dismissible)),
        findsNothing,
      );
      // The real delta still spans the previous REAL reading.
      expect(find.textContaining('+6.000 km'), findsOneWidget);

      await tester.tap(interpolated);
      await settle(tester);
      expect(find.byKey(const Key('odometer-form-save')), findsNothing);
    });

    dbTestWidgets('toggle hides and shows the interpolated rows', (
      tester,
    ) async {
      await seedReadings(tester, [(20260115, 1000), (20260315, 3000)]);
      await pumpScreen(tester, const OdometerScreen());
      expect(find.textContaining('interpoliert'), findsNWidgets(2));

      await tester.tap(find.byKey(const Key('odometer-interpolation-toggle')));
      await settle(tester);
      expect(find.textContaining('interpoliert'), findsNothing);

      await tester.tap(find.byKey(const Key('odometer-interpolation-toggle')));
      await settle(tester);
      expect(find.textContaining('interpoliert'), findsNWidgets(2));
    });

    dbTestWidgets('no toggle with fewer than two readings', (tester) async {
      await seedReadings(tester, [(20260115, 1000)]);
      await pumpScreen(tester, const OdometerScreen());
      expect(
        find.byKey(const Key('odometer-interpolation-toggle')),
        findsNothing,
      );
    });

    dbTestWidgets('the stats button opens the Kilometer analysis', (
      tester,
    ) async {
      await seedReadings(tester, [(20260115, 1000)]);
      await pumpScreen(tester, const OdometerScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-stats')));
      await settle(tester);
      expect(find.text('odometer-stats-route'), findsOneWidget);
    });

    dbTestWidgets('adds a reading', (tester) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(tester, const OdometerScreen());

      await tester.tap(find.byKey(const Key('vehicle-feature-add')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const Key('odometer-form-value')),
        '170.250',
      );
      await tester.tap(find.byKey(const Key('odometer-form-save')));
      await settle(tester);

      final saved = (await dbWork(
        tester,
        () => db.select(db.odometerReadings).get(),
      )).single;
      expect(saved.vehicleId, opelId);
      expect(saved.value, 170250);
    });
  });

  group('VehicleSetupScreen', () {
    dbTestWidgets('with legacy trips: asks which vehicle they belong to and '
        'assigns them', (tester) async {
      final opelId = await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await dbWork(tester, () => seedVehicle(db, name: 'Mercedes'));
      for (var i = 0; i < 3; i++) {
        await dbWork(
          tester,
          () => db
              .into(db.trips)
              .insert(TripsCompanion.insert(startedAt: DateTime(2026, 12))),
        );
      }

      final router = await pumpScreen(tester, const VehicleSetupScreen());

      expect(find.text('3 vorhandene Fahrten gehören zu:'), findsOneWidget);
      await tester.tap(find.byKey(const Key('setup-finish')));
      await settle(tester);

      final trips = await dbWork(tester, () => db.select(db.trips).get());
      expect(trips.every((t) => t.vehicleId == opelId), isTrue);
      expect((await dbWork(tester, dao.getActive))!.id, opelId);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/');
    });

    dbTestWidgets('without vehicles: only the create / import actions', (
      tester,
    ) async {
      await pumpScreen(tester, const VehicleSetupScreen());

      expect(find.byKey(const Key('setup-import-odostat')), findsOneWidget);
      expect(find.byKey(const Key('setup-add-vehicle')), findsOneWidget);
      expect(find.byKey(const Key('setup-finish')), findsNothing);
    });
  });

  group('ActiveVehicleSection', () {
    dbTestWidgets('switches the active vehicle', (tester) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      final mercedesId = await dbWork(
        tester,
        () => seedVehicle(db, name: 'Mercedes'),
      );
      await pumpScreen(
        tester,
        const Scaffold(body: ActiveVehicleSection()),
      );

      await tester.tap(find.text('Opel'));
      await settle(tester);
      await tester.tap(find.text('Mercedes').last);
      await settle(tester);

      expect((await dbWork(tester, dao.getActive))!.id, mercedesId);
    });

    dbTestWidgets('is locked while a trip records', (tester) async {
      await dbWork(tester, () => seedVehicle(db, name: 'Opel'));
      await pumpScreen(
        tester,
        const Scaffold(body: ActiveVehicleSection()),
        recording: true,
      );

      expect(find.text('Während einer Aufzeichnung gesperrt'), findsOneWidget);
    });
  });
}
