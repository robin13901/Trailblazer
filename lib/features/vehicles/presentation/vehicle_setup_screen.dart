import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/errors/result.dart';
import 'package:auto_explore/features/settings/data/file_platform_provider.dart';
import 'package:auto_explore/features/vehicles/data/odostat_import_service.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_actions.dart';
import 'package:auto_explore/features/vehicles/data/vehicle_providers.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_form_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Whether the app must run the vehicle setup before showing the map: no
/// vehicle exists yet, or there are trips without a vehicle (pre-v12 data, or
/// a restored older backup).
///
/// A provider (not a plain function) so router / onboarding widget tests can
/// stub the startup gate without a database.
final vehicleSetupRequiredCheckProvider = Provider<Future<bool> Function()>((
  ref,
) {
  return () async {
    final dao = ref.read(vehiclesDaoProvider);
    final vehicles = await dao.getAll();
    if (vehicles.isEmpty) return true;
    return await dao.countUnassignedTrips() > 0;
  };
});

/// Reads [vehicleSetupRequiredCheckProvider] — used by the splash gate and at
/// the end of onboarding.
Future<bool> isVehicleSetupRequired(WidgetRef ref) =>
    ref.read(vehicleSetupRequiredCheckProvider)();

/// German one-line summary of an OdoStat import for a snackbar.
String describeOdoStatImport(OdoStatImportSummary summary) {
  if (summary.nothingNew) {
    return 'Alles schon übernommen — keine neuen Einträge.';
  }
  final vehicleCount = summary.vehiclesCreated + summary.vehiclesMerged;
  return 'Übernommen: $vehicleCount Fahrzeuge, ${summary.refuelsImported} '
      'Tank-/Ladevorgänge, ${summary.odometerReadingsImported} '
      'Kilometerstände.';
}

/// First-launch vehicle setup (`/vehicle-setup`).
///
/// 1. Create the first vehicle — either by importing an OdoStat backup or by
///    entering one by hand.
/// 2. If trips without a vehicle exist, the user picks the vehicle they
///    belong to (mandatory). That vehicle becomes active.
///
/// The screen can only be left once at least one vehicle exists and no trip
/// is left without a vehicle — the "every trip has a vehicle" invariant.
class VehicleSetupScreen extends ConsumerStatefulWidget {
  const VehicleSetupScreen({super.key});

  @override
  ConsumerState<VehicleSetupScreen> createState() => _VehicleSetupScreenState();
}

class _VehicleSetupScreenState extends ConsumerState<VehicleSetupScreen> {
  int? _selectedVehicleId;
  bool _busy = false;

  Future<void> _importOdoStat() async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await ref.read(filePlatformProvider).pickOdoStatFile();
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    final result = await ref
        .read(odoStatImportServiceProvider)
        .importFile(path);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case Ok(:final value):
        messenger.showSnackBar(
          SnackBar(content: Text(describeOdoStatImport(value))),
        );
      case Err(:final error):
        messenger.showSnackBar(
          SnackBar(content: Text('Import fehlgeschlagen: ${error.message}')),
        );
    }
  }

  Future<void> _addVehicle() async {
    final vehicleId = await VehicleFormSheet.show(context);
    if (vehicleId != null && mounted) {
      setState(() => _selectedVehicleId = vehicleId);
    }
  }

  Future<void> _finish(int vehicleId) async {
    setState(() => _busy = true);
    await ref
        .read(vehicleActionsProvider)
        .assignLegacyTripsAndActivate(
          vehicleId,
        );
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vehicles = ref.watch(vehiclesProvider).value ?? const <Vehicle>[];
    final unassignedTrips = ref.watch(unassignedTripCountProvider).value ?? 0;
    final selectable = [
      for (final vehicle in vehicles)
        if (!vehicle.isArchived) vehicle,
    ];
    // Preselect: the user's explicit pick, else the active vehicle (after an
    // OdoStat import: the first imported one), else the first selectable.
    final activeId = ref.watch(activeVehicleIdProvider);
    int? selectedVehicleId;
    for (final candidate in [_selectedVehicleId, activeId]) {
      if (selectable.any((vehicle) => vehicle.id == candidate)) {
        selectedVehicleId = candidate;
        break;
      }
    }
    selectedVehicleId ??= selectable.isEmpty ? null : selectable.first.id;
    final finishVehicleId = selectedVehicleId;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          children: [
            Icon(
              Icons.directions_car_filled_outlined,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'Deine Fahrzeuge',
              style: theme.textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Fahrten, Abdeckung, Tankvorgänge und Kilometerstände gehören '
              'ab jetzt zu einem Fahrzeug. Übernimm deine Fahrzeuge aus '
              'OdoStat oder lege ein neues an.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.tonalIcon(
              key: const Key('setup-import-odostat'),
              onPressed: _busy ? null : _importOdoStat,
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Aus OdoStat übernehmen'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('setup-add-vehicle'),
              onPressed: _busy ? null : _addVehicle,
              icon: const Icon(Icons.add),
              label: const Text('Neues Fahrzeug anlegen'),
            ),
            if (vehicles.isNotEmpty) ...[
              const SizedBox(height: 32),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                'Vorhanden: ${vehicles.map((vehicle) => vehicle.name).join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              if (selectable.isEmpty)
                const Text(
                  'Alle Fahrzeuge sind archiviert. Lege ein neues Fahrzeug an, '
                  'um fortzufahren.',
                )
              else ...[
                Text(
                  unassignedTrips > 0
                      ? '$unassignedTrips vorhandene Fahrten gehören zu:'
                      : 'Aktives Fahrzeug:',
                  key: const Key('setup-assign-label'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  key: ValueKey('setup-vehicle-$selectedVehicleId'),
                  initialValue: selectedVehicleId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final vehicle in selectable)
                      DropdownMenuItem(
                        value: vehicle.id,
                        child: Text(vehicle.name),
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _selectedVehicleId = value),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  key: const Key('setup-finish'),
                  onPressed: _busy || finishVehicleId == null
                      ? null
                      : () => _finish(finishVehicleId),
                  child: const Text('Weiter'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
