import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/portal_service.dart';

/// Live-desk plumbing shared by the student and parent portal screens.
///
/// Mirrors the adviser desks: a visible-only poll, a refresh when the app
/// returns to the foreground, and an in-flight guard so a slow poll cannot
/// stack on pull-to-refresh. Opening a desk does *not* refetch — it paints the
/// saved copy and lets the poll (or the user) ask for fresh data, so in-app
/// navigation stays instant.
///
/// The mixer implements [refreshPortalDesks]; [refreshPortalNow] also switches
/// on the short fresh burst so the refetch asks the server instead of
/// replaying the saved copy.
mixin PortalLiveDesk<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Timer? _portalTimer;
  Future<void>? _portalFlight;
  AppLifecycleListener? _portalLifecycle;

  /// How often the visible desk asks for fresh data. Attendance does extra
  /// per-subject reads, so that desk polls slower.
  Duration get portalPollInterval => const Duration(seconds: 20);

  /// Refetch every read this desk renders.
  Future<void> refreshPortalDesks();

  bool get _portalVisible =>
      mounted &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed) &&
      ModalRoute.of(context)?.isCurrent == true &&
      TickerMode.valuesOf(context).enabled;

  /// Pull-to-refresh, the poll and the resume hooks all funnel here. The burst
  /// is closed when the flight settles so the next screen reads its saved copy
  /// instead of waiting on the network.
  Future<void> refreshPortalNow() {
    markPortalFresh();
    return _portalFlight ??= refreshPortalDesks().whenComplete(() {
      clearPortalFresh();
      _portalFlight = null;
    });
  }

  @override
  void initState() {
    super.initState();
    // A desk that mounts after a refresh on another screen should paint from
    // the cache, not inherit that screen's fresh burst.
    clearPortalFresh();
    _portalLifecycle = AppLifecycleListener(
      onResume: () {
        if (_portalVisible) unawaited(refreshPortalNow().catchError((_) {}));
      },
    );
    _portalTimer = Timer.periodic(portalPollInterval, (_) {
      if (_portalVisible) unawaited(refreshPortalNow().catchError((_) {}));
    });
  }

  @override
  void dispose() {
    _portalTimer?.cancel();
    _portalLifecycle?.dispose();
    super.dispose();
  }
}
