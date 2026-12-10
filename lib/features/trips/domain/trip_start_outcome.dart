/// Result of asking the tracking service to start a manual recording.
///
/// Schema v12: a trip must always belong to a recordable vehicle, so a start
/// can be refused before any GPS work happens. The FAB maps the refusals to a
/// German hint.
enum TripStartOutcome {
  /// A new trip is recording.
  started,

  /// A trip was already recording — nothing changed.
  alreadyRecording,

  /// No vehicle exists yet — the user must create one first.
  noVehicle,

  /// The active vehicle is archived (read-only) — no new trips allowed.
  vehicleArchived,

  /// The trip row could not be opened (DB error, logged).
  failed;

  /// German hint for a refused start, or null when nothing needs explaining.
  String? get userHint => switch (this) {
    TripStartOutcome.noVehicle =>
      'Lege zuerst ein Fahrzeug an, um Fahrten aufzuzeichnen.',
    TripStartOutcome.vehicleArchived =>
      'Das aktive Fahrzeug ist archiviert. Wähle in den Einstellungen ein '
          'anderes Fahrzeug, um eine Fahrt aufzuzeichnen.',
    TripStartOutcome.failed =>
      'Die Aufzeichnung konnte nicht gestartet werden.',
    TripStartOutcome.started || TripStartOutcome.alreadyRecording => null,
  };
}
