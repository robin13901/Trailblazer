import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';

/// The fuel/energy kind of a single refuel/charge entry.
///
/// Persisted as its enum [name] (TEXT) — the stored strings are identical to
/// OdoStat's so imported rows map 1:1. Never rename a value.
enum FuelType {
  superE5,
  superE10,
  superPlus,
  diesel,
  electric;

  /// True for an electric charge (amount in kWh instead of litres).
  bool get isElectric => this == FuelType.electric;

  /// German UI label.
  String get label => switch (this) {
    FuelType.superE5 => 'Super E5',
    FuelType.superE10 => 'Super E10',
    FuelType.superPlus => 'Super Plus',
    FuelType.diesel => 'Diesel',
    FuelType.electric => 'Strom',
  };

  /// Fuel types selectable for a vehicle with the given [propulsionType].
  static List<FuelType> forPropulsion(PropulsionType propulsionType) =>
      switch (propulsionType) {
        PropulsionType.electric => const [FuelType.electric],
        PropulsionType.diesel => const [FuelType.diesel],
        PropulsionType.petrol => const [
          FuelType.superE5,
          FuelType.superE10,
          FuelType.superPlus,
        ],
        PropulsionType.hybrid => const [
          FuelType.superE5,
          FuelType.superE10,
          FuelType.superPlus,
          FuelType.diesel,
          FuelType.electric,
        ],
      };
}
