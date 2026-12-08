import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zentra_mobile/features/auth/legal_docs.dart';
import 'package:zentra_mobile/features/auth/legal_page.dart';

void main() {
  testWidgets('consent line keeps one sentence and links each document', (
    tester,
  ) async {
    var terms = 0;
    var privacy = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: LegalConsentLine(
                onTerms: () => terms++,
                onPrivacy: () => privacy++,
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('legal-terms')));
    await tester.tap(find.byKey(const Key('legal-privacy')));
    expect(terms, 1);
    expect(privacy, 1);
  });

  testWidgets('legal reader fits a narrow large-text layout', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: LegalPage(doc: legalTermsDoc),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('legal documents render their sections without markup', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: LegalPage(doc: legalPrivacyDoc)));
    await tester.pump();

    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Last updated 3 December 2026'), findsOneWidget);
    expect(find.text('1. About this policy'), findsOneWidget);
    expect(find.text('11. Contact'), findsOneWidget);
    expect(
      find.textContaining('**', findRichText: true),
      findsNothing,
      reason: 'bold markers are rendered as spans, never shown to readers',
    );
  });

  testWidgets('legal routes open the other document and fall back to login', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/legal/terms',
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, _) => const Scaffold(body: Text('Login desk')),
        ),
        GoRoute(
          path: '/legal/:kind',
          builder: (_, state) =>
              LegalPage(doc: legalDocFor(state.pathParameters['kind'])),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(find.text('Terms of Use'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('legal-open-other')));
    await tester.tap(find.byKey(const Key('legal-open-other')));
    await tester.pumpAndSettle();
    expect(find.text('Privacy Policy'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Terms of Use'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Back'));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Login desk'), findsOneWidget);
  });
}
