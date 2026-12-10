import 'dart:async';

import 'package:auto_explore/features/onboarding/data/onboarding_flag_repository.dart';
import 'package:auto_explore/features/vehicles/presentation/vehicle_setup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Splash screen: reads the `onboarding_done` flag once and redirects —
/// to onboarding, to the vehicle setup (schema v12: no vehicle yet, or trips
/// without a vehicle after the v11→v12 upgrade / an older restored backup),
/// or to the map.
///
/// Gating happens here (rather than a `GoRouter.redirect`) so the router
/// stays synchronous — see Plan 03 design note. Deep links land on splash
/// first, which is acceptable for a personal app.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    // Defer to a microtask so the first frame renders before we navigate.
    unawaited(Future<void>.microtask(_resolve));
  }

  Future<void> _resolve() async {
    final repo = ref.read(onboardingFlagRepositoryProvider);
    final done = await repo.isDone();
    if (!mounted) return;
    if (!done) {
      context.go('/onboarding');
      return;
    }
    final setupRequired = await isVehicleSetupRequired(ref);
    if (!mounted) return;
    context.go(setupRequired ? '/vehicle-setup' : '/');
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}
