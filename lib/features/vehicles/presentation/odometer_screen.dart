import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/odometer_form_sheet.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Odometer readings of the ACTIVE vehicle (`/odometer`, from the More pane).
/// Archived vehicles are read-only.
class OdometerScreen extends ConsumerWidget {
  const OdometerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(activeVehicleProvider).value;
    final readings =
        ref.watch(activeVehicleOdometerReadingsProvider).value ?? const [];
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
      body: readings.isEmpty
          ? EmptyListHint(
              icon: Icons.speed_outlined,
              message: vehicle == null
                  ? 'Noch kein Fahrzeug angelegt.'
                  : 'Noch keine Kilometerstände für ${vehicle.name}.',
            )
          : ListView.separated(
              padding: listPaddingBelowAppBar(context),
              itemCount: readings.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final reading = readings[index];
                // Readings are newest first → the next one is the previous
                // reading in time; show the distance driven in between.
                final previous = index + 1 < readings.length
                    ? readings[index + 1]
                    : null;
                return _OdometerTile(
                  reading: reading,
                  previous: previous,
                  readOnly: readOnly,
                );
              },
            ),
    );
  }
}

class _OdometerTile extends ConsumerWidget {
  const _OdometerTile({
    required this.reading,
    required this.previous,
    required this.readOnly,
  });

  final OdometerReading reading;
  final OdometerReading? previous;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final previousReading = previous;
    final delta = previousReading == null
        ? null
        : reading.value - previousReading.value;
    final tile = ListTile(
      key: Key('odometer-tile-${reading.id}'),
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
        color: Theme.of(context).colorScheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.onError,
        ),
      ),
      confirmDismiss: (_) => confirmEntryDelete(context, 'Kilometerstand'),
      onDismissed: (_) =>
          ref.read(vehiclesDaoProvider).deleteOdometerReading(reading.id),
      child: tile,
    );
  }
}
