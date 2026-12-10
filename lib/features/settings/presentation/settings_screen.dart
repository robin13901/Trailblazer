import 'package:auto_explore/core/theme/frosted_app_bar_background.dart';
import 'package:auto_explore/features/settings/presentation/widgets/about_section.dart';
import 'package:auto_explore/features/settings/presentation/widgets/api_keys_section.dart';
import 'package:auto_explore/features/settings/presentation/widgets/coverage_color_section.dart';
import 'package:auto_explore/features/settings/presentation/widgets/data_backup_section.dart';
import 'package:auto_explore/features/settings/presentation/widgets/permissions_section.dart';
import 'package:auto_explore/features/vehicles/presentation/widgets/active_vehicle_section.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Grouped Settings screen.
///
/// Section order:
///   0. Vehicle        — ActiveVehicleSection (active vehicle + management)
///   1. Data & Backup  — DataBackupSection (+ OdoStat import)
///   2. Coverage       — CoverageColorSection
///   3. API keys       — ApiKeysSection
///   4. Permissions    — PermissionsSection
///   5. About          — AboutSection
///   6. Developer      — debug-only StressCoverageTile
///
/// This is a top-level route (`/settings`), NOT inside the shell.
/// Reachable from the top-left settings glass button on the map screen.
///
/// The app bar is frosted glass ([FrostedAppBarBackground]) with the theme's
/// hairline border; the body extends behind it so the list scrolls underneath
/// and is blurred there.
///
/// The native MapLibre attribution button is pushed off-screen; MapTiler +
/// OSM license terms are satisfied by exposing attribution here in a
/// user-reachable "common area".
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // The body extends behind the (translucent) app bar, so the list starts
    // below status bar + toolbar and scrolls underneath it.
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return Scaffold(
      extendBodyBehindAppBar: true,
      // Frosted (blur + strong tint) so list text scrolling beneath the bar
      // stays out of the way of the title.
      appBar: AppBar(
        title: const Text('Einstellungen'),
        backgroundColor: Colors.transparent,
        flexibleSpace: const FrostedAppBarBackground(),
      ),
      body: ListView(
        padding: EdgeInsets.only(top: topInset),
        children: const [
          // ── Vehicle ─────────────────────────────────────────────────────
          _SectionHeader('Fahrzeug'),
          ActiveVehicleSection(),

          // ── Data & Backup ───────────────────────────────────────────────
          Divider(height: 1),
          _SectionHeader('Daten & Backup'),
          DataBackupSection(),

          // ── Coverage ────────────────────────────────────────────────────
          Divider(height: 1),
          _SectionHeader('Abdeckung'),
          CoverageColorSection(),

          // ── API keys ────────────────────────────────────────────────────
          Divider(height: 1),
          _SectionHeader('API-Keys'),
          ApiKeysSection(),

          // ── Permissions ─────────────────────────────────────────────────
          Divider(height: 1),
          _SectionHeader('Berechtigungen'),
          PermissionsSection(),

          // ── About ────────────────────────────────────────────────────────
          Divider(height: 1),
          _SectionHeader('Über'),
          AboutSection(),

          // ── Developer (debug-only) ────────────────────────────────────────
          if (kDebugMode) ...[
            Divider(height: 1),
            _SectionHeader('Entwickler'),
            _StressCoverageTile(),
          ],
        ],
      ),
    );
  }
}

/// REN-04 stress harness entry (Plan 07-07).
/// Compiled out of release builds — only present in debug.
class _StressCoverageTile extends StatelessWidget {
  const _StressCoverageTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: const Text('Abdeckung-Stresstest'),
      subtitle: const Text('50k Segmente · fps-Anzeige'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/settings/stress-coverage'),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
