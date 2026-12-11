import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/odometer_form_sheet.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Odometer readings of the ACTIVE vehicle (`/odometer`, from the More pane).
/// Archived vehicles are read-only.
///
/// Readings on the 1st of a month are highlighted; month-starts WITHOUT a
/// reading show an interpolated, read-only row (computed live, never stored)
/// unless hidden via the app-bar toggle (remembered per device).
class OdometerScreen extends ConsumerWidget {
  const OdometerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(activeVehicleProvider).value;
    final readings =
        ref.watch(activeVehicleOdometerReadingsProvider).value ?? const [];
    final entries = ref.watch(odometerListEntriesProvider);
    final showInterpolated =
        ref.watch(showInterpolatedOdometerProvider).value ?? true;
    final canAdd = ref.watch(writableVehiclesProvider).isNotEmpty;
    final readOnly = vehicle == null || vehicle.isArchived;

    return VehicleListScaffold(
      title: 'Kilometer',
      subtitle: vehicle == null
          ? null
          : vehicle.isArchived
          ? '${vehicle.name} · archiviert'
          : vehicle.name,
      addTooltip: 'Kilometerstand hinzufügen',
      onAdd: canAdd ? () => OdometerFormSheet.show(context) : null,
      onStats: vehicle == null ? null : () => context.push('/odometer/stats'),
      actions: [
        if (readings.length >= 2)
          IconButton(
            key: const Key('odometer-interpolation-toggle'),
            tooltip: 'Interpolierte Monatswerte ein-/ausblenden',
            isSelected: showInterpolated,
            icon: const Icon(Icons.timeline_outlined),
            selectedIcon: const Icon(Icons.timeline),
            onPressed: () => ref
                .read(showInterpolatedOdometerProvider.notifier)
                .select(show: !showInterpolated),
          ),
      ],
      body: entries.isEmpty
          ? EmptyListHint(
              icon: Icons.speed_outlined,
              message: vehicle == null
                  ? 'Noch kein Fahrzeug angelegt.'
                  : 'Noch keine Kilometerstände für ${vehicle.name}.',
            )
          : ListView.separated(
              padding: listPaddingBelowAppBar(context),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) => switch (entries[index]) {
                final RealOdometerEntry entry => _OdometerTile(
                  entry: entry,
                  readOnly: readOnly,
                ),
                final InterpolatedOdometerEntry entry => _InterpolatedTile(
                  entry: entry,
                ),
              },
            ),
    );
  }
}

class _OdometerTile extends ConsumerWidget {
  const _OdometerTile({required this.entry, required this.readOnly});

  final RealOdometerEntry entry;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final reading = entry.reading;
    final previousReading = entry.previous;
    // Distance since the previous REAL reading (interpolated rows ignored).
    final delta = previousReading == null
        ? null
        : reading.value - previousReading.value;
    final tile = ListTile(
      key: Key('odometer-tile-${reading.id}'),
      // Readings on the 1st of a month are highlighted (user wish 2026-12-10).
      tileColor: entry.isMonthStart
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      leading: entry.isMonthStart
          ? Icon(
              Icons.event_available,
              key: Key('odometer-month-start-${reading.id}'),
              color: colorScheme.primary,
            )
          : const Icon(Icons.speed_outlined),
      title: Text(formatKilometers(reading.value)),
      subtitle: Text(
        [
          formatPackedDate(reading.date),
          if (delta != null && delta >= 0) '+${formatKilometers(delta)}',
        ].join(' · '),
      ),
      onTap: readOnly
          ? null
          : () => OdometerFormSheet.show(context, existing: reading),
    );
    if (readOnly) return tile;
    return Dismissible(
      key: ValueKey('odometer-dismiss-${reading.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: colorScheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(Icons.delete_outline, color: colorScheme.onError),
      ),
      confirmDismiss: (_) => confirmEntryDelete(context, 'Kilometerstand'),
      onDismissed: (_) =>
          ref.read(vehiclesDaoProvider).deleteOdometerReading(reading.id),
      child: tile,
    );
  }
}

/// A computed month-start value: italic, muted, not tappable, not deletable.
class _InterpolatedTile extends StatelessWidget {
  const _InterpolatedTile({required this.entry});

  final InterpolatedOdometerEntry entry;

  @override
  Widget build(BuildContext context) {
    final mutedColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final mutedStyle = TextStyle(
      color: mutedColor,
      fontStyle: FontStyle.italic,
    );
    return ListTile(
      key: Key('odometer-interpolated-${entry.date}'),
      leading: Icon(Icons.timeline, color: mutedColor),
      title: Text(formatKilometers(entry.value), style: mutedStyle),
      subtitle: Text(
        '${formatPackedDate(entry.date)} · interpoliert',
        style: mutedStyle,
      ),
    );
  }
}
