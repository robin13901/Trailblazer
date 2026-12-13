// Widget tests for the Settings "Overpass-Server testen" dialog.

import 'package:auto_explore/features/matching/data/matching_providers.dart';
import 'package:auto_explore/features/matching/data/overpass_endpoint_probe.dart';
import 'package:auto_explore/features/matching/data/overpass_pool.dart';
import 'package:auto_explore/features/matching/data/road_fetch_diagnostics.dart';
import 'package:auto_explore/features/settings/presentation/widgets/api_keys_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _secretKey = 'secret-key-1234';

class _FakeDiagnostics implements RoadFetchDiagnostics {
  _FakeDiagnostics(this._failure);

  final RoadFetchFailure? _failure;

  @override
  Future<RoadFetchFailure?> lastFailure() async => _failure;

  @override
  Future<void> record(int tripId, String message) async {}
}

class _FixedKeyNotifier extends NextGisKeyNotifier {
  _FixedKeyNotifier(this._key);

  final String _key;

  @override
  String build() => _key;
}

Future<void> _pumpDialog(
  WidgetTester tester, {
  required Future<http.Response> Function(http.Request) handler,
  String nextgisKey = '',
  RoadFetchFailure? lastFailure,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        overpassPoolEndpointsProvider.overrideWithValue([
          OverpassEndpointConfig(
            endpoint: Uri.parse('https://public.test/api/interpreter'),
            maxSlots: 2,
          ),
          if (nextgisKey.isNotEmpty)
            OverpassEndpointConfig(
              endpoint: Uri.parse(
                'https://overpass.nextgis.com/$nextgisKey/api/interpreter',
              ),
              maxSlots: 12,
            ),
        ]),
        overpassEndpointProbeProvider.overrideWithValue(
          OverpassEndpointProbe(httpClient: MockClient(handler)),
        ),
        nextgisApiKeyProvider.overrideWith(() => _FixedKeyNotifier(nextgisKey)),
        roadFetchDiagnosticsProvider.overrideWithValue(
          _FakeDiagnostics(lastFailure),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(body: OverpassConnectionTestDialog()),
      ),
    ),
  );
}

void main() {
  testWidgets('shows reachable public server and rejected NextGIS key', (
    tester,
  ) async {
    await _pumpDialog(
      tester,
      nextgisKey: _secretKey,
      handler: (request) async => request.url.host == 'overpass.nextgis.com'
          ? http.Response('not found', 404)
          : http.Response('{"elements":[]}', 200),
    );
    await tester.pumpAndSettle();

    expect(find.text('public.test'), findsOneWidget);
    expect(find.textContaining('Erreichbar'), findsOneWidget);
    expect(find.text('NextGIS (dein Key)'), findsOneWidget);
    expect(
      find.text('Abgelehnt (HTTP 404) – Key ungültig oder abgelaufen?'),
      findsOneWidget,
    );
    // The key itself must never be rendered.
    expect(find.textContaining(_secretKey), findsNothing);
  });

  testWidgets('hints when no NextGIS key is stored', (tester) async {
    await _pumpDialog(
      tester,
      handler: (_) async => http.Response('busy', 504),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Überlastet (HTTP 504)'), findsOneWidget);
    expect(find.text('Kein NextGIS-Key hinterlegt.'), findsOneWidget);
  });

  testWidgets('shows the last road-fetch failure with its reason', (
    tester,
  ) async {
    await _pumpDialog(
      tester,
      handler: (_) async => http.Response('{"elements":[]}', 200),
      lastFailure: RoadFetchFailure(
        tripId: 118,
        failedAt: DateTime(2026, 12, 13, 16, 39),
        message: 'maps.mail.ru: HTTP 504',
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Letzter Fehler beim Straßendaten-Laden (13.12. 16:39):\n'
        'maps.mail.ru: HTTP 504',
      ),
      findsOneWidget,
    );
  });

  test('describeProbeResult formats every status in German', () {
    String describe(OverpassProbeStatus status, {int? code}) =>
        describeProbeResult(
          OverpassProbeResult(
            status: status,
            latency: const Duration(milliseconds: 42),
            statusCode: code,
          ),
        );
    expect(describe(OverpassProbeStatus.ok, code: 200), 'Erreichbar · 42 ms');
    expect(
      describe(OverpassProbeStatus.timeout),
      'Keine Antwort (Zeitüberschreitung)',
    );
    expect(describe(OverpassProbeStatus.unreachable), 'Nicht erreichbar');
  });
}
