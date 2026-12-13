// 2026-12-13 (storage trick 3): one-shot, local-only re-encode of every
// cached Overpass tile to the compact form (`compactOverpassBody`). No network
// — the tiles stay usable and only lose data the parser never reads.

import 'dart:isolate';
import 'dart:typed_data';

import 'package:auto_explore/core/db/daos/overpass_way_cache_dao.dart';
import 'package:auto_explore/features/matching/data/overpass_payload_compactor.dart';
import 'package:logging/logging.dart';

/// Re-encodes a gzipped tile payload. Injectable so tests run inline.
typedef GzipPayloadCompactor = Future<Uint8List> Function(Uint8List payload);

/// Default compactor: decode → strip → re-gzip on a short-lived isolate, so
/// a 5 MB tile never janks the UI thread.
Future<Uint8List> compactPayloadOnIsolate(Uint8List payload) =>
    Isolate.run(() => compactGzippedOverpassBody(payload));

/// Result of a compaction pass.
typedef TileCacheCompactionResult = ({
  int tilesCompacted,
  int bytesBefore,
  int bytesAfter,
});

class TileCacheCompactionService {
  TileCacheCompactionService({
    required OverpassWayCacheDao cacheDao,
    GzipPayloadCompactor compactor = compactPayloadOnIsolate,
  }) : _cacheDao = cacheDao,
       _compactor = compactor;

  final OverpassWayCacheDao _cacheDao;
  final GzipPayloadCompactor _compactor;
  final _log = Logger('tile_cache_compaction');

  /// Compacts every cached tile, one row at a time (bounded memory). A tile
  /// re-fetched meanwhile (newer `fetched_at`) is skipped, a tile that fails
  /// to decode is left untouched. Ends with an LRU budget pass so the new
  /// 30 MB limit applies immediately.
  Future<TileCacheCompactionResult> run() async {
    final bytesBefore = await _cacheDao.totalBytes();
    var compacted = 0;
    for (final key in await _cacheDao.listKeys()) {
      final row = await _cacheDao.getByTile(key.z, key.x, key.y);
      if (row == null) continue;
      try {
        final payload = await _compactor(row.payloadGzip);
        if (payload.length >= row.payloadGzip.length) continue;
        compacted += await _cacheDao.replacePayloadIfUnchanged(
          z: key.z,
          x: key.x,
          y: key.y,
          expectedFetchedAt: row.fetchedAt,
          payloadGzip: payload,
          // The parser's view is unchanged by compaction, so is the count.
          wayCount: row.wayCount,
        );
      } on Object catch (error) {
        _log.warning('compaction skipped tile ${key.x}/${key.y}: $error');
      }
    }
    await _cacheDao.enforceBudget();
    final bytesAfter = await _cacheDao.totalBytes();
    _log.info(
      'compacted $compacted tile(s): $bytesBefore → $bytesAfter bytes',
    );
    return (
      tilesCompacted: compacted,
      bytesBefore: bytesBefore,
      bytesAfter: bytesAfter,
    );
  }
}
