/// How a vehicle is powered. Drives the entry UI (litres vs. kWh) and which
/// consumption unit is shown (L/100km vs. kWh/100km).
///
/// Persisted as its enum [name] (TEXT) — the stored strings are identical to
/// OdoStat's so imported rows map 1:1. Never rename a value.
enum PropulsionType {
  petrol,
  diesel,
  hybrid,
  electric;

  /// True for battery-electric vehicles (entries are charges in kWh).
  bool get isElectric => this == PropulsionType.electric;

  /// German UI label.
  String get label => switch (this) {
    PropulsionType.petrol => 'Benzin',
    PropulsionType.diesel => 'Diesel',
    PropulsionType.hybrid => 'Hybrid',
    PropulsionType.electric => 'Elektro',
  };
}
