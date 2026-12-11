import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/kpi_tile.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/monthly_bar_chart.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/price_line_chart.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/stats_card.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/stats_range_switcher.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/stats/weekday_bar_chart.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tanken- / Laden-Analyse of the ACTIVE vehicle (`/refuels/stats`).
class RefuelStatsScreen extends ConsumerWidget {
  const RefuelStatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(activeVehicleProvider).value;
    final electric = vehicle?.propulsionType.isElectric ?? false;
    final stats = ref.watch(refuelStatsProvider);
    final kpis = stats.kpis;
    final hasRefuels = kpis.count > 0;
    final refuelNoun = electric ? 'Ladevorgänge' : 'Tankvorgänge';
    final lastMonthIndex = stats.months.length - 1;

    return VehicleListScaffold(
      title: electric ? 'Laden-Analyse' : 'Tanken-Analyse',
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
                      key: const Key('refuel-kpi-total-cost'),
                      label: 'Gesamtkosten',
                      value: hasRefuels ? formatEuro(kpis.totalCost) : null,
                    ),
                    KpiTile(
                      key: const Key('refuel-kpi-total-amount'),
                      label: 'Gesamtmenge',
                      value: hasRefuels
                          ? formatAmount(kpis.totalAmount, electric: electric)
                          : null,
                    ),
                    KpiTile(
                      key: const Key('refuel-kpi-count'),
                      label: 'Anzahl $refuelNoun',
                      value: '${kpis.count}',
                    ),
                    KpiTile(
                      key: const Key('refuel-kpi-average-days'),
                      label: 'Ø Tage zwischen $refuelNoun',
                      value: kpis.averageDaysBetween == null
                          ? null
                          : '${formatDecimalDe(kpis.averageDaysBetween!, fractionDigits: 1)} Tage',
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                StatsCard(
                  title: electric ? 'Preis pro kWh' : 'Preis pro Liter',
                  child: PriceLineChart(
                    months: stats.months,
                    points: stats.pricePoints,
                    electric: electric,
                  ),
                ),
                const SizedBox(height: 12),
                StatsCard(
                  title: 'Kosten pro Monat',
                  child: MonthlyBarChart(
                    months: stats.months,
                    values: stats.costPerMonth,
                    partialMonths: [
                      for (var index = 0; index <= lastMonthIndex; index++)
                        index == lastMonthIndex,
                    ],
                    formatValue: formatEuro,
                  ),
                ),
                const SizedBox(height: 12),
                StatsCard(
                  title: 'Wochentage',
                  subtitle: 'Anzahl $refuelNoun je Wochentag',
                  child: WeekdayBarChart(
                    counts: stats.weekdayCounts,
                    countLabel: (count) => '$count $refuelNoun',
                  ),
                ),
              ],
            ),
    );
  }
}
