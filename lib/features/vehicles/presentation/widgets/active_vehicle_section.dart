import 'package:auto_explore/features/vehicles/data/vehicle_actions.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Settings > Fahrzeug: picks the ACTIVE vehicle (new trips are recorded for
/// it; map coverage, regions and the trip list show its data) and links to the
/// vehicle management. Switching is locked while a trip records.
class ActiveVehicleSection extends ConsumerWidget {
  const ActiveVehicleSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicles = ref.watch(vehiclesProvider).value ?? const [];
    final activeId = ref.watch(activeVehicleIdProvider);
    final recording = ref.watch(isRecordingProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DropdownButtonFormField<int>(
            key: ValueKey('active-vehicle-$activeId-${vehicles.length}'),
            initialValue: vehicles.any((v) => v.id == activeId)
                ? activeId
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Aktives Fahrzeug',
              helperText: recording
                  ? 'Während einer Aufzeichnung gesperrt'
                  : 'Neue Fahrten werden für dieses Fahrzeug aufgezeichnet',
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final vehicle in vehicles)
                DropdownMenuItem(
                  value: vehicle.id,
                  child: Text(
                    vehicle.isArchived
                        ? '${vehicle.name} (archiviert)'
                        : vehicle.name,
                  ),
                ),
            ],
            onChanged: recording || vehicles.isEmpty
                ? null
                : (vehicleId) async {
                    if (vehicleId == null || vehicleId == activeId) return;
                    final messenger = ScaffoldMessenger.of(context);
                    final outcome = await ref
                        .read(vehicleActionsProvider)
                        .setActive(vehicleId);
                    final hint = outcome.userHint;
                    if (hint != null) {
                      messenger.showSnackBar(SnackBar(content: Text(hint)));
                    }
                  },
          ),
        ),
        ListTile(
          key: const Key('settings-manage-vehicles'),
          title: const Text('Fahrzeuge verwalten'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/vehicles'),
        ),
      ],
    );
  }
}
