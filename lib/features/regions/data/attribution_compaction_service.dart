// 2026-12-13 (storage trick 2): move whole-way attribution rows into compact
// storage (`WholeWayAttributions`). Lossless — readers see identical rows.

import 'dart:async';

import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:logging/logging.dart';

/// Runs [WayRegionAttributionDao.compactStoredWholeWays] chunk by chunk (500 ways each) until
/// no legacy whole-way rows remain. Each chunk is its own transaction, so the
/// pass can be interrupted at any point (app killed) without losing or
/// duplicating data, and readers in between always see a consistent state.
///
/// Cheap when there is nothing to do (one grouped scan of the boundary-way
/// rows), so it runs on every startup — that also covers restoring a backup
/// made before schema v15.
class AttributionCompactionService {
  AttributionCompactionService({
    required WayRegionAttributionDao attributionDao,
    this.waysPerChunk = 500,
  }) : _attributionDao = attributionDao;

  final WayRegionAttributionDao _attributionDao;
  final int waysPerChunk;
  final _log = Logger('attribution_compaction');

  /// Returns the number of ways moved to compact storage.
  Future<int> run() async {
    var moved = 0;
    while (true) {
      final chunk = await _attributionDao.compactStoredWholeWays(
        maxWays: waysPerChunk,
      );
      if (chunk == 0) break;
      moved += chunk;
      // Let frames and other DB work interleave between chunks.
      await Future<void>.delayed(Duration.zero);
    }
    if (moved > 0) _log.info('moved $moved way(s) to compact storage');
    return moved;
  }
}
