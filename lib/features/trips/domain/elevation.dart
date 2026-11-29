// Trailblazer trips — cumulative elevation-gain computation.
//
// Pure, isolate-safe (no dart:io, no Riverpod, no generated code) — mirrors
// `haversine.dart`. Consumed at trip-close time (TrackingService) and by the
// v10→v11 migration backfill over existing trips' `trip_points`.

/// Minimum per-step rise (meters) that counts toward the cumulative gain.
///
/// Raw GPS altitude is noisy (±several meters even when stationary); summing
/// every positive delta would inflate the total with jitter. A small deadband
/// swallows that noise while still crediting real climbs. 3 m is a common
/// hiking/cycling default (e.g. GPSBabel / many fitness apps).
const double kElevationStepThresholdMeters = 3;

/// Total CUMULATIVE elevation gain (total ascent) over an ordered altitude
/// series, in meters.
///
/// This is additive, NOT the net start↔end difference:
///   * every individual climb is summed;
///   * descents (negative deltas) are floored to zero and never subtracted;
///   * a loop back to the start therefore returns the sum of its climbs, not 0;
///   * driving the same hill N times counts that climb N times.
///
/// [altitudes] must be in trip order (by `seq`). Null entries (fixes without an
/// altitude reading) are skipped — the running "previous" altitude carries over
/// the gap, so a missing sample never fabricates or drops a climb on its own.
///
/// A step only counts once its rise since the last counted altitude reaches
/// [threshold], which both deadbands GPS jitter and prevents a slow drift from
/// accumulating sub-threshold noise. Returns 0 for fewer than two usable
/// samples.
double elevationGainMeters(
  Iterable<double?> altitudes, {
  double threshold = kElevationStepThresholdMeters,
}) {
  double? reference;
  var gain = 0.0;
  for (final altitude in altitudes) {
    if (altitude == null) continue;
    if (reference == null) {
      reference = altitude;
      continue;
    }
    final delta = altitude - reference;
    if (delta >= threshold) {
      // A real climb: credit it and advance the reference to this peak.
      gain += delta;
      reference = altitude;
    } else if (altitude < reference) {
      // Descending (or flat below the reference): move the reference down so
      // the NEXT climb is measured from this trough, not the old peak. Without
      // this a descent-then-climb would under-count the re-ascent.
      reference = altitude;
    }
    // else: a small rise below [threshold] — hold the reference and wait for
    // the climb to clear the deadband (so slow jitter never accumulates).
  }
  return gain;
}
