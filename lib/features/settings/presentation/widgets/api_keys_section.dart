import 'package:auto_explore/core/prefs/app_prefs.dart';
import 'package:auto_explore/features/matching/data/matching_providers.dart';
import 'package:auto_explore/features/matching/data/overpass_endpoint_probe.dart';
import 'package:auto_explore/features/matching/data/road_fetch_diagnostics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Settings section for user-supplied API keys.
///
/// Currently exposes a single entry: the NextGIS Overpass API key.
/// The key is stored on-device (SharedPreferences) and never committed to
/// source control.  When present, the Overpass pool appends a NextGIS
/// endpoint (8 extra slots, key-based — no IP throttling).
class ApiKeysSection extends ConsumerWidget {
  const ApiKeysSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentKey = ref.watch(nextgisApiKeyProvider);
    final hasKey = currentKey.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: const Text('NextGIS Overpass API-Key'),
          subtitle: Text(
            hasKey ? _maskKey(currentKey) : 'Nicht konfiguriert',
            style: TextStyle(
              color: hasKey
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showKeyDialog(context, ref, currentKey),
        ),
        ListTile(
          title: const Text('Overpass-Server testen'),
          subtitle: const Text(
            'Prüft, ob die Straßendaten-Server (und dein Key) antworten',
          ),
          trailing: const Icon(Icons.network_check),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => const OverpassConnectionTestDialog(),
          ),
        ),
      ],
    );
  }

  /// Shows at most the first and last four characters of the key separated by
  /// "••••" so the user can recognise their own key without exposing it fully.
  String _maskKey(String key) {
    if (key.length <= 8) return '••••••••';
    return '${key.substring(0, 4)}••••${key.substring(key.length - 4)}';
  }

  Future<void> _showKeyDialog(
    BuildContext context,
    WidgetRef ref,
    String currentKey,
  ) async {
    final controller = TextEditingController(text: currentKey);
    final result = await showDialog<_KeyDialogResult>(
      context: context,
      builder: (dialogContext) => _NextGisKeyDialog(controller: controller),
    );
    controller.dispose();

    if (result == null) return;

    final prefs = ref.read(appPrefsProvider);
    final String newKey;
    if (result == _KeyDialogResult.clear) {
      await prefs.clearNextGisApiKey();
      newKey = '';
    } else {
      newKey = controller.text.trim();
      await prefs.setNextGisApiKey(newKey);
    }
    ref.read(nextgisApiKeyProvider.notifier).currentKey = newKey;
  }
}

enum _KeyDialogResult { save, clear }

class _NextGisKeyDialog extends StatelessWidget {
  const _NextGisKeyDialog({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('NextGIS Overpass API-Key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Kostenlosen Key unter my.nextgis.com erstellen '
            '(→ Software & Services).',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'API-Key',
              hintText: 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx',
              border: OutlineInputBorder(),
            ),
            autocorrect: false,
            enableSuggestions: false,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(_KeyDialogResult.clear),
          child: const Text('Entfernen'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_KeyDialogResult.save),
          child: const Text('Speichern'),
        ),
      ],
    );
  }
}

/// Probes every endpoint of the Overpass pool in parallel and lists the
/// outcome per server. The NextGIS key never appears — only the host.
class OverpassConnectionTestDialog extends ConsumerStatefulWidget {
  const OverpassConnectionTestDialog({super.key});

  @override
  ConsumerState<OverpassConnectionTestDialog> createState() =>
      _OverpassConnectionTestDialogState();
}

class _OverpassConnectionTestDialogState
    extends ConsumerState<OverpassConnectionTestDialog> {
  late final List<Uri> _endpoints = [
    for (final config in ref.read(overpassPoolEndpointsProvider))
      config.endpoint,
  ];
  late final List<Future<OverpassProbeResult>> _probes = [
    for (final endpoint in _endpoints)
      ref.read(overpassEndpointProbeProvider).probe(endpoint),
  ];
  late final Future<RoadFetchFailure?> _lastFailure = ref
      .read(roadFetchDiagnosticsProvider)
      .lastFailure();

  @override
  Widget build(BuildContext context) {
    final hasNextGis = ref.read(nextgisApiKeyProvider).isNotEmpty;
    return AlertDialog(
      title: const Text('Overpass-Server'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < _endpoints.length; index++)
              _ProbeRow(
                label: _labelFor(_endpoints[index]),
                probe: _probes[index],
              ),
            if (!hasNextGis) ...[
              const SizedBox(height: 8),
              Text(
                'Kein NextGIS-Key hinterlegt.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            FutureBuilder<RoadFetchFailure?>(
              future: _lastFailure,
              builder: (context, snapshot) {
                final failure = snapshot.data;
                if (failure == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    describeRoadFetchFailure(failure),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Schließen'),
        ),
      ],
    );
  }

  static String _labelFor(Uri endpoint) =>
      endpoint.host == 'overpass.nextgis.com'
      ? 'NextGIS (dein Key)'
      : endpoint.host;
}

class _ProbeRow extends StatelessWidget {
  const _ProbeRow({required this.label, required this.probe});

  final String label;
  final Future<OverpassProbeResult> probe;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<OverpassProbeResult>(
      future: probe,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final Widget leading;
        final String detail;
        if (result == null) {
          leading = const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          );
          detail = 'Wird geprüft …';
        } else {
          final healthy = result.status == OverpassProbeStatus.ok;
          leading = Icon(
            healthy ? Icons.check_circle : Icons.error,
            color: healthy ? colors.primary : colors.error,
            size: 20,
          );
          detail = describeProbeResult(result);
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: Theme.of(context).textTheme.bodyLarge),
                    Text(detail, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// German description of the last failed road fetch, e.g.
/// `Letzter Fehler beim Straßendaten-Laden (13.12. 16:39): …`.
String describeRoadFetchFailure(RoadFetchFailure failure) {
  final local = failure.failedAt.toLocal();
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  final stamp =
      '${twoDigits(local.day)}.${twoDigits(local.month)}. '
      '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  return 'Letzter Fehler beim Straßendaten-Laden ($stamp):\n'
      '${failure.message}';
}

/// German one-line description of a probe outcome.
String describeProbeResult(OverpassProbeResult result) {
  final milliseconds = result.latency.inMilliseconds;
  final code = result.statusCode == null ? '' : ' (HTTP ${result.statusCode})';
  return switch (result.status) {
    OverpassProbeStatus.ok => 'Erreichbar · $milliseconds ms',
    OverpassProbeStatus.rejected =>
      'Abgelehnt$code – Key ungültig oder abgelaufen?',
    OverpassProbeStatus.busy => 'Überlastet$code – später erneut versuchen',
    OverpassProbeStatus.timeout => 'Keine Antwort (Zeitüberschreitung)',
    OverpassProbeStatus.unreachable => 'Nicht erreichbar$code',
  };
}
