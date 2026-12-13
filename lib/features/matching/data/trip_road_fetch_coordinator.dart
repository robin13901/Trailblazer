// Phase 4 rescope Wave 2 (Plan 04-15):
// Orchestrates the road-fetch side of the trip lifecycle.
//
// Called by:
//   * `TrackingService.stopActive` (or equivalent) at trip close — flips the
//     trip to `pendingRoadData`, attempts an Overpass fetch, and either
//     flips to `pending` on success or enqueues a `pending_road_fetches`
//     row on failure.
//   * `app.dart` at `AppLifecycleState.resumed` — walks the queue and
//     retries drainable rows with exponential backoff
//     (15 s / 30 s / 1 min / 2 min, then every 5 min — never abandoned).
//     While the app runs, a retry timer re-drains on that same schedule, so a
//     failed fetch is retried without the user having to reopen the app.
//
// Phase 5 (Plan 05-07): accepts an optional [TripMatchCoordinator] param.
// After each successful `transitionToPending` call (both online path and
// drain path), fires `matchCoordinator?.onTripReadyForMatching(tripId)`
// as an unawaited fire-and-forget — the match pipeline runs in the
// background; the fetch coordinator's SLA is "return quickly".

import 'dart:async';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/pending_road_fetches_dao.dart';
import 'package:auto_explore/core/errors/domain_error.dart';
import 'package:auto_explore/features/matching/data/connectivity_seam.dart';
import 'package:auto_explore/features/matching/data/tile_bbox_math.dart';
import 'package:auto_explore/features/matching/data/trip_match_coordinator.dart';
import 'package:auto_explore/features/matching/data/way_candidate_source.dart';
import 'package:auto_explore/features/trips/data/trips_dao.dart';
import 'package:auto_explore/features/trips/data/trips_repository.dart';
import 'package:logging/logging.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;

/// Backoff schedule for offline-retry attempts on the pending fetch queue.
///
/// Attempts are clamped to `[0, delays.length - 1]`, so from the 5th attempt
/// on a row is retried every 5 min. Rows are NEVER abandoned (2026-12-13): an
/// abandoned row left its trip spinning at "wird abgeglichen" forever with no
/// recovery path short of a version-bumped startup migration.
///
/// Short on purpose (2026-12-13, was 5 min → 24 h): failures are almost always
/// a momentarily overloaded public Overpass instance, not an outage, and the
/// user is looking at the spinner. Still exponential + capped so a genuinely
/// down server is not hammered.
const List<Duration> kPendingFetchBackoff = [
  Duration(seconds: 15),
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 2),
  Duration(minutes: 5),
];

/// Receives a failed road fetch's reason, for diagnostics (Settings dialog +
/// DB export). Must not throw.
typedef RoadFetchErrorSink = void Function(int tripId, String message);

/// Schedules [callback] after [delay]; returns a handle that cancels it.
/// Injectable so tests never leave real timers pending.
typedef RetryScheduler =
    void Function() Function(
      Duration delay,
      void Function() callback,
    );

void Function() _timerRetryScheduler(
  Duration delay,
  void Function() callback,
) {
  final timer = Timer(delay, callback);
  return timer.cancel;
}

class TripRoadFetchCoordinator {
  TripRoadFetchCoordinator({
    required WayCandidateSource source,
    required PendingRoadFetchesDao pendingDao,
    required TripsRepository repository,
    required ConnectivitySeam connectivity,
    required TripsDao tripsDao,
    TileBboxMath tileMath = const TileBboxMath(),
    DateTime Function()? now,
    TripMatchCoordinator? matchCoordinator,
    MatchProgressSink? progressSink,
    MatchProgressClearSink? progressClearSink,
    RoadFetchErrorSink? errorSink,
    RetryScheduler? retryScheduler,
  }) : _source = source,
       _pendingDao = pendingDao,
       _repository = repository,
       _connectivity = connectivity,
       _tripsDao = tripsDao,
       _tileMath = tileMath,
       _now = now ?? DateTime.now,
       _matchCoordinator = matchCoordinator,
       _progressSink = progressSink,
       _progressClearSink = progressClearSink,
       _errorSink = errorSink,
       _retryScheduler = retryScheduler ?? _timerRetryScheduler;

  final WayCandidateSource _source;
  final PendingRoadFetchesDao _pendingDao;
  final TripsRepository _repository;
  final ConnectivitySeam _connectivity;
  final TripsDao _tripsDao;
  final TileBboxMath _tileMath;
  final DateTime Function() _now;

