import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_actions.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/delete_vehicle_dialog.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_form_sheet.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Vehicle management (`/vehicles`, reached from the More pane): list, add,
/// edit, archive and delete vehicles. The active vehicle is chosen in the
/// settings; it is only marked here.
class VehiclesScreen extends ConsumerWidget {
  const VehiclesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehiclesAsync = ref.watch(vehiclesProvider);
    return VehicleListScaffold(
      title: 'Fahrzeuge',
      addTooltip: 'Fahrzeug hinzufügen',
      onAdd: () => VehicleFormSheet.show(context),
      body: vehiclesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => const EmptyListHint(
          icon: Icons.error_outline,
          message: 'Fahrzeuge konnten nicht geladen werden.',
        ),
        data: (vehicles) => vehicles.isEmpty
            ? const EmptyListHint(
                icon: Icons.directions_car_outlined,
                message: 'Noch kein Fahrzeug angelegt.',
              )
            : ListView(
                padding: listPaddingBelowAppBar(context),
                children: [
                  for (final vehicle in vehicles)
                    _VehicleTile(vehicle: vehicle, allVehicles: vehicles),
                ],
              ),
      ),
    );
  }
}

enum _VehicleMenuAction { edit, toggleArchive, delete }

class _VehicleTile extends ConsumerWidget {
  const _VehicleTile({required this.vehicle, required this.allVehicles});

  final Vehicle vehicle;
  final List<Vehicle> allVehicles;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final counts = await ref.read(vehiclesDaoProvider).countData(vehicle.id);
    if (!context.mounted) return;
    final decision = await showDeleteVehicleDialog(
      context,
      vehicle: vehicle,
      counts: counts,
      otherVehicles: [
        for (final other in allVehicles)
          if (other.id != vehicle.id) other,
      ],
    );
    if (decision == null) return;
    final outcome = await ref
        .read(vehicleActionsProvider)
        .deleteVehicle(
          vehicle.id,
          newActiveVehicleId: decision.newActiveVehicleId,
        );
    final hint = outcome.userHint;
    if (hint != null) {
      messenger.showSnackBar(SnackBar(content: Text(hint)));
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text('„${vehicle.name}" wurde gelöscht.')),
    );
    // The last vehicle is gone → the app is empty; run the vehicle setup.
    if (allVehicles.length == 1 && context.mounted) {
      context.go('/vehicle-setup');
    }
  }

  Future<void> _onMenu(
    BuildContext context,
    WidgetRef ref,
    _VehicleMenuAction action,
  ) async {
    switch (action) {
      case _VehicleMenuAction.edit:
        await VehicleFormSheet.show(context, existing: vehicle);
      case _VehicleMenuAction.toggleArchive:
        await ref
            .read(vehiclesDaoProvider)
            .setArchived(vehicle.id, archived: !vehicle.isArchived);
      case _VehicleMenuAction.delete:
        await _delete(context, ref);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final acquisitionDate = vehicle.acquisitionDate;
    final details = [
      vehicle.propulsionType.label,
      if (acquisitionDate != null) 'seit ${formatPackedDate(acquisitionDate)}',
      if (vehicle.isArchived) 'archiviert',
    ].join(' · ');
    return ListTile(
      key: Key('vehicle-tile-${vehicle.id}'),
      leading: Icon(
        vehicle.propulsionType.isElectric
            ? Icons.electric_car_outlined
            : Icons.directions_car_outlined,
        color: vehicle.isArchived
            ? colorScheme.onSurface.withValues(alpha: 0.4)
            : colorScheme.primary,
      ),
      title: Row(
        children: [
          Flexible(child: Text(vehicle.name, overflow: TextOverflow.ellipsis)),
          if (vehicle.isActive) ...[
            const SizedBox(width: 8),
            Chip(
              label: const Text('Aktiv'),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              labelStyle: TextStyle(fontSize: 11, color: colorScheme.primary),
            ),
          ],
        ],
      ),
      subtitle: Text(details),
      onTap: () => VehicleFormSheet.show(context, existing: vehicle),
      trailing: PopupMenuButton<_VehicleMenuAction>(
        key: Key('vehicle-menu-${vehicle.id}'),
        onSelected: (action) => _onMenu(context, ref, action),
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: _VehicleMenuAction.edit,
            child: Text('Bearbeiten'),
          ),
          PopupMenuItem(
            value: _VehicleMenuAction.toggleArchive,
            child: Text(
              vehicle.isArchived ? 'Wiederherstellen' : 'Archivieren',
            ),
          ),
          const PopupMenuItem(
            value: _VehicleMenuAction.delete,
            child: Text('Löschen'),
          ),
        ],
      ),
    );
  }
}
