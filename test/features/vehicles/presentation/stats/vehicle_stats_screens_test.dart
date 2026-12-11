// Widget tests for the Tanken / Kilometer analysis pages (2026-12-11).
// The list providers are overridden with fixed data — no Drift, so
// pumpAndSettle is safe here.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:auto_explore/features/vehicles/presentation/odometer_stats_screen.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/refuel_stats_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Vehicle vehicleFixture({
  PropulsionType propulsionType = PropulsionType.petrol,
  int? initialMileage,
}) => Vehicle(
  id: 1,
  name: 'Opel Astra',
  propulsionType: propulsionType,
  initialMileage: initialMileage,
  isArchived: false,
  isActive: true,
);

Refuel refuelFixture(int id, int date, double cost, double amount) => Refuel(
  id: id,
  date: date,
  vehicleId: 1,
  cost: cost,
  amount: amount,
  fuelType: FuelType.superE10,
);

OdometerReading readingFixture(int id, int date, int value) =>
    OdometerReading(id: id, date: date, vehicleId: 1, value: value);

Future<void> pumpStatsScreen(
  WidgetTester tester,
  Widget screen, {
  required Vehicle? vehicle,
  List<Refuel> refuels = const [],
  List<OdometerReading> readings = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeVehicleProvider.overrideWith((ref) => Stream.value(vehicle)),
        activeVehicleRefuelsProvider.overrideWith(
          (ref) => Stream.value(refuels),
        ),
        activeVehicleOdometerReadingsProvider.overrideWith(
          (ref) => Stream.value(readings),
        ),
        statsTodayProvider.overrideWithValue(DateTime(2026, 2, 15)),
      ],
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

Finder kpiValue(String key, String text) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.text(text),
);

void main() {
  group('RefuelStatsScreen', () {
    final refuels = [
      refuelFixture(3, 20260115, 60.5, 31.2),
      refuelFixture(2, 20260105, 50, 30),
      refuelFixture(1, 20240310, 99.99, 40),
    ];

    testWidgets('German KPI formatting for the 12-month range', (
      tester,
    ) async {
      await pumpStatsScreen(
        tester,
        const RefuelStatsScreen(),
        vehicle: vehicleFixture(),
        refuels: refuels,
      );

      expect(find.text('Tanken-Analyse'), findsOneWidget);
      expect(find.text('Opel Astra'), findsOneWidget);
      expect(kpiValue('refuel-kpi-total-cost', '110,50 €'), findsOneWidget);
      expect(kpiValue('refuel-kpi-total-amount', '61,20 l'), findsOneWidget);
      expect(kpiValue('refuel-kpi-count', '2'), findsOneWidget);
      expect(kpiValue('refuel-kpi-average-days', '10,0 Tage'), findsOneWidget);
      expect(find.text('Preis pro Liter'), findsOneWidget);
      expect(find.text('Kosten pro Monat'), findsOneWidget);
    });

    testWidgets('switching to Gesamt includes older refuels', (tester) async {
      await pumpStatsScreen(
        tester,
        const RefuelStatsScreen(),
        vehicle: vehicleFixture(),
        refuels: refuels,
      );

      await tester.tap(find.byKey(const Key('stats-range-all')));
      await tester.pumpAndSettle();

      expect(kpiValue('refuel-kpi-count', '3'), findsOneWidget);
      expect(kpiValue('refuel-kpi-total-cost', '210,49 €'), findsOneWidget);
    });

    testWidgets('electric vehicles use kWh units', (tester) async {
      await pumpStatsScreen(
        tester,
        const RefuelStatsScreen(),
        vehicle: vehicleFixture(propulsionType: PropulsionType.electric),
        refuels: refuels,
      );

      expect(find.text('Laden-Analyse'), findsOneWidget);
      expect(kpiValue('refuel-kpi-total-amount', '61,20 kWh'), findsOneWidget);
      expect(find.text('Preis pro kWh'), findsOneWidget);
      expect(find.text('Anzahl Ladevorgänge'), findsOneWidget);
    });

    testWidgets('empty state shows placeholders', (tester) async {
      await pumpStatsScreen(
        tester,
        const RefuelStatsScreen(),
        vehicle: vehicleFixture(),
      );

      expect(kpiValue('refuel-kpi-total-cost', '–'), findsOneWidget);
      expect(kpiValue('refuel-kpi-average-days', '–'), findsOneWidget);
      expect(kpiValue('refuel-kpi-count', '0'), findsOneWidget);
      expect(find.text('Keine Daten'), findsWidgets);
    });

    testWidgets('without a vehicle a hint replaces the page', (tester) async {
      await pumpStatsScreen(tester, const RefuelStatsScreen(), vehicle: null);
      expect(find.text('Noch kein Fahrzeug angelegt.'), findsOneWidget);
    });
  });

  group('OdometerStatsScreen', () {
    // 100 km per day from 1 Dec 2025 to 1 Feb 2026.
    final readings = [
      readingFixture(2, 20260201, 16200),
      readingFixture(1, 20251201, 10000),
    ];

    testWidgets('KPIs: Ø km pro Monat and km since acquisition', (
      tester,
    ) async {
      await pumpStatsScreen(
        tester,
        const OdometerStatsScreen(),
        vehicle: vehicleFixture(initialMileage: 5000),
        readings: readings,
        refuels: [refuelFixture(1, 20251210, 150, 155)],
      );

      expect(find.text('Kilometer-Analyse'), findsOneWidget);
      // 100 km/day × 30,436875 → 3.044 km.
      expect(
        kpiValue('odometer-kpi-average-per-month', '3.044 km'),
        findsOneWidget,
      );
      expect(
        kpiValue('odometer-kpi-total-since-acquisition', '11.200 km'),
        findsOneWidget,
      );
      expect(find.text('Verbrauch (l/100 km)'), findsOneWidget);
      // December: 155 l / 3100 km.
      expect(find.textContaining('Ø 5,0 l/100 km'), findsOneWidget);
    });

    testWidgets('km since acquisition hidden without start mileage; EV units', (
      tester,
    ) async {
      await pumpStatsScreen(
        tester,
        const OdometerStatsScreen(),
        vehicle: vehicleFixture(propulsionType: PropulsionType.electric),
        readings: readings,
      );

      expect(
        find.byKey(const Key('odometer-kpi-total-since-acquisition')),
        findsNothing,
      );
      expect(find.text('Verbrauch (kWh/100 km)'), findsOneWidget);
    });

    testWidgets('empty state', (tester) async {
      await pumpStatsScreen(
        tester,
        const OdometerStatsScreen(),
        vehicle: vehicleFixture(),
      );

      expect(kpiValue('odometer-kpi-average-per-month', '–'), findsOneWidget);
      expect(find.text('Keine Daten'), findsNWidgets(2));
    });
  });
}
