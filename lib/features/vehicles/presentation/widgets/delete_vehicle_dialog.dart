import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:flutter/material.dart';

/// What the user confirmed in [showDeleteVehicleDialog].
typedef DeleteVehicleDecision = ({int? newActiveVehicleId});

/// Asks for confirmation before deleting [vehicle] with ALL of its data and —
/// when it is the active vehicle and others remain — which vehicle becomes
/// active. Returns null when cancelled.
Future<DeleteVehicleDecision?> showDeleteVehicleDialog(
  BuildContext context, {
  required Vehicle vehicle,
  required VehicleDataCounts counts,
  required List<Vehicle> otherVehicles,
}) {
  return showDialog<DeleteVehicleDecision>(
    context: context,
    builder: (_) => _DeleteVehicleDialog(
      vehicle: vehicle,
      counts: counts,
      otherVehicles: otherVehicles,
    ),
  );
}

class _DeleteVehicleDialog extends StatefulWidget {
  const _DeleteVehicleDialog({
    required this.vehicle,
    required this.counts,
    required this.otherVehicles,
  });

  final Vehicle vehicle;
  final VehicleDataCounts counts;
  final List<Vehicle> otherVehicles;

  @override
  State<_DeleteVehicleDialog> createState() => _DeleteVehicleDialogState();
}

class _DeleteVehicleDialogState extends State<_DeleteVehicleDialog> {
  int? _newActiveVehicleId;

  bool get _needsNewActive =>
      widget.vehicle.isActive && widget.otherVehicles.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_needsNewActive) {
      final writable = widget.otherVehicles.where((v) => !v.isArchived);
      _newActiveVehicleId =
          (writable.isEmpty ? widget.otherVehicles.first : writable.first).id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final counts = widget.counts;
    final isLastVehicle = widget.otherVehicles.isEmpty;
    return AlertDialog(
      title: Text('„${widget.vehicle.name}" löschen?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Dabei werden unwiderruflich gelöscht:\n'
            '• ${counts.trips} Fahrten mit ihrer Abdeckung\n'
            '• ${counts.refuels} Tank-/Ladevorgänge\n'
            '• ${counts.odometerReadings} Kilometerstände',
            key: const Key('delete-vehicle-counts'),
          ),
          if (isLastVehicle) ...[
            const SizedBox(height: 12),
            const Text(
              'Das ist dein letztes Fahrzeug — danach ist die App leer.',
            ),
          ],
          if (_needsNewActive) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              key: const Key('delete-vehicle-new-active'),
              initialValue: _newActiveVehicleId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Neues aktives Fahrzeug',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final vehicle in widget.otherVehicles)
                  DropdownMenuItem(
                    value: vehicle.id,
                    child: Text(vehicle.name),
                  ),
              ],
              onChanged: (value) => setState(() => _newActiveVehicleId = value),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          key: const Key('delete-vehicle-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          onPressed: () =>
              Navigator.of(
                context,
              ).pop<DeleteVehicleDecision>((
                newActiveVehicleId: _newActiveVehicleId,
              )),
          child: const Text('Endgültig löschen'),
        ),
      ],
    );
  }
}
