import 'dart:async';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/domain/entry_formatting.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_entry_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/entry_sheet_frame.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_dropdown_field.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bottom-sheet form to add / edit a refuel (combustion) or charge (electric).
///
/// The vehicle dropdown defaults to the active vehicle but any writable vehicle
/// can be picked, so a rare entry for another car needs no detour through the
/// settings. The unit (l / kWh) and fuel types follow the picked vehicle.
class RefuelFormSheet extends ConsumerStatefulWidget {
  const RefuelFormSheet({this.existing, super.key});

  /// The refuel being edited, or null to add a new one.
  final Refuel? existing;

  static Future<void> show(BuildContext context, {Refuel? existing}) =>
      EntrySheetFrame.show<void>(context, RefuelFormSheet(existing: existing));

  @override
  ConsumerState<RefuelFormSheet> createState() => _RefuelFormSheetState();
}

class _RefuelFormSheetState extends ConsumerState<RefuelFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _costController;
  late final TextEditingController _amountController;
  late DateTime _date;
  int? _vehicleId;
  FuelType? _fuelType;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _costController = TextEditingController(
      text: existing == null ? '' : formatDecimalDe(existing.cost),
    );
    _amountController = TextEditingController(
      text: existing == null ? '' : formatDecimalDe(existing.amount),
    );
    _date = existing == null ? DateTime.now() : unpackDate(existing.date);
    _vehicleId =
        existing?.vehicleId ??
        defaultEntryVehicleId(
          ref.read(writableVehiclesProvider),
          ref.read(activeVehicleIdProvider),
        );
    _fuelType = existing?.fuelType;
    if (existing == null && _vehicleId != null) {
      unawaited(_preselectLastFuelType(_vehicleId!));
    }
  }

  @override
  void dispose() {
    _costController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _preselectLastFuelType(int vehicleId) async {
    final lastFuelType = await ref
        .read(vehiclesDaoProvider)
        .lastFuelType(vehicleId);
    if (!mounted || vehicleId != _vehicleId) return;
    final allowed = _allowedFuelTypes();
    setState(() {
      _fuelType = lastFuelType != null && allowed.contains(lastFuelType)
          ? lastFuelType
          : allowed.first;
    });
  }

  Vehicle? get _selectedVehicle {
    final vehicles = ref.read(vehiclesProvider).value ?? const <Vehicle>[];
    for (final vehicle in vehicles) {
      if (vehicle.id == _vehicleId) return vehicle;
    }
    return null;
  }

  List<FuelType> _allowedFuelTypes() {
    final vehicle = _selectedVehicle;
    return vehicle == null
        ? FuelType.values
        : FuelType.forPropulsion(vehicle.propulsionType);
  }

  double? get _unitPrice {
    final cost = parseDecimalDe(_costController.text);
    final amount = parseDecimalDe(_amountController.text);
    if (cost == null || amount == null || amount <= 0) return null;
    return cost / amount;
  }

  String? _validatePositive(String? value) {
    final number = parseDecimalDe(value ?? '');
    return (number == null || number <= 0) ? 'Ungültig' : null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final vehicleId = _vehicleId;
    if (vehicleId == null) return;
    final allowed = _allowedFuelTypes();
    final fuelType = allowed.contains(_fuelType) ? _fuelType! : allowed.first;
    final cost = parseDecimalDe(_costController.text)!;
    final amount = parseDecimalDe(_amountController.text)!;
    setState(() => _saving = true);
    final dao = ref.read(vehiclesDaoProvider);
    final existing = widget.existing;
    if (existing != null) {
      await dao.updateRefuel(
        existing.id,
        RefuelsCompanion(
          date: Value(packDate(_date)),
          vehicleId: Value(vehicleId),
          cost: Value(cost),
          amount: Value(amount),
          fuelType: Value(fuelType),
        ),
      );
    } else {
      await dao.insertRefuel(
        RefuelsCompanion.insert(
          date: packDate(_date),
          vehicleId: vehicleId,
          cost: cost,
          amount: amount,
          fuelType: fuelType,
        ),
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final writableVehicles = ref.watch(writableVehiclesProvider);
    final vehicle = _selectedVehicle;
    final electric = vehicle?.propulsionType.isElectric ?? false;
    final allowed = _allowedFuelTypes();
    final unitPrice = _unitPrice;
    final title = _isEdit
        ? (electric ? 'Ladevorgang bearbeiten' : 'Tankvorgang bearbeiten')
        : (electric ? 'Neuer Ladevorgang' : 'Neuer Tankvorgang');
    final decimalFormatters = [
      FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
    ];

    return EntrySheetFrame(
      title: title,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VehicleDropdownField(
              vehicles: writableVehicles,
              selectedVehicleId: _vehicleId,
              onChanged: (vehicleId) {
                setState(() => _vehicleId = vehicleId);
                unawaited(_preselectLastFuelType(vehicleId));
              },
            ),
            const SizedBox(height: 16),
            EntryDateField(
              label: 'Datum',
              value: _date,
              onChanged: (date) => setState(() => _date = date),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: const Key('refuel-form-amount'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: decimalFormatters,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: electric ? 'Energie' : 'Menge',
                      suffixText: electric ? 'kWh' : 'l',
                      border: const OutlineInputBorder(),
                    ),
                    validator: _validatePositive,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: const Key('refuel-form-cost'),
                    controller: _costController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: decimalFormatters,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Kosten',
                      suffixText: '€',
                      border: OutlineInputBorder(),
                    ),
                    validator: _validatePositive,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                unitPrice == null
                    ? '—'
                    : formatUnitPrice(unitPrice, electric: electric),
                key: const Key('refuel-form-unit-price'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            if (allowed.length > 1) ...[
              const SizedBox(height: 12),
              SegmentedButton<FuelType>(
                showSelectedIcon: false,
                segments: [
                  for (final type in allowed)
                    ButtonSegment(value: type, label: Text(type.label)),
                ],
                selected: {
                  if (allowed.contains(_fuelType))
                    _fuelType!
                  else
                    allowed.first,
                },
                onSelectionChanged: (selection) =>
                    setState(() => _fuelType = selection.first),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('refuel-form-save'),
              onPressed: _saving || writableVehicles.isEmpty ? null : _save,
              child: Text(_isEdit ? 'Speichern' : 'Hinzufügen'),
            ),
          ],
        ),
      ),
    );
  }
}
