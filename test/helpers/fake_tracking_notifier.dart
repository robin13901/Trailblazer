import 'package:auto_explore/features/trips/domain/tracking_state.dart';
import 'package:auto_explore/features/trips/domain/trip_start_outcome.dart';
import 'package:auto_explore/features/trips/presentation/providers/tracking_state_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tracking notifier fake with a fixed [TrackingState] — keeps widget tests
/// away from the real TrackingService (FGB facade + DB).
class FakeTrackingNotifier extends Notifier<TrackingState>
    implements TrackingNotifier {
  FakeTrackingNotifier([this.initialState = const TrackingIdle()]);

  final TrackingState initialState;

  @override
  TrackingState build() => initialState;

  @override
  Future<TripStartOutcome> startManual() async => TripStartOutcome.started;

  @override
  Future<void> stopActive() async {}
}

/// A recording state for tests that need "a trip is recording".
TrackingRecording fakeRecordingState() => TrackingRecording(
  tripId: 1,
  startedAt: DateTime(2026, 12, 10, 8),
  distanceMeters: 0,
  pointCount: 0,
  manuallyStarted: true,
);
