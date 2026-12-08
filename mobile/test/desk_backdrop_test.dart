import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zentra_mobile/design/desk_backdrop.dart';

void main() {
  Widget mount({required Brightness brightness}) => MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: const Scaffold(body: ZDeskBackdrop(child: Text('Desk content'))),
  );

  testWidgets('paints a decoration layer behind its child', (tester) async {
    await tester.pumpWidget(mount(brightness: Brightness.light));

    expect(find.byKey(const ValueKey('desk-backdrop')), findsOneWidget);
    expect(find.text('Desk content'), findsOneWidget);
    expect(
      tester.widget(find.byKey(const ValueKey('desk-backdrop'))),
      isA<CustomPaint>(),
    );
  });

  testWidgets('renders in both desk appearances', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(mount(brightness: brightness));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('paints the staff toolbar wash in both appearances', (
    tester,
  ) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              flexibleSpace: ZHeaderBackdrop(dark: dark),
              title: const Text('Header'),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('desk-header-backdrop')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
