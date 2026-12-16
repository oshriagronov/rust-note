import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_settings.dart';

class _Library extends Fake implements NotebookLibrary {}

void main() {
  testWidgets(
    'Back discards a preview and a failed save keeps the whole draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final attempts = <LocalPreferences>[];
      final settings = LibrarySettings(
        initial: const LocalPreferences(
          appearance: AppearanceMode.light,
          view: NotebookView.grid,
          sortBy: NotebookSort.name,
          ascending: true,
          leftHanded: false,
          fingerDrawing: false,
          presets: [],
        ),
        library: _Library(),
        onChanged: (_) => fail('Unexpected workspace change'),
        warnDurability: () => fail('Unexpected durability warning'),
        save: (draft) async {
          attempts.add(draft);
          if (attempts.length == 1) throw StateError('Storage unavailable');
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => settings),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      Brightness preview() =>
          Theme.of(tester.element(find.text('Theme'))).brightness;

      await tap('Open');
      await tap('Dark');
      expect(preview(), Brightness.dark);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(attempts, isEmpty);
      await tap('Open');
      expect(preview(), Brightness.light);
      await tap('Dark');
      await tap('Note editor');
      await tap('Draw with finger');
      await tap('About');
      await tap('Save settings');
      expect(find.textContaining('Could not save settings'), findsOneWidget);
      await tap('Appearance');
      expect(preview(), Brightness.dark);
      await tap('Save settings');
      expect(find.text('Open'), findsOneWidget);
      expect(attempts, hasLength(2));
      expect(attempts.last, attempts.first);
      expect(attempts.last.fingerDrawing, isTrue);
      expect(attempts.last.appearance, AppearanceMode.dark);
    },
  );
}