  /// Optional Phase 5 match coordinator. When set, fires
  /// [TripMatchCoordinator.onTripReadyForMatching] (unawaited) immediately
  /// after each trip transitions to `pending`. When null, matching is
  /// triggered only via [TripMatchCoordinator.processPending] on app resume.
  final TripMatchCoordinator? _matchCoordinator;

  /// Optional UI progress sink (2026-07-21). Fed `(tripId, done/totalTiles)` as
  /// road tiles are fetched so the history pill shows N/M tile progress during
  /// the `pendingRoadData` phase instead of an indeterminate spinner. Writes
  /// the same `tripId → 0.0..1.0` slot the matcher later reuses.
  final MatchProgressSink? _progressSink;

  /// Clears the progress entry (see [_progressSink]) at the fetch→match
  /// handoff, so the matcher's own fix-based progress starts clean rather than
  /// resuming from the fetch's terminal 100 %.
  final MatchProgressClearSink? _progressClearSink;

  final RoadFetchErrorSink? _errorSink;
  final RetryScheduler _retryScheduler;

  /// Cancels the pending in-app retry timer, if one is armed.
  void Function()? _cancelPendingRetry;

  final _log = Logger('trip_road_fetch_coordinator');

  /// The drain currently in progress, if any. [drainQueue] is single-flight:
  /// every app resume calls it, and a heavy tile fetch can outlive several
  /// resumes. Overlapping drains each read the same row and each bumped
  /// `attempts` on failure, burning the whole backoff schedule within hours
  /// (2026-12-13, trip 118: 5 attempts in 18 h).
  Future<void>? _drainInFlight;

  /// Trips whose road fetch is running right now (trip-stop path or a drain).
  /// A drain skips them instead of fetching the same tiles a second time.
  final Set<int> _fetchingTripIds = {};

  /// Called by `TrackingService` immediately after a trip has been closed
  /// but before its status has advanced past `recording`. The coordinator
  /// owns the transition to `pendingRoadData` / `pending` from here.
  ///
  /// [bbox] is the trip's bounding box (min/max lat/lon), typically taken
  /// straight from `TripSummary`. An "empty" bbox (all zeros) is treated as
  /// "nothing to fetch" — the trip advances straight to `pending`.
  ///
  /// A [polyline]-driven overload is provided for tests and future extension
  /// points; if given, its bbox is used instead of [bbox].
  Future<void> onTripStopped(
    int tripId, {
    ({double minLat, double minLon, double maxLat, double maxLon})? bbox,
    List<LatLng>? polyline,
  }) async {
    assert(
      bbox != null || polyline != null,
      'onTripStopped requires bbox or polyline',
    );

    // 1. Transition to pendingRoadData first so the UI reflects the queued
    //    state immediately, even if the network attempt takes seconds.
    await _repository.transitionToPendingRoadData(tripId);

    final effectiveBbox = polyline != null && polyline.isNotEmpty
        ? _bboxOf(polyline)
        : bbox!;

    if (_isEmptyBbox(effectiveBbox)) {
      _log.info(
        'trip $tripId has empty bbox — skipping fetch, going to pending',
      );
      await _repository.transitionToPending(tripId);
      // Phase 5 hook: fire matching in the background (unawaited).
      unawaited(
        _matchCoordinator?.onTripReadyForMatching(tripId),
      );
      return;
    }

    // 2. Enqueue-FIRST (2026-07-21 orphan fix). Persist a drainable queue row
    //    BEFORE any network attempt (idempotent — skip if one already exists).
    //    Previously the row was written only in the error catch, so a process
    //    death mid-fetch (common right after a long drive) threw nothing, left
    //    no row, and stranded the trip in `pendingRoadData` forever — invisible
    //    to both drainQueue (walks the queue) and processPending (pending only).
    //    With the row always present, drainQueue on the next resume recovers it.
    await _enqueueIfAbsent(tripId, effectiveBbox);

    // 3. Offline path — the row is enqueued; drainQueue picks it up later.
    if (!await _connectivity.isOnline()) {
      _log.info('offline — trip $tripId enqueued for later fetch');
      return;
    }

    // 4. Online path — attempt fetch. On success, remove the queue row and
    //    advance to pending. On error, leave the row in place (do NOT bump
    //    attempts here — that is drainQueue's job) so the next drain retries.
    _fetchingTripIds.add(tripId);
    try {
      await _fetchTiles(tripId, effectiveBbox);
      await _pendingDao.removeByTrip(tripId);
      await _repository.transitionToPending(tripId);
      _progressClearSink?.call(tripId);
      // Phase 5 hook: fire matching in the background (unawaited).
      unawaited(
        _matchCoordinator?.onTripReadyForMatching(tripId),
      );
    } on Object catch (e, st) {
      _log.warning(
        'trip $tripId fetch failed — leaving queued for drain: $e',
        e,
        st,
      );
      _progressClearSink?.call(tripId);
      _reportError(tripId, e);
      _scheduleRetry(kPendingFetchBackoff.first);
    } finally {
      _fetchingTripIds.remove(tripId);
    }
  }

