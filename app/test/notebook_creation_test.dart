import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/features/library/notebook_creation.dart';

void main() {
  testWidgets('creation actions follow the plus when the library resizes', (
    tester,
  ) async {
    NotebookType? selected;
    final height = ValueNotifier(400.0);
    addTearDown(height.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder(
            valueListenable: height,
            builder: (_, value, _) => SizedBox(
              width: 440,
              height: value,
              child: Scaffold(
                floatingActionButton: NotebookCreationButton(
                  onSelected: (type) => selected = type,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final add = find.byType(FloatingActionButton);
    expect(tester.getSize(add), const Size.square(64));
    await tester.tap(add);
    await tester.pumpAndSettle();
    final pages = find.widgetWithText(ElevatedButton, 'Create Note');
    final canvas = find.widgetWithText(ElevatedButton, 'Infinite canvas');
    for (final size in [400.0, 550.0]) {
      height.value = size;
      await tester.pumpAndSettle();
      final plus = tester.getRect(add);
      final note = tester.getRect(pages);
      final board = tester.getRect(canvas);
      expect(note.height, closeTo(58, 0.01));
      expect(board.height, closeTo(58, 0.01));
      expect(note.right, closeTo(plus.right, 0.01));
      expect(board.right, closeTo(plus.right, 0.01));
      expect(note.bottom, closeTo(plus.top - 10, 0.01));
      expect(board.bottom, closeTo(note.top - 10, 0.01));
    }
    await tester.tapAt(tester.getCenter(add));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(pages, findsNothing);
    for (final action in [pages, canvas]) {
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        selected,
        action == pages ? NotebookType.pages : NotebookType.canvas,
      );
    }
  });
}
