import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/entry_sheet_frame.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_dropdown_field.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bottom-sheet form to add / edit an odometer reading. The vehicle dropdown
/// defaults to the active vehicle (like the refuel form).
class OdometerFormSheet extends ConsumerStatefulWidget {
  const OdometerFormSheet({this.existing, super.key});

  /// The reading being edited, or null to add a new one.
  final OdometerReading? existing;

  static Future<void> show(BuildContext context, {OdometerReading? existing}) =>
      EntrySheetFrame.show<void>(
        context,
        OdometerFormSheet(existing: existing),
      );

  @override
  ConsumerState<OdometerFormSheet> createState() => _OdometerFormSheetState();
}

class _OdometerFormSheetState extends ConsumerState<OdometerFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _valueController;
  late DateTime _date;
  int? _vehicleId;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _valueController = TextEditingController(
      text: existing == null ? '' : groupThousandsDe(existing.value),
    );
    _date = existing == null ? DateTime.now() : unpackDate(existing.date);
    _vehicleId =
        existing?.vehicleId ??
        defaultEntryVehicleId(
          ref.read(writableVehiclesProvider),
          ref.read(activeVehicleIdProvider),
        );
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final vehicleId = _vehicleId;
    if (vehicleId == null) return;
    final value = parseKilometers(_valueController.text)!;
    setState(() => _saving = true);
    final dao = ref.read(vehiclesDaoProvider);
    final existing = widget.existing;
    if (existing != null) {
      await dao.updateOdometerReading(
        existing.id,
        OdometerReadingsCompanion(
          date: Value(packDate(_date)),
          vehicleId: Value(vehicleId),
          value: Value(value),
        ),
      );
    } else {
      await dao.insertOdometerReading(
        OdometerReadingsCompanion.insert(
          date: packDate(_date),
          vehicleId: vehicleId,
          value: value,
        ),
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final writableVehicles = ref.watch(writableVehiclesProvider);
    return EntrySheetFrame(
      title: _isEdit ? 'Kilometerstand bearbeiten' : 'Neuer Kilometerstand',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VehicleDropdownField(
              vehicles: writableVehicles,
              selectedVehicleId: _vehicleId,
              onChanged: (vehicleId) => setState(() => _vehicleId = vehicleId),
            ),
            const SizedBox(height: 16),
            EntryDateField(
              label: 'Datum',
              value: _date,
              onChanged: (date) => setState(() => _date = date),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('odometer-form-value'),
              controller: _valueController,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Kilometerstand',
                suffixText: 'km',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final kilometers = parseKilometers(value ?? '');
                return (kilometers == null || kilometers < 0)
                    ? 'Ungültig'
                    : null;
              },
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('odometer-form-save'),
              onPressed: _saving || writableVehicles.isEmpty ? null : _save,
              child: Text(_isEdit ? 'Speichern' : 'Hinzufügen'),
            ),
          ],
        ),
      ),
    );
  }
}