  /// Enqueue a pending-fetch row for [tripId] unless one already exists
  /// (idempotent — safe to call on every stop and on reconcile).
  Future<void> _enqueueIfAbsent(
    int tripId,
    ({double minLat, double minLon, double maxLat, double maxLon}) bbox,
  ) async {
    if (await _pendingDao.getByTrip(tripId) != null) return;
    await _pendingDao.enqueue(
      tripId: tripId,
      minLat: bbox.minLat,
      minLon: bbox.minLon,
      maxLat: bbox.maxLat,
      maxLon: bbox.maxLon,
    );
  }

  /// Fetch this trip's road tiles, corridor-restricted to the tiles the GPS
  /// path actually crosses (not the whole bbox rectangle) and reporting per-
  /// tile progress to [_progressSink]. Falls back to full-bbox behaviour when
  /// the trip has no stored points.
  Future<void> _fetchTiles(
    int tripId,
    ({double minLat, double minLon, double maxLat, double maxLon}) bbox,
  ) async {
    final points = await _tripsDao.listPointsForTrip(tripId);
    final restrict = points.isEmpty
        ? null
        : _tileMath.tilesForPath(
            [for (final p in points) (lat: p.lat, lon: p.lon)],
          );
    final sink = _progressSink;
    await _source.fetchWaysInBbox(
      minLat: bbox.minLat,
      minLon: bbox.minLon,
      maxLat: bbox.maxLat,
      maxLon: bbox.maxLon,
      restrictTiles: restrict,
      onTileProgress: sink == null
          ? null
          : (done, total) {
              if (total > 0) sink(tripId, done / total);
            },
    );
  }

  /// Walk the pending queue, respecting exponential backoff, and retry
  /// drainable rows. Invoked on app resume (`AppLifecycleState.resumed` —
  /// wired in `lib/app.dart`) and — if a connectivity stream is present in
  /// the future — on connectivity restore.
  ///
  /// Single-flight: a call while a drain is running joins that drain instead
  /// of starting a second one. Trips whose fetch is already running (see
  /// [_fetchingTripIds]) are skipped.
  Future<void> drainQueue({DateTime? now}) =>
      _drainInFlight ??= _drainQueueOnce(now: now).whenComplete(
        () => _drainInFlight = null,
      );

  Future<void> _drainQueueOnce({DateTime? now}) async {
    final n = now ?? _now();
    final pending = await _pendingDao.listPending();
    Duration? nextRetry;
    void considerRetry(Duration delay) {
      if (nextRetry == null || delay < nextRetry!) nextRetry = delay;
    }

    for (final row in pending) {
      if (_fetchingTripIds.contains(row.tripId)) {
        _log.fine('trip ${row.tripId} fetch already running — skipping');
        continue;
      }
      if (!_backoffElapsed(row, n)) {
        considerRetry(_remainingBackoff(row, n));
        continue;
      }
      final bbox = (
        minLat: row.bboxMinLat,
        minLon: row.bboxMinLon,
        maxLat: row.bboxMaxLat,
        maxLon: row.bboxMaxLon,
      );
      _fetchingTripIds.add(row.tripId);
      try {
        await _fetchTiles(row.tripId, bbox);
        await _pendingDao.removeByTrip(row.tripId);
        await _repository.transitionToPending(row.tripId);
        _progressClearSink?.call(row.tripId);
        // Phase 5 hook: fire matching in the background (unawaited).
        unawaited(
          _matchCoordinator?.onTripReadyForMatching(row.tripId),
        );
        _log.info('drained trip ${row.tripId} → pending');
      } on Object catch (e) {
        _log.warning('drain retry failed for trip ${row.tripId}: $e');
        _progressClearSink?.call(row.tripId);
        _reportError(row.tripId, e);
        await _pendingDao.incrementAttempts(row.id, now: n);
        considerRetry(_backoffFor(row.attempts + 1));
      } finally {
        _fetchingTripIds.remove(row.tripId);
      }
    }
    if (nextRetry != null) _scheduleRetry(nextRetry!);
  }

