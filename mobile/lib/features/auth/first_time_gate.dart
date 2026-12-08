// First-time gate — decides Adviser vs Subject Teacher home.
// GET /api/teacher/overview?scope=critical -> {isAdviser, advisorySection}
// GET /api/teacher/schedule/teachers/me -> {teacherName, termGrant}
// Claim: POST .../teachers/claim {code}; Verify: POST .../verify-attendance {code}
// or adviser tap-through POST .../teachers/term-grant.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/connectivity.dart';
import '../../core/session.dart';
import '../../shared/models.dart';
import '../../shared/widgets.dart';
import '../../design/desk_backdrop.dart';
import '../../design/header_chrome.dart';
import '../../shared/user_messages.dart';
import 'auth_flow_ui.dart';
import 'workspace_skeleton.dart';

class FirstTimeGate extends ConsumerStatefulWidget {
  const FirstTimeGate({super.key});
  @override
  ConsumerState<FirstTimeGate> createState() => _GateState();
}

class _GateState extends ConsumerState<FirstTimeGate> {
  // Verified gate state per school year. It is a local fallback for a cold
  // start with no network; the JWT and every API call are still verified by
  // the server, and signing out clears the box that holds it.
  static const _snapshotPrefix = 'gateSnapshot.';

  Map<String, dynamic>? _me;
  Map<String, dynamic>? _snapshot;
  bool _offline = false;
  bool _busy = true;
  String? _error;
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final cached = _readSnapshot();
    // Racing the network against the offline check avoids a 15s transport
    // timeout on a cold offline start without adding a timer: whichever
    // answers first wins, and a failed network still falls back on error.
    try {
      final answer = await Future.any<_GateAnswer>([
        _fetchLive(),
        if (cached != null) _cachedAnswer(cached),
      ]);
      if (!mounted) return;
      final snapshot = answer.snapshot;
      if (snapshot != null) {
        _applySnapshot(snapshot);
        return;
      }
      final me = answer.me!;
      await _saveSnapshot(me, answer.overview!);
      if (!mounted) return;
      setState(() {
        _me = me;
        _snapshot = null;
        _offline = false;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      // A dropped connection (or a captive portal) keeps the previous gate
      // state; a real rejection (401/403) still surfaces as an error.
      if (cached != null && _networkFailure(e)) {
        _applySnapshot(cached);
        return;
      }
      final msg = userMessage(
        e,
        fallback: 'We couldn’t load your workspace. Please try again.',
      );
      setState(() {
        _busy = false;
        _error = msg;
      });
    }
  }

  Future<_GateAnswer> _fetchLive() async {
    final api = ref.read(apiClientProvider);
    final me =
        (await api.dio.get('/api/teacher/schedule/teachers/me')).data
            as Map<String, dynamic>;
    // Ensure overview (sets role) is ready before routing.
    final overview = await ref.read(overviewProvider.future);
    return _GateAnswer.live(me, overview);
  }

  /// Resolves to the stored answer only when the device reports no network.
  /// Online (or an unknown platform answer) completes with a future that never
  /// finishes, so the live request decides without a timer.
  Future<_GateAnswer> _cachedAnswer(Map<String, dynamic> cached) async {
    final online = await ref.read(connectivityCheckProvider)();
    if (online) return Completer<_GateAnswer>().future;
    return _GateAnswer.snapshot(cached);
  }

  bool _networkFailure(Object error) {
    if (error is DioException) return error.response == null;
    if (error is ApiException) return error.code == 'NETWORK';
    return false;
  }

  String _snapshotKey() {
    var user = 'anon';
    var year = 'current';
    try {
      // The account is part of the key so a hand-off to another teacher can
      // never reuse a previous snapshot in the same school year.
      if (Hive.isBoxOpen(AppConfig.portalBox)) {
        user =
            Hive.box(AppConfig.portalBox).get('userId')?.toString() ?? 'anon';
      }
      if (Hive.isBoxOpen(AppConfig.termScopeBox)) {
        year =
            Hive.box(AppConfig.termScopeBox).get('schoolYearId')?.toString() ??
            'current';
      }
    } catch (_) {
      // Fall through to the generic slot.
    }
    return '$_snapshotPrefix$user.$year';
  }

  Map<String, dynamic>? _readSnapshot() {
    try {
      if (!Hive.isBoxOpen(AppConfig.portalBox)) return null;
      final raw = Hive.box(AppConfig.portalBox).get(_snapshotKey());
      return raw is Map ? Map<String, dynamic>.from(raw) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSnapshot(Map me, Map overview) async {
    try {
      if (!Hive.isBoxOpen(AppConfig.portalBox)) return;
      final teacher = me['teacherName'];
      await Hive.box(AppConfig.portalBox).put(_snapshotKey(), {
        'linked': teacher is Map,
        'teacherName': teacher is Map ? teacher['name']?.toString() : null,
        'verified': me['termGrant'] is Map,
        'isAdviser': overview['isAdviser'] == true,
        'at': DateTime.now().toIso8601String(),
      });
    } catch (_) {
      // The live response already answered; a failed snapshot is harmless.
    }
  }

  /// Rebuilds the gate answer from the stored snapshot: linked + verified
  /// decides between the workspace and the verify screen.
  void _applySnapshot(Map<String, dynamic> snapshot) {
    final linked = snapshot['linked'] == true;
    final verified = snapshot['verified'] == true;
    setState(() {
      _snapshot = snapshot;
      _offline = true;
      _error = null;
      _busy = false;
      _me = {
        'teacherName': linked
            ? {'name': snapshot['teacherName']?.toString() ?? 'Teacher'}
            : null,
        'termGrant': verified ? const {'attendanceVerified': true} : null,
      };
    });
  }

  void _retry() {
    ref.invalidate(overviewProvider);
    _load();
  }

  Future<void> _verify() async {
    final api = ref.read(apiClientProvider);
    try {
      await api.dio.post(
        '/api/teacher/schedule/teachers/verify-attendance',
        data: {'code': _code.text.trim()},
      );
      await _load();
    } on DioException catch (e) {
      final msg = userMessage(
        e,
        fallback: 'We couldn’t verify your code. Check it and try again.',
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  Future<void> _adviserTapThrough() async {
    final api = ref.read(apiClientProvider);
    try {
      await api.dio.post('/api/teacher/schedule/teachers/term-grant', data: {});
      await _load();
    } on DioException catch (e) {
      final msg = userMessage(
        e,
        fallback: 'We couldn’t open your workspace. Please try again.',
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) return const WorkspaceSkeleton();
    if (_error != null) {
      return AuthFlowScaffold(
        centerContent: true,
        child: ErrorView(message: _error!, onRetry: _retry),
      );
    }
    if (_offline) return _offlineGate();
    final overview = ref.watch(overviewProvider);
    return overview.when(
      loading: () => const WorkspaceSkeleton(),
      error: (e, _) => AuthFlowScaffold(
        centerContent: true,
        child: ErrorView(message: e, onRetry: _retry),
      ),
      data: (data) {
        final isAdviser = data['isAdviser'] == true;
        final teacherName = _me?['teacherName'];
        final grant = _me?['termGrant'];
        if (teacherName == null) return _openWorkspace();
        if (grant == null) {
          return _verifyScreen(teacherName: teacherName, isAdviser: isAdviser);
        }
        // Both staff roles land on Overview only after verification succeeds.
        return _openWorkspace();
      },
    );
  }

  /// Offline answer from the stored snapshot. It must not wait on the network
  /// or on `overviewProvider`; a linked + verified teacher goes straight to
  /// the cached workspace, everyone else sees the verify screen.
  Widget _offlineGate() {
    final teacherName = _me?['teacherName'];
    if (teacherName == null || _me?['termGrant'] != null) {
      return _openWorkspace();
    }
    return _verifyScreen(
      teacherName: teacherName,
      isAdviser: _snapshot?['isAdviser'] == true,
      offline: true,
    );
  }

  Widget _openWorkspace() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go('/workspace/overview');
    });
    return const WorkspaceSkeleton();
  }

  Widget _verifyScreen({
    required dynamic teacherName,
    required bool isAdviser,
    bool offline = false,
  }) {
    return ZDeskBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: zDetailAppBar(
          context,
          title: const Text('Verify for this term'),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: ZCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Verify for this term',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Hi ${teacherName['name'] ?? ''} — verify access for this term to take attendance and encode grades.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (offline) ...[
                      const SizedBox(height: 8),
                      Text(
                        'You are offline. Connect to the internet to verify access for this term.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: _code,
                      decoration: const InputDecoration(
                        labelText: 'Attendance code',
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _verify,
                      child: const Text('Verify'),
                    ),
                    if (isAdviser) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _adviserTapThrough,
                        child: const Text('Continue as adviser (tap-through)'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Either the live gate answer or the stored one; exactly one side is set.
class _GateAnswer {
  _GateAnswer.live(this.me, this.overview) : snapshot = null;
  _GateAnswer.snapshot(this.snapshot) : me = null, overview = null;

  final Map<String, dynamic>? me;
  final Map<String, dynamic>? overview;
  final Map<String, dynamic>? snapshot;
}
