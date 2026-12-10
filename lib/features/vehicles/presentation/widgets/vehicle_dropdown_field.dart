import 'package:auto_explore/core/db/app_database.dart';
import 'package:flutter/material.dart';

/// Vehicle picker for the entry forms. Lists only writable (non-archived)
/// vehicles; the caller preselects the active one.
class VehicleDropdownField extends StatelessWidget {
  const VehicleDropdownField({
    required this.vehicles,
    required this.selectedVehicleId,
    required this.onChanged,
    super.key,
  });

  final List<Vehicle> vehicles;
  final int? selectedVehicleId;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      key: const Key('entry-form-vehicle'),
      initialValue: selectedVehicleId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Fahrzeug',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final vehicle in vehicles)
          DropdownMenuItem(value: vehicle.id, child: Text(vehicle.name)),
      ],
      validator: (value) => value == null ? 'Bitte ein Fahrzeug wählen' : null,
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }
}

/// The vehicle an entry form should preselect: the active one when it is
/// writable, otherwise the first writable vehicle (null when none exists).
int? defaultEntryVehicleId(List<Vehicle> writableVehicles, int? activeId) {
  if (writableVehicles.any((vehicle) => vehicle.id == activeId)) {
    return activeId;
  }
  return writableVehicles.isEmpty ? null : writableVehicles.first.id;
}