  /// Arms an in-app timer that re-runs [drainQueue] after [delay], replacing
  /// any timer already armed. Without it a failed fetch would only be retried
  /// on the next app resume.
  void _scheduleRetry(Duration delay) {
    _cancelPendingRetry?.call();
    _cancelPendingRetry = _retryScheduler(delay, () {
      _cancelPendingRetry = null;
      unawaited(drainQueue());
    });
  }

  /// Cancels the in-app retry timer. Called when the provider is disposed.
  void dispose() {
    _cancelPendingRetry?.call();
    _cancelPendingRetry = null;
  }

  void _reportError(int tripId, Object error) {
    final message = error is DomainError ? error.message : '$error';
    try {
      _errorSink?.call(tripId, message);
    } on Object catch (sinkError) {
      _log.fine('road-fetch error sink threw: $sinkError');
    }
  }

  /// Startup self-heal (2026-07-21): re-enqueue trips stranded at
  /// `pendingRoadData` that have NO `pending_road_fetches` row. Such orphans
  /// predate the enqueue-first fix (or arose from a mid-fetch crash before the
  /// row was written) and are invisible to [drainQueue] and
  /// `TripMatchCoordinator.processPending`, so they spin forever. After this
  /// runs, the caller's [drainQueue] completes them normally.
  ///
  /// Trips with a null/degenerate bbox are advanced straight to `pending`
  /// (nothing to fetch). Returns the number of trips reconciled (enqueued or
  /// advanced). Best-effort per trip — a failure is logged and skipped.
  Future<int> reconcileOrphanedPendingRoadData() async {
    final orphans = await _tripsDao.listPendingRoadDataTrips();
    var reconciled = 0;
    for (final trip in orphans) {
      try {
        if (await _pendingDao.getByTrip(trip.id) != null) continue; // has a row
        final bbox = _bboxOfTrip(trip);
        if (bbox == null || _isEmptyBbox(bbox)) {
          // No geometry to fetch — advance so it can be matched (0 intervals).
          await _repository.transitionToPending(trip.id);
          unawaited(_matchCoordinator?.onTripReadyForMatching(trip.id));
          reconciled++;
          continue;
        }
        await _enqueueIfAbsent(trip.id, bbox);
        reconciled++;
        _log.info('reconciled orphaned pendingRoadData trip ${trip.id}');
      } on Object catch (e, st) {
        _log.warning('reconcile failed for trip ${trip.id}: $e', e, st);
      }
    }
    if (reconciled > 0) {
      _log.info('reconcileOrphanedPendingRoadData: $reconciled trip(s)');
    }
    return reconciled;
  }

  /// Trip's stored bbox as a record, or null when any bbox column is null.
  ({double minLat, double minLon, double maxLat, double maxLon})? _bboxOfTrip(
    Trip trip,
  ) {
    if (trip.bboxMinLat == null ||
        trip.bboxMinLon == null ||
        trip.bboxMaxLat == null ||
        trip.bboxMaxLon == null) {
      return null;
    }
    return (
      minLat: trip.bboxMinLat!,
      minLon: trip.bboxMinLon!,
      maxLat: trip.bboxMaxLat!,
      maxLon: trip.bboxMaxLon!,
    );
  }

  bool _backoffElapsed(PendingRoadFetch row, DateTime now) =>
      _remainingBackoff(row, now) <= Duration.zero;

  Duration _remainingBackoff(PendingRoadFetch row, DateTime now) {
    if (row.lastAttemptAt == null) return Duration.zero;
    return _backoffFor(row.attempts) - now.difference(row.lastAttemptAt!);
  }

  static Duration _backoffFor(int attempts) =>
      kPendingFetchBackoff[attempts.clamp(0, kPendingFetchBackoff.length - 1)];

  ({double minLat, double minLon, double maxLat, double maxLon}) _bboxOf(
    List<LatLng> polyline,
  ) {
    var minLat = 90.0;
    var minLon = 180.0;
    var maxLat = -90.0;
    var maxLon = -180.0;
    for (final p in polyline) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    return (
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
    );
  }

  bool _isEmptyBbox(
    ({double minLat, double minLon, double maxLat, double maxLon}) b,
  ) => b.minLat == 0 && b.maxLat == 0 && b.minLon == 0 && b.maxLon == 0;
}
