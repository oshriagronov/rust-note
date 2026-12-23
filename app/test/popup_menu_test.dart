import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/popup_menu.dart';

void main() {
  testWidgets('reduced motion opens the whole menu immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: PopupChoice<int>(
              value: 1,
              options: const {1: 'Small', 2: 'Large'},
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Small'));
    await tester.pump();
    final fade = find
        .ancestor(
          of: find.byType(PopupSurface),
          matching: find.byType(FadeTransition),
        )
        .first;
    expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
    await tester.tapAt(const Offset(750, 550));
    await tester.pumpAndSettle();
    expect(find.byType(PopupSurface), findsNothing);
  });
  testWidgets('choice menus show the current value and return the new choice', (
    tester,
  ) async {
    var selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(const ColorScheme.dark()),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => ListTile(
              title: const Text('Size'),
              trailing: PopupChoice<int>(
                value: selected,
                options: const {1: 'Small', 2: 'Large'},
                onChanged: (value) => update(() => selected = value),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Small'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    final panel = find.byType(PopupSurface);
    final openingBounds = tester.getRect(panel);
    final fade = find
        .ancestor(of: panel, matching: find.byType(FadeTransition))
        .first;
    final opacity = tester.widget<FadeTransition>(fade).opacity.value;
    expect(opacity, greaterThan(0));
    expect(opacity, lessThan(1));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel), openingBounds);
    final choices = tester.widgetList<CheckedPopupMenuItem<int>>(
      find.byType(CheckedPopupMenuItem<int>),
    );
    expect(choices.where((item) => item.checked).single.value, 1);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, 'Large'));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(find.text('Large'), findsOneWidget);
    expect(find.text('Small'), findsNothing);
  });
}
