import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zentra_mobile/features/portal/portal_views.dart';
import 'package:zentra_mobile/features/student/module_submission.dart';
import 'package:zentra_mobile/features/student/student_portal_pages.dart';
import 'package:zentra_mobile/services/portal_service.dart';
import 'package:zentra_mobile/shared/models.dart';

PortalModules fixture() => PortalModules.fromJson({
  'counts': {'all': 16, 'pending': 16},
  'page': 1, 'totalPages': 2,
  'data': [{
    'id': 'module', 'kind': 'adm',
    'moduleName': 'A long module title that should wrap on a narrow phone',
    'moduleUrl': 'https://example.com/module',
    'status': 'pending',
  }],
});

PortalModules admFixture() => PortalModules.fromJson({
  'counts': {'all': 1, 'pending': 1},
  'data': [{
    'id': 'module', 'kind': 'adm',
    'moduleName': 'Week 1 · English — Context Clues',
    'moduleUrl': 'https://example.com/module',
    'status': 'pending',
  }],
  'subjects': [
    {'id': 'sub-1', 'name': 'English', 'code': 'ENG7', 'teacherName': 'Ms. Cruz'},
    {'id': 'sub-2', 'name': 'Mathematics', 'code': 'MATH7'},
  ],
});

void main() {
  test('modules payload keeps the term subjects', () {
    final data = admFixture();
    expect(data.subjects.length, 2);
    expect(data.subjects.first.name, 'English');
    expect(data.subjects.first.teacherName, 'Ms. Cruz');
    expect(data.subjects.last.teacherName, isNull);
  });

  testWidgets('ADM modules desk shows subjects before the posted modules', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        portalTermIdProvider.overrideWith((ref) => null),
        portalTermsResultProvider.overrideWith(
          (ref) async => const PortalTermsResult(terms: []),
        ),
        studentModulesProvider.overrideWith((ref, kind) async => admFixture()),
      ],
      child: const MaterialApp(home: StudentModulesPage(kind: 'adm')),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Subjects'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Ms. Cruz'), findsOneWidget);
    expect(find.text('Posted modules'), findsOneWidget);
    final subjectsY = tester.getTopLeft(find.text('Subjects')).dy;
    final modulesY = tester.getTopLeft(find.text('Posted modules')).dy;
    final moduleCardY = tester
        .getTopLeft(find.text('Week 1 · English — Context Clues'))
        .dy;
    expect(subjectsY, lessThan(modulesY));
    expect(modulesY, lessThan(moduleCardY));
    expect(tester.takeException(), isNull);
  });

  testWidgets('parent module view is read-only and fits a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(
      body: PortalModulesBody(data: fixture()),
    ))));
    expect(find.text('Open module'), findsOneWidget);
    expect(find.text('Submit answer'), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('student can open submission and must enter a valid answer link', (tester) async {
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(
      body: PortalModulesBody(data: fixture(), canSubmit: true),
    ))));
    await tester.tap(find.text('Submit answer'));
    await tester.pumpAndSettle();
    expect(find.byType(ModuleSubmissionSheet), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'invalid link');
    await tester.tap(find.widgetWithText(FilledButton, 'Submit answer'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid http or https link.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
