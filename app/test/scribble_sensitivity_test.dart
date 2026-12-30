import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/scribble_sensitivity.dart';
import 'package:rust_note/features/editor/stroke_capture.dart';
import 'package:rust_note/features/library/editor_settings.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('sensitivity admits progressively less deliberate gestures', () {
    List<bool> matches(List<Offset> path) {
      final stroke = StrokeCapture(
        const PointerDownEvent(kind: PointerDeviceKind.stylus),
        pagePosition: path.first,
        pageSize: const Size(200, 200),
        maxSamples: 1000,
        tool: WritingTool.pen,
        line: StrokeLine.fixed,
        partialEraser: false,
      );
      for (final p in path.skip(1)) {
        stroke.add(
          PointerMoveEvent(kind: PointerDeviceKind.stylus, position: p),
          p,
        );
      }
      return [
        for (final level in ScribbleSensitivity.values)
          stroke.scribbleSweep(level) != null,
      ];
    }

    expect(
      matches(const [
        Offset(0, 16),
        Offset(10, 10),
        Offset(8, 6),
        Offset(3, 7),
        Offset(1, 13),
        Offset(5, 18),
        Offset(12, 17),
        Offset(19, 11),
      ]),
      [false, false, true],
    );
    expect(
      matches(const [
        Offset(0, 20),
        Offset(8, 0),
        Offset(16, 18),
        Offset(24, 2),
        Offset(32, 20),
        Offset(40, 5),
        Offset(48, 20),
      ]),
      [false, true, true],
    );
    expect(
      matches(const [
        Offset(0, 20),
        Offset(60, 22),
        Offset(0, 24),
        Offset(60, 26),
      ]),
      [true, true, true],
    );
    expect(
      matches(const [
        Offset(0, 20),
        Offset(20, 21),
        Offset(40, 20),
        Offset(60, 22),
      ]),
      [false, false, false],
    );
  });

  for (final he in [false, true]) {
    testWidgets('drag and restore sensitivity, Hebrew: $he', (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final locale = Locale(he ? 'he' : 'en');
      var defaults = defaultEditor;
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: SingleChildScrollView(
                child: StatefulBuilder(
                  builder: (_, update) => EditorSettings(
                    section: EditorSection.handwriting,
                    defaults: defaults,
                    fingerDrawing: false,
                    onFinger: (_) {},
                    onChanged: (next) => update(() => defaults = next),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      final slider = find.byType(Slider);
      final toggle = find.text(he ? 'מחיקה בקשקוש' : 'Scribble to erase');
      expect(tester.widget<Slider>(slider).value, 1);
      expect(tester.widget<Slider>(slider).divisions, 2);
      expect(tester.widget<Slider>(slider).onChanged, isNotNull);
      for (final index in [2, 0, 1, 2]) {
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        final rect = tester.getRect(slider);
        final direction = he ? -1 : 1;
        Offset stop(int i) =>
            rect.center +
            Offset((i - 1) * direction * (rect.width / 2 - 24), 0);
        final drag = await tester.startGesture(
          stop(tester.widget<Slider>(slider).value.round()),
        );
        final start = stop(tester.widget<Slider>(slider).value.round());
        for (var step = 1; step <= 8; step++) {
          await drag.moveTo(Offset.lerp(start, stop(index), step / 8)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await drag.up();
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).value, index.toDouble());
        expect(
          await ScribbleSensitivity.load(),
          ScribbleSensitivity.values[index],
        );
      }
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(slider, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      expect(tester.widget<Slider>(slider).value, 2);
    });
  }
}
