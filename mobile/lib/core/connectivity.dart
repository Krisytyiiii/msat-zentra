// Zentra mobile — one place to ask "is the network usable right now?".
//
// Two things need it: the startup gate (serve the stored session snapshot
// instead of waiting on an unreachable API) and the staff shell's offline
// notice. The provider is overridable so widget tests never touch the plugin.

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Returns true when the device reports a usable connection. A platform
/// failure (or a test without the plugin registered) is treated as online so
/// the normal request path decides; cache fallback still applies.
final connectivityCheckProvider = Provider<Future<bool> Function()>((ref) {
  return () async {
    try {
      final result = await Connectivity().checkConnectivity();
      return !result.contains(ConnectivityResult.none);
    } catch (_) {
      return true;
    }
  };
});
