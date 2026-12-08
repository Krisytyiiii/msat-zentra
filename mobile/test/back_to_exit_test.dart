import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zentra_mobile/design/adviser_navigation.dart';
import 'package:zentra_mobile/design/desk_back_guard.dart';
import 'package:zentra_mobile/design/theme.dart';

Widget _guarded(String location, Widget child) => DeskBackGuard(
  location: location,
  homePath: '/overview',
  backTarget: (current) => current == '/overview' ? null : '/overview',
  child: child,
);

Future<GoRouter> _mount(
  WidgetTester tester, {
  String initial = '/overview',
}) async {
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      GoRoute(
        path: '/overview',
        builder: (_, _) =>
            _guarded('/overview', const Scaffold(body: Text('Overview desk'))),
      ),
      GoRoute(
        path: '/classes',
        builder: (_, _) =>
            _guarded('/classes', const Scaffold(body: Text('Classes desk'))),
      ),
      GoRoute(
        path: '/score',
        builder: (_, _) => const Scaffold(body: Text('Score editor')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(theme: zLightTheme(), routerConfig: router),
  );
  await tester.pumpAndSettle();
  return router;
}

/// Captures the `SystemNavigator.pop` call the second back press makes.
List<String> _capturePlatformCalls(WidgetTester tester) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call.method);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('staff system back returns records to their parent desk', () {
    expect(staffBackTarget('/workspace/overview'), isNull);
    expect(staffBackTarget('/workspace/classes'), '/workspace/overview');
    expect(staffBackTarget('/workspace/gradebook'), '/workspace/overview');
    expect(staffBackTarget('/workspace/attendance'), '/workspace/overview');
    expect(staffBackTarget('/adviser/interventions'), '/workspace/overview');
    expect(staffBackTarget('/teacher/more'), '/workspace/overview');
    expect(
      staffBackTarget('/workspace/classes/math|7-rizal'),
      '/workspace/classes',
    );
    expect(
      staffBackTarget('/workspace/classes/math|7-rizal/list'),
      '/workspace/classes',
    );
    expect(
      staffBackTarget('/workspace/attendance/records/7-rizal|math'),
      '/workspace/attendance',
    );
  });

  test('coordinator system back returns to overview and ADM cases', () {
    expect(coordinatorBackTarget('/coordinator/overview'), isNull);
    expect(
      coordinatorBackTarget('/coordinator/referrals'),
      '/coordinator/overview',
    );
    expect(
      coordinatorBackTarget('/coordinator/settings'),
      '/coordinator/overview',
    );
    expect(
      coordinatorBackTarget('/coordinator/referrals/referral%3Aref-1/meeting'),
      '/coordinator/referrals',
    );
  });

  testWidgets('first back at the desk home warns instead of exiting', (
    tester,
  ) async {
    final calls = _capturePlatformCalls(tester);
    final router = await _mount(tester);

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('Press back again to exit'), findsOneWidget);
    expect(find.text('Overview desk'), findsOneWidget);
    expect(router.state.uri.path, '/overview');
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('a second back inside the window closes the app', (tester) async {
    final calls = _capturePlatformCalls(tester);
    await _mount(tester);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(calls, contains('SystemNavigator.pop'));
  });

  testWidgets('an expired exit window warns again', (tester) async {
    final calls = _capturePlatformCalls(tester);
    await _mount(tester);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('Press back again to exit'), findsOneWidget);
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('back on a secondary desk returns home without warning', (
    tester,
  ) async {
    final calls = _capturePlatformCalls(tester);
    final router = await _mount(tester, initial: '/classes');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(router.state.uri.path, '/overview');
    expect(find.text('Overview desk'), findsOneWidget);
    expect(find.text('Press back again to exit'), findsNothing);
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('a pushed detail still pops normally', (tester) async {
    final calls = _capturePlatformCalls(tester);
    final router = await _mount(tester);
    router.push('/score');
    await tester.pumpAndSettle();
    expect(find.text('Score editor'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Overview desk'), findsOneWidget);
    expect(find.text('Press back again to exit'), findsNothing);
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });
}
