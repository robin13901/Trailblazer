import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/kpi_tile.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/monthly_bar_chart.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/stats_card.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/stats_range_switcher.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Kilometer-Analyse of the ACTIVE vehicle (`/odometer/stats`): distance per
/// month from the (interpolated) odometer timeline plus consumption.
class OdometerStatsScreen extends ConsumerWidget {
  const OdometerStatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(activeVehicleProvider).value;
    final electric = vehicle?.propulsionType.isElectric ?? false;
    final stats = ref.watch(odometerStatsProvider);
    final unit = electric ? 'kWh' : 'l';
    final averageConsumption = stats.averageConsumption;

    return VehicleListScaffold(
      title: 'Kilometer-Analyse',
      subtitle: vehicle?.name,
      body: vehicle == null
          ? const EmptyListHint(
              icon: Icons.bar_chart,
              message: 'Noch kein Fahrzeug angelegt.',
            )
          : ListView(
              padding: statsPagePadding(context),
              children: [
                const StatsRangeSwitcher(),
                const SizedBox(height: 16),
                KpiGrid(
                  tiles: [
                    KpiTile(
                      key: const Key('odometer-kpi-average-per-month'),
                      label: 'Ø km pro Monat',
                      value: stats.averageKilometersPerMonth == null
                          ? null
                          : formatKilometersRounded(
                              stats.averageKilometersPerMonth!,
                            ),
                    ),
                    if (stats.totalKilometersSinceAcquisition != null)
                      KpiTile(
                        key: const Key('odometer-kpi-total-since-acquisition'),
                        label: 'Gesamt-km seit Erwerb',
                        value: formatKilometers(
                          stats.totalKilometersSinceAcquisition!,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                StatsCard(
                  title: 'Kilometer pro Monat',
                  subtitle: 'Hell: Monat nur teilweise erfasst',
                  child: MonthlyBarChart(
                    months: stats.months,
                    values: [
                      for (final distance in stats.distances)
                        // A month without any coverage is a gap, not "0 km".
                        !distance.isComplete && distance.kilometers == 0
                            ? null
                            : distance.kilometers,
                    ],
                    partialMonths: [
                      for (final distance in stats.distances)
                        !distance.isComplete,
                    ],
                    formatValue: formatKilometersRounded,
                  ),
                ),
                const SizedBox(height: 12),
                StatsCard(
                  title: 'Verbrauch ($unit/100 km)',
                  subtitle: averageConsumption == null
                      ? 'Nur vollständige Monate ab 50 km'
                      : 'Ø ${formatConsumption(averageConsumption, electric: electric)}'
                            ' · nur vollständige Monate ab 50 km',
                  child: MonthlyBarChart(
                    months: stats.months,
                    values: stats.consumptionPerMonth,
                    formatValue: (value) =>
                        formatConsumption(value, electric: electric),
                  ),
                ),
              ],
            ),
    );
  }
}
