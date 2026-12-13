// Tests for [OverpassEndpointProbe] — the Settings connection test.

import 'dart:async';

import 'package:auto_explore/features/matching/data/overpass_endpoint_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final Uri _endpoint = Uri.parse('https://probe.test/api/interpreter');

Future<OverpassProbeResult> _probeWith(
  Future<http.Response> Function(http.Request request) handler, {
  Duration timeout = const Duration(seconds: 20),
}) => OverpassEndpointProbe(
  httpClient: MockClient(handler),
  timeout: timeout,
).probe(_endpoint);

void main() {
  group('OverpassEndpointProbe', () {
    test('valid JSON envelope → ok, posts the probe query', () async {
      late http.Request seen;
      final result = await _probeWith((request) async {
        seen = request;
        return http.Response('{"version":0.6,"elements":[]}', 200);
      });

      expect(result.status, OverpassProbeStatus.ok);
      expect(result.statusCode, 200);
      expect(seen.method, 'POST');
      expect(
        Uri.decodeQueryComponent(seen.body),
        contains(OverpassEndpointProbe.probeQuery),
      );
      expect(seen.headers['User-Agent'], startsWith('Trailblazer/'));
    });

    for (final code in [401, 403, 404]) {
      test('HTTP $code → rejected (invalid / expired key)', () async {
        final result = await _probeWith(
          (_) async => http.Response('nope', code),
        );
        expect(result.status, OverpassProbeStatus.rejected);
        expect(result.statusCode, code);
      });
    }

    for (final code in [429, 502, 504]) {
      test('HTTP $code → busy', () async {
        final result = await _probeWith(
          (_) async => http.Response('busy', code),
        );
        expect(result.status, OverpassProbeStatus.busy);
      });
    }

    test('HTML error page under HTTP 200 → busy', () async {
      final result = await _probeWith(
        (_) async => http.Response(
          '<html><p>runtime error: server too busy</p></html>',
          200,
        ),
      );
      expect(result.status, OverpassProbeStatus.busy);
    });

    test('JSON error remark under HTTP 200 → busy', () async {
      final result = await _probeWith(
        (_) async => http.Response(
          '{"elements":[],"remark":"runtime error: Query timed out"}',
          200,
        ),
      );
      expect(result.status, OverpassProbeStatus.busy);
    });

    test('no answer within the timeout → timeout', () async {
      final never = Completer<http.Response>();
      final result = await _probeWith(
        (_) => never.future,
        timeout: const Duration(milliseconds: 20),
      );
      expect(result.status, OverpassProbeStatus.timeout);
      expect(result.statusCode, isNull);
    });

    test('client exception → unreachable', () async {
      final result = await _probeWith(
        (_) async => throw http.ClientException('no route'),
      );
      expect(result.status, OverpassProbeStatus.unreachable);
    });
  });
}
