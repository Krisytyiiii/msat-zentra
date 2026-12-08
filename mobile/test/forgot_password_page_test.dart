import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zentra_mobile/core/api_client.dart';
import 'package:zentra_mobile/features/auth/forgot_password_page.dart';

class _ResetApi extends ApiClient {
  _ResetApi() {
    dio.interceptors.clear();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          final data = switch (request.path) {
            '/api/auth/password/forgot' => const {
              'email': 'name@msat.edu',
              'expiresInMinutes': 10,
            },
            '/api/auth/password/verify' => const {
              'email': 'name@msat.edu',
              'proofToken': 'proof-token',
            },
            _ => const {'ok': true},
          };
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: request.path.endsWith('/forgot') ? 202 : 200,
              data: data,
            ),
          );
        },
      ),
    );
  }

  final requests = <RequestOptions>[];

  @override
  Future<String?> accessToken() async => null;
}

Future<_ResetApi> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final api = _ResetApi();
  addTearDown(api.dio.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: const MaterialApp(home: ForgotPasswordPage()),
    ),
  );
  await tester.pump();
  return api;
}

void main() {
  testWidgets('email → code → new password completes the reset', (
    tester,
  ) async {
    final api = await _mount(tester);

    await tester.enterText(
      find.byKey(const Key('forgot-email')),
      'name@msat.edu',
    );
    await tester.tap(find.byKey(const Key('forgot-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('forgot-code')), findsOneWidget);
    expect(find.textContaining('6-digit code is on its way'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('forgot-code')), '123456');
    await tester.tap(find.byKey(const Key('forgot-verify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('forgot-password')), findsOneWidget);
    expect(find.byKey(const Key('forgot-confirm')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('forgot-password')),
      'new-secret',
    );
    await tester.enterText(
      find.byKey(const Key('forgot-confirm')),
      'new-secret',
    );
    await tester.ensureVisible(find.byKey(const Key('forgot-reset')));
    await tester.tap(find.byKey(const Key('forgot-reset')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('forgot-done')), findsOneWidget);
    expect(find.text('Password updated'), findsOneWidget);
    expect(api.requests.map((request) => request.path), [
      '/api/auth/password/forgot',
      '/api/auth/password/verify',
      '/api/auth/password/reset',
    ]);
    expect(api.requests.last.data, {
      'proofToken': 'proof-token',
      'password': 'new-secret',
    });
  });

  testWidgets('invalid email stays on the first step', (tester) async {
    final api = await _mount(tester);
    await tester.enterText(find.byKey(const Key('forgot-email')), 'invalid');
    await tester.tap(find.byKey(const Key('forgot-send')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.byKey(const Key('forgot-code')), findsNothing);
    expect(api.requests, isEmpty);
  });
}
