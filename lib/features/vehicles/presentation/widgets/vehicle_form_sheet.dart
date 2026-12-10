import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/entry_sheet_frame.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bottom-sheet form to create or edit a vehicle: name and propulsion are
/// required; acquisition date and start mileage are optional (unknown for e.g.
/// a family member's car). Pops with the saved vehicle id.
class VehicleFormSheet extends ConsumerStatefulWidget {
  const VehicleFormSheet({this.existing, super.key});

  /// The vehicle being edited, or null to create a new one.
  final Vehicle? existing;

  /// Opens the sheet; completes with the saved vehicle id (null = cancelled).
  static Future<int?> show(BuildContext context, {Vehicle? existing}) =>
      EntrySheetFrame.show<int>(context, VehicleFormSheet(existing: existing));

  @override
  ConsumerState<VehicleFormSheet> createState() => _VehicleFormSheetState();
}

class _VehicleFormSheetState extends ConsumerState<VehicleFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _mileageController;
  late PropulsionType _propulsionType;
  DateTime? _acquisitionDate;
  String? _saveError;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    final initialMileage = existing?.initialMileage;
    _mileageController = TextEditingController(
      text: initialMileage == null ? '' : groupThousandsDe(initialMileage),
    );
    _propulsionType = existing?.propulsionType ?? PropulsionType.petrol;
    final acquisitionDate = existing?.acquisitionDate;
    _acquisitionDate = acquisitionDate == null
        ? null
        : unpackDate(acquisitionDate);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _mileageController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final dao = ref.read(vehiclesDaoProvider);
    final name = _nameController.text.trim();
    final sameName = await dao.getByName(name);
    if (sameName != null && sameName.id != widget.existing?.id) {
      setState(
        () => _saveError = 'Ein Fahrzeug mit diesem Namen gibt es schon.',
      );
      return;
    }
    final initialMileage = parseKilometers(_mileageController.text);
    final acquisitionDate = _acquisitionDate;
    final packedAcquisitionDate = acquisitionDate == null
        ? null
        : packDate(acquisitionDate);
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final int vehicleId;
      final existing = widget.existing;
      if (existing != null) {
        await dao.updateVehicle(
          existing.id,
          VehiclesCompanion(
            name: Value(name),
            propulsionType: Value(_propulsionType),
            acquisitionDate: Value(packedAcquisitionDate),
            initialMileage: Value(initialMileage),
          ),
        );
        vehicleId = existing.id;
      } else {
        vehicleId = await dao.insertVehicle(
          VehiclesCompanion.insert(
            name: name,
            propulsionType: _propulsionType,
            acquisitionDate: Value(packedAcquisitionDate),
            initialMileage: Value(initialMileage),
          ),
        );
      }
      if (mounted) Navigator.of(context).pop(vehicleId);
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = 'Speichern fehlgeschlagen.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return EntrySheetFrame(
      title: _isEdit ? 'Fahrzeug bearbeiten' : 'Neues Fahrzeug',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('vehicle-form-name'),
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
              ),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Bitte einen Namen eingeben'
                  : null,
            ),
            const SizedBox(height: 8),
            Text('Antrieb', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<PropulsionType>(
              key: const Key('vehicle-form-propulsion'),
              showSelectedIcon: false,
              segments: [
                for (final type in PropulsionType.values)
                  ButtonSegment(value: type, label: Text(type.label)),
              ],
              selected: {_propulsionType},
              onSelectionChanged: (selection) =>
                  setState(() => _propulsionType = selection.first),
            ),
            const SizedBox(height: 16),
            OptionalEntryDateField(
              label: 'Erwerbsdatum (optional)',
              value: _acquisitionDate,
              onChanged: (date) => setState(() => _acquisitionDate = date),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('vehicle-form-mileage'),
              controller: _mileageController,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Kilometerstand bei Erwerb (optional)',
                suffixText: 'km',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) return null;
                return parseKilometers(value) == null ? 'Ungültig' : null;
              },
            ),
            if (_saveError != null) ...[
              const SizedBox(height: 12),
              Text(
                _saveError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('vehicle-form-save'),
              onPressed: _saving ? null : _save,
              child: Text(_isEdit ? 'Speichern' : 'Anlegen'),
            ),
          ],
        ),
      ),
    );
  }
}
