import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zentra_mobile/core/api_client.dart';
import 'package:zentra_mobile/features/auth/register_email_page.dart';

class _RecordingApi extends ApiClient {
  _RecordingApi() {
    dio.interceptors.clear();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 201,
              data: const {'id': 'new-user', 'status': 'pending'},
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

Future<_RecordingApi> _mount(WidgetTester tester, String role) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final api = _RecordingApi();
  addTearDown(api.dio.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp(home: RegisterEmailPage(role: role)),
    ),
  );
  await tester.pump();
  return api;
}

Future<void> _submit(WidgetTester tester) async {
  final button = find.byKey(const Key('register-email-submit'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('student email sign-up validates and submits LRN details', (
    tester,
  ) async {
    final api = await _mount(tester, 'student');
    await _submit(tester);
    expect(find.text('Enter your full name.'), findsOneWidget);
    expect(find.text('Enter your school email.'), findsOneWidget);
    expect(find.text('Enter your LRN.'), findsOneWidget);
    expect(api.requests, isEmpty);

    await tester.enterText(
      find.byKey(const Key('register-email-name')),
      'Maria Santos',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-address')),
      'maria@msat.edu',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-lrn')),
      '209123456789',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-password')),
      'secret-pass',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-confirm')),
      'secret-pass',
    );
    await _submit(tester);

    expect(api.requests, hasLength(1));
    expect(api.requests.single.path, '/api/auth/register/student');
    expect(api.requests.single.data, {
      'email': 'maria@msat.edu',
      'password': 'secret-pass',
      'fullName': 'Maria Santos',
      'role': 'student',
      'lrn': '209123456789',
    });
    expect(find.byKey(const Key('register-email-submitted')), findsOneWidget);
  });

  testWidgets('parent email sign-up keeps the request parent-only', (
    tester,
  ) async {
    final api = await _mount(tester, 'parent');
    expect(find.byKey(const Key('register-email-lrn')), findsNothing);

    await tester.enterText(
      find.byKey(const Key('register-email-name')),
      'Ana Reyes',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-address')),
      'ana@msat.edu',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-contact')),
      '09171234567',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-password')),
      'secret-pass',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-confirm')),
      'secret-pass',
    );
    await _submit(tester);

    expect(api.requests, hasLength(1));
    expect(api.requests.single.path, '/api/auth/register/parent');
    expect(api.requests.single.data, {
      'email': 'ana@msat.edu',
      'password': 'secret-pass',
      'fullName': 'Ana Reyes',
      'role': 'parent',
      'contactNumber': '09171234567',
    });
    expect(find.byKey(const Key('register-email-submitted')), findsOneWidget);
  });

  testWidgets('email sign-up rejects mismatched passwords', (tester) async {
    final api = await _mount(tester, 'parent');
    await tester.enterText(
      find.byKey(const Key('register-email-name')),
      'Ana Reyes',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-address')),
      'ana@msat.edu',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-password')),
      'secret-pass',
    );
    await tester.enterText(
      find.byKey(const Key('register-email-confirm')),
      'different-pass',
    );
    await _submit(tester);

    expect(find.text('The two passwords do not match.'), findsOneWidget);
    expect(api.requests, isEmpty);
  });
}
