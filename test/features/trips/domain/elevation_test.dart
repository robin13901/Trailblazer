import 'package:auto_explore/features/trips/domain/elevation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('elevationGainMeters', () {
    test('empty / single-sample series → 0', () {
      expect(elevationGainMeters(const <double?>[]), 0);
      expect(elevationGainMeters(const <double?>[100]), 0);
    });

    test('all-null series → 0', () {
      expect(elevationGainMeters(const <double?>[null, null, null]), 0);
    });

    test('monotone climb sums the total rise', () {
      // 100 → 110 → 125: both steps clear the 3 m deadband → 25 m gain.
      expect(elevationGainMeters(const [100.0, 110.0, 125.0]), closeTo(25, 1e-9));
    });

    test('descents are never subtracted (ascent-only)', () {
      // Up 20, down 20: net 0, but total ascent is the 20 m climb.
      expect(elevationGainMeters(const [100.0, 120.0, 100.0]), closeTo(20, 1e-9));
    });

    test('loop back to the start returns the climbs, not 0', () {
      // 100 → 150 → 100: a round trip. Net delta 0, ascent 50.
      expect(elevationGainMeters(const [100.0, 150.0, 100.0]), closeTo(50, 1e-9));
    });

    test('same hill climbed 10× counts the climb 10×', () {
      // Each cycle climbs 50 m then descends back. 10 cycles → 500 m.
      final series = <double>[];
      for (var i = 0; i < 10; i++) {
        series
          ..add(100)
          ..add(150);
      }
      series.add(100); // final descent
      expect(elevationGainMeters(series), closeTo(500, 1e-9));
    });

    test('sub-threshold jitter below the deadband does not accumulate', () {
      // Noise of ±1 m around 100 never clears the 3 m deadband → 0 gain.
      expect(
        elevationGainMeters(const [100.0, 101.0, 99.5, 100.5, 99.0, 101.0]),
        0,
      );
    });

    test('a real climb emerging from jitter is still credited once', () {
      // Jitter dips to 99, then a clean climb to 110 → 11 m from the trough
      // (the jitter contributes nothing on its own).
      expect(
        elevationGainMeters(const [100.0, 101.0, 99.0, 110.0]),
        closeTo(11, 1e-9),
      );
    });

    test('null gaps carry the reference over without fabricating a climb', () {
      // 100 → (gap) → 104: a single 4 m climb across the gap → 4 m.
      expect(
        elevationGainMeters(const [100.0, null, 104.0]),
        closeTo(4, 1e-9),
      );
    });

    test('descend-then-reascend measures the re-ascent from the trough', () {
      // 100 → 200 (climb 100) → 150 (descend, reference drops to 150) →
      // 210 (climb 60 from 150). Total ascent = 100 + 60 = 160.
      expect(
        elevationGainMeters(const [100.0, 200.0, 150.0, 210.0]),
        closeTo(160, 1e-9),
      );
    });

    test('custom threshold widens the deadband', () {
      // A 5 m step counts under a 4 m threshold but not under 10 m.
      expect(elevationGainMeters(const [100.0, 105.0], threshold: 4), 5);
      expect(elevationGainMeters(const [100.0, 105.0], threshold: 10), 0);
    });
  });
}
