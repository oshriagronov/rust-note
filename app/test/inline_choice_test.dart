import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/inline_choice.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Inline choice wraps and mirrors at large scale in $brightness',
      (tester) async {
        var value = true;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                  child: SizedBox(
                    width: 300,
                    child: StatefulBuilder(
                      builder: (context, setState) => InlineChoice(
                        label: 'תצוגת ספרייה',
                        value: value,
                        options: const {true: 'רשת', false: 'רשימה'},
                        onChanged: (v) => setState(() => value = v),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final grid = find.text('רשת');
        final list = find.text('רשימה');
        expect(
          tester.getCenter(grid).dx,
          greaterThan(tester.getCenter(list).dx),
        );
        await tester.tap(list);
        await tester.pumpAndSettle();
        expect(value, isFalse);
        expect(
          tester.getSemantics(list).flagsCollection.isSelected,
          isNot(tester.getSemantics(grid).flagsCollection.isSelected),
        );
      },
    );
  }
}
