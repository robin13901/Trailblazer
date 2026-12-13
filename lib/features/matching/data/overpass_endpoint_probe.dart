// 2026-12-13: Settings "Overpass-Server testen" — lets the user check whether
// each pool endpoint (incl. their NextGIS key) answers right now, instead of
// guessing why a trip hangs at "wird abgeglichen".

import 'dart:async';

import 'package:http/http.dart' as http;

/// Outcome of a single endpoint probe.
enum OverpassProbeStatus {
  /// Valid Overpass JSON came back.
  ok,

  /// 401/403/404 — for NextGIS this means the key is invalid or expired.
  rejected,

  /// 429/5xx or a "too busy"/timeout body — server reachable but overloaded.
  busy,

  /// No answer within the probe timeout.
  timeout,

  /// Network error (DNS, TLS, no connection …).
  unreachable,
}

/// Result of probing one endpoint.
class OverpassProbeResult {
  const OverpassProbeResult({
    required this.status,
    required this.latency,
    this.statusCode,
  });

  final OverpassProbeStatus status;
  final Duration latency;
  final int? statusCode;
}

/// Sends a trivial Overpass query to an endpoint and classifies the answer.
///
/// The query (`node(1); out ids;`) is answered from the index in
/// milliseconds, so the probe measures availability, not query cost.
class OverpassEndpointProbe {
  const OverpassEndpointProbe({
    required http.Client httpClient,
    this.timeout = const Duration(seconds: 20),
    this.userAgent = 'Trailblazer/0.1 (github.com/I551358/Trailblazer)',
  }) : _httpClient = httpClient;

  final http.Client _httpClient;
  final Duration timeout;
  final String userAgent;

  static const String probeQuery = '[out:json][timeout:10];node(1);out ids;';

  Future<OverpassProbeResult> probe(Uri endpoint) async {
    final stopwatch = Stopwatch()..start();
    http.Response response;
    try {
      response = await _httpClient
          .post(
            endpoint,
            headers: {
              'User-Agent': userAgent,
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: 'data=${Uri.encodeQueryComponent(probeQuery)}',
          )
          .timeout(timeout);
    } on TimeoutException {
      return OverpassProbeResult(
        status: OverpassProbeStatus.timeout,
        latency: stopwatch.elapsed,
      );
    } on Object {
      return OverpassProbeResult(
        status: OverpassProbeStatus.unreachable,
        latency: stopwatch.elapsed,
      );
    }
    final latency = stopwatch.elapsed;
    final code = response.statusCode;
    final OverpassProbeStatus status;
    if (code == 200) {
      status = _looksLikeOverpassJson(response.body)
          ? OverpassProbeStatus.ok
          : OverpassProbeStatus.busy;
    } else if (code == 401 || code == 403 || code == 404) {
      status = OverpassProbeStatus.rejected;
    } else if (code == 429 || code >= 500) {
      status = OverpassProbeStatus.busy;
    } else {
      status = OverpassProbeStatus.unreachable;
    }
    return OverpassProbeResult(
      status: status,
      latency: latency,
      statusCode: code,
    );
  }

  /// A healthy answer is a JSON envelope with `elements` and no error remark.
  static bool _looksLikeOverpassJson(String body) {
    final lower = body.trimLeft().toLowerCase();
    if (lower.startsWith('<')) return false;
    if (!lower.contains('"elements"')) return false;
    return !(lower.contains('"remark"') && lower.contains('error'));
  }
}
