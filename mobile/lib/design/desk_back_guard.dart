// Android system back inside the persistent workspaces.
//
// Each workspace shell is a single GoRouter page. Without a PopScope the
// Android activity finishes on the first back press whenever the desk has
// nothing left to pop. This guard keeps the user in the app: a secondary desk
// first returns to its parent desk, and the workspace home only closes after a
// second back press inside the exit window.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// Resolves where one system-back press should land. A null answer falls back
/// to [DeskBackGuard.homePath]; the guard only warns when the target is the
/// current location.
typedef DeskBackTarget = String? Function(String location);

/// Returns true when the page consumed the back press itself, for example by
/// clearing the active shell search. The guard then does nothing else.
typedef DeskBackInterceptor = bool Function();

/// Two-step Android back guard for one workspace shell.
class DeskBackGuard extends StatefulWidget {
  const DeskBackGuard({
    super.key,
    required this.location,
    required this.homePath,
    required this.child,
    this.backTarget,
    this.onBackConsumed,
  });

  final String location;
  final String homePath;
  final Widget child;

  /// Optional route mapping; without it every non-home desk falls back to
  /// [homePath].
  final DeskBackTarget? backTarget;
  final DeskBackInterceptor? onBackConsumed;

  @override
  State<DeskBackGuard> createState() => _DeskBackGuardState();
}

class _DeskBackGuardState extends State<DeskBackGuard> {
  static const _exitWindow = Duration(seconds: 2);

  Timer? _resetTimer;
  bool _exitArmed = false;

  /// iOS has no system back button, and desktop/web must keep their native
  /// close behaviour. Only Android gets the double-press guard.
  bool get _guarded =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void didUpdateWidget(covariant DeskBackGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) _disarm();
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _disarm() {
    _resetTimer?.cancel();
    _resetTimer = null;
    _exitArmed = false;
  }

  void _arm() {
    _exitArmed = true;
    _resetTimer?.cancel();
    _resetTimer = Timer(_exitWindow, () {
      if (mounted) _exitArmed = false;
    });
  }

  void _onBack() {
    if (widget.onBackConsumed?.call() ?? false) {
      _disarm();
      return;
    }
    var target = widget.backTarget?.call(widget.location);
    if (target == null && widget.location != widget.homePath) {
      target = widget.homePath;
    }
    if (target != null && target != widget.location) {
      _disarm();
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go(target);
        return;
      }
    }
    if (_exitArmed) {
      _disarm();
      SystemNavigator.pop();
      return;
    }
    _arm();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        key: ValueKey('desk-back-exit-hint'),
        content: Text('Press back again to exit'),
        duration: _exitWindow,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_guarded) return widget.child;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _onBack();
      },
      child: widget.child,
    );
  }
}
