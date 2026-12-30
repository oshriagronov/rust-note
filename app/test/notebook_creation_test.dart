import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/features/library/notebook_creation.dart';

void main() {
  for (final (language, label) in [
    ('en', 'Add or import'),
    ('he', 'הוספה או ייבוא'),
  ]) {
    testWidgets('creation menu stays visible in $language after rotation', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final locale = Locale(language);
      await tester.binding.setSurfaceSize(const Size(600, 960));
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            floatingActionButtonLocation: language == 'he'
                ? FloatingActionButtonLocation.startFloat
                : FloatingActionButtonLocation.endFloat,
            floatingActionButton: NotebookCreationButton(onSelected: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
      for (final size in [const Size(600, 960), const Size(960, 600)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        final action = find.text(language == 'he' ? 'מחברת' : 'Notebook');
        expect(action, findsOneWidget);
        final bounds = tester.getRect(action);
        expect(bounds.intersect(Offset.zero & size), bounds);
      }
    });
  }

  testWidgets('creation actions follow the plus when the library resizes', (
    tester,
  ) async {
    CreationAction? selected;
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
    Finder row(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(PopupMenuItem<CreationAction>),
    );
    final pages = row('Notebook');
    final canvas = row('Canvas');
    final importFile = row('Import');
    for (final size in [400.0, 550.0]) {
      height.value = size;
      await tester.pumpAndSettle();
      final plus = tester.getRect(add);
      final note = tester.getRect(pages);
      final board = tester.getRect(canvas);
      final picker = tester.getRect(importFile);
      expect(picker.right, closeTo(plus.right, 0.01));
      expect(picker.bottom, closeTo(board.top, 0.01));
      expect(note.height, closeTo(52, 0.01));
      expect(board.height, closeTo(52, 0.01));
      expect(note.right, closeTo(plus.right, 0.01));
      expect(board.right, closeTo(plus.right, 0.01));
      expect(note.bottom, closeTo(plus.top - 19, 0.01));
      expect(board.bottom, closeTo(note.top, 0.01));
    }
    await tester.tapAt(tester.getCenter(add));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(pages, findsNothing);
    for (final (action, expected) in [
      (pages, CreationAction.pages),
      (canvas, CreationAction.canvas),
      (importFile, CreationAction.importFile),
    ]) {
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(selected, expected);
    }
  });
}
