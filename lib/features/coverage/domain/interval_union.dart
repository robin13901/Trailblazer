// Trailblazer Phase 6, Plan 06-01 (Wave 1 Task 1):
// Pure-Dart sweep-line union over half-open `[startMeters, endMeters)`
// intervals along a way. Drift-free and isolate-safe — no `dart:io`,
// no Riverpod, no generated code. Consumed by the coverage invalidation
// pipeline (this plan) and by the Phase-8 coverage-recompute pass.

import 'dart:math' as math;

import 'package:meta/meta.dart';

/// A single half-open interval `[startMeters, endMeters)` along a way.
///
/// Endpoint equality is deliberately allowed (`endMeters >= startMeters`)
/// so that a zero-length "point" interval survives round-trips through
/// the union pipeline; downstream length arithmetic degenerates to 0 as
/// expected.
@immutable
class Interval {
  const Interval(this.startMeters, this.endMeters)
    : assert(
        endMeters >= startMeters,
        'endMeters must be >= startMeters',
      );

  final double startMeters;
  final double endMeters;

  double get lengthMeters => endMeters - startMeters;

  @override
  bool operator ==(Object other) =>
      other is Interval &&
      other.startMeters == startMeters &&
      other.endMeters == endMeters;

  @override
  int get hashCode => Object.hash(startMeters, endMeters);

  @override
  String toString() => 'Interval($startMeters, $endMeters)';
}

/// Collapse overlapping and adjacent intervals into disjoint unions.
///
/// The returned list is sorted by [Interval.startMeters] ascending. The
/// input iterable is not mutated. Adjacent intervals (a.end == b.start)
/// are merged as a belt-and-suspenders guard against float-precision
/// noise on driven-way-interval sums.
List<Interval> unionIntervals(Iterable<Interval> intervals) {
  final sorted = intervals.toList()
    ..sort((a, b) => a.startMeters.compareTo(b.startMeters));
  if (sorted.isEmpty) return const [];

  final merged = <Interval>[sorted.first];
  for (var i = 1; i < sorted.length; i++) {
    final current = sorted[i];
    final last = merged.last;
    if (current.startMeters > last.endMeters) {
      merged.add(current);
    } else {
      merged[merged.length - 1] = Interval(
        last.startMeters,
        math.max(last.endMeters, current.endMeters),
      );
    }
  }
  return merged;
}

/// Sum of lengths of the disjoint union of [intervals]. Returns 0 for
/// an empty input.
double drivenLengthMeters(Iterable<Interval> intervals) {
  final merged = unionIntervals(intervals);
  var total = 0.0;
  for (final iv in merged) {
    total += iv.lengthMeters;
  }
  return total;
}

/// Subtract the [subtrahend] intervals from the [minuend] intervals, returning
/// the disjoint parts of [minuend] NOT covered by [subtrahend].
///
/// Both inputs are first unioned (so callers may pass raw, overlapping lists).
/// The result is sorted by start ascending and disjoint. Used by the per-trip
/// region breakdown (2026-11-29) to compute the "newly opened" meters of one
/// trip — the stretches it drove that no OTHER trip had driven before: subtract
/// the union of all other trips' intervals (on a given way) from this trip's.
///
/// Pure + isolate-safe. Returns an empty list when [minuend] is empty; returns
/// the unioned [minuend] unchanged when [subtrahend] is empty.
List<Interval> subtractIntervals(
  Iterable<Interval> minuend,
  Iterable<Interval> subtrahend,
) {
  final remaining = unionIntervals(minuend);
  if (remaining.isEmpty) return const [];
  final holes = unionIntervals(subtrahend);
  if (holes.isEmpty) return remaining;

  final out = <Interval>[];
  for (final piece in remaining) {
    var cursor = piece.startMeters;
    for (final hole in holes) {
      if (hole.endMeters <= cursor) continue; // hole entirely before cursor
      if (hole.startMeters >= piece.endMeters) break; // holes are sorted
      // Emit the gap before this hole, if any.
      if (hole.startMeters > cursor) {
        out.add(Interval(cursor, math.min(hole.startMeters, piece.endMeters)));
      }
      // Advance the cursor past the hole.
      if (hole.endMeters > cursor) cursor = hole.endMeters;
      if (cursor >= piece.endMeters) break;
    }
    if (cursor < piece.endMeters) {
      out.add(Interval(cursor, piece.endMeters));
    }
  }
  return out;
}

/// Length of the disjoint union of [intervals] that falls within the closed
/// meter-range `[rangeStart, rangeEnd]`.
///
/// Used by the durable clip-per-region recompute (2026-07-25): a driven way's
/// union intervals are intersected with each attribution row's in-region
/// meter-range so a partial drive credits ONLY the region that portion falls
/// in. Returns 0 for a degenerate range (`rangeEnd <= rangeStart`) or empty
/// input. Pure + isolate-safe.
double overlapLengthMeters(
  Iterable<Interval> intervals,
  double rangeStart,
  double rangeEnd,
) {
  if (rangeEnd <= rangeStart) return 0;
  final merged = unionIntervals(intervals);
  var total = 0.0;
  for (final iv in merged) {
    final lo = math.max(iv.startMeters, rangeStart);
    final hi = math.min(iv.endMeters, rangeEnd);
    if (hi > lo) total += hi - lo;
  }
  return total;
}
