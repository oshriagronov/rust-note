import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/popup_menu.dart';

void main() {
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
    await tester.pumpAndSettle();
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
