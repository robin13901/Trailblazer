import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/refuel_form_sheet.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Refuels / charges of the ACTIVE vehicle (`/refuels`, from the More pane).
/// Archived vehicles are read-only: no add, no edit, no delete.
class RefuelsScreen extends ConsumerWidget {
  const RefuelsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(activeVehicleProvider).value;
    final refuels = ref.watch(activeVehicleRefuelsProvider).value ?? const [];
    final canAdd = ref.watch(writableVehiclesProvider).isNotEmpty;
    final readOnly = vehicle == null || vehicle.isArchived;
    final electric = vehicle?.propulsionType.isElectric ?? false;

    return VehicleListScaffold(
      title: electric ? 'Laden' : 'Tanken',
      subtitle: vehicle == null
          ? null
          : vehicle.isArchived
          ? '${vehicle.name} · archiviert'
          : vehicle.name,
      addTooltip: 'Eintrag hinzufügen',
      onAdd: canAdd ? () => RefuelFormSheet.show(context) : null,
      onStats: vehicle == null ? null : () => context.push('/refuels/stats'),
      body: refuels.isEmpty
          ? EmptyListHint(
              icon: Icons.local_gas_station_outlined,
              message: vehicle == null
                  ? 'Noch kein Fahrzeug angelegt.'
                  : 'Noch keine Tank- oder Ladevorgänge für ${vehicle.name}.',
            )
          : ListView.separated(
              padding: listPaddingBelowAppBar(context),
              itemCount: refuels.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) => _RefuelTile(
                refuel: refuels[index],
                electric: electric,
                readOnly: readOnly,
              ),
            ),
    );
  }
}

class _RefuelTile extends ConsumerWidget {
  const _RefuelTile({
    required this.refuel,
    required this.electric,
    required this.readOnly,
  });

  final Refuel refuel;
  final bool electric;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unitPrice = refuel.amount > 0 ? refuel.cost / refuel.amount : null;
    final tile = ListTile(
      key: Key('refuel-tile-${refuel.id}'),
      title: Text(
        '${formatAmount(refuel.amount, electric: electric)} · '
        '${formatEuro(refuel.cost)}',
      ),
      subtitle: Text(
        [
          formatPackedDate(refuel.date),
          refuel.fuelType.label,
          if (unitPrice != null) formatUnitPrice(unitPrice, electric: electric),
        ].join(' · '),
      ),
      onTap: readOnly
          ? null
          : () => RefuelFormSheet.show(context, existing: refuel),
    );
    if (readOnly) return tile;
    return Dismissible(
      key: ValueKey('refuel-dismiss-${refuel.id}'),
      direction: DismissDirection.endToStart,
      background: _deleteBackground(context),
      confirmDismiss: (_) => confirmEntryDelete(
        context,
        electric ? 'Ladevorgang' : 'Tankvorgang',
      ),
      onDismissed: (_) => ref.read(vehiclesDaoProvider).deleteRefuel(refuel.id),
      child: tile,
    );
  }
}

Widget _deleteBackground(BuildContext context) => Container(
  color: Theme.of(context).colorScheme.error,
  alignment: Alignment.centerRight,
  padding: const EdgeInsets.symmetric(horizontal: 20),
  child: Icon(
    Icons.delete_outline,
    color: Theme.of(context).colorScheme.onError,
  ),
);
