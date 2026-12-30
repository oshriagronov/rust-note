import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/features/editor/selection_overlay.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('transparent counterclockwise selection, dark: $dark', (
      tester,
    ) async {
      final frame = SelectionFrame(const [
        Offset(20, 60),
        Offset(120, 60),
        Offset(120, 140),
        Offset(20, 140),
      ], const Size(160, 160));
      final key = GlobalKey();
      Future<void> show({bool reduce = false, bool inverted = false}) =>
          tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(disableAnimations: reduce),
                child: Theme(
                  data: dark ? ThemeData.dark() : ThemeData.light(),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 160,
                      child: RepaintBoundary(
                        key: key,
                        child: LassoOverlay(
                          trace: const [],
                          frame: frame,
                          rotateLabel: 'Rotate',
                          invertedCanvas: inverted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
      Future<List<int>> pixels() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final image = boundary.toImageSync();
        final bytes = await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        image.dispose();
        return bytes!.buffer.asUint8List();
      }

      await show();
      final rotate = find.byKey(const ValueKey(SelectionHandle.rotate));
      Color fill() =>
          (tester.widget<DecoratedBox>(rotate).decoration as BoxDecoration)
              .color!;
      Color arrow() =>
          tester.widget<Icon>(find.byIcon(AppIcons.rotateCw)).color!;
      expect(fill(), dark ? Colors.black : Colors.white);
      expect(arrow(), dark ? Colors.white : Colors.black);
      final before = await pixels();
      int alpha(List<int> bytes, int x, int y) => bytes[(y * 160 + x) * 4 + 3];
      expect(alpha(before, 70, 100), 0);
      expect(alpha(before, 43, 60), greaterThan(0));
      expect(alpha(before, 48, 60), 0);
      await tester.pump(const Duration(milliseconds: 120));
      final after = await pixels();
      // A leftward shift of three pixels moves the next dash into the gap.
      expect(alpha(after, 43, 60), 0);
      expect(alpha(after, 48, 60), greaterThan(0));
      expect(alpha(after, 45, 60), 0);
      await show(reduce: true);
      final still = await pixels();
      await tester.pump(const Duration(milliseconds: 200));
      expect(await pixels(), still);
      if (dark) {
        await show(inverted: true);
        expect(fill(), Colors.white);
        expect(arrow(), Colors.black);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
