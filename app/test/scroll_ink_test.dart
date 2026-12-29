import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/rendering/ink_path.dart';
import 'package:rust_note/rendering/scroll_ink.dart';

class _Mark extends InkPath {
  _Mark(int id, {super.brush}) : super(id: id, rgb: 0x3364c2, opacity: .6) {
    // Overlap neighbors so the order and blending of translucent ink matter.
    add(Offset(20 + id % 12 * 14, 20 + id ~/ 12 * 11), 6);
    add(Offset(34 + id % 12 * 14, 27 + id ~/ 12 * 11), 9);
  }

  int draws = 0;

  @override
  void drawOn(Canvas canvas, Map<int, ui.Image> images, bool whiteInk) {
    draws++;
    super.drawOn(canvas, images, whiteInk);
  }
}

void main() {
  const size = Size(240, 320);
  Future<void> prepare(
    WidgetTester tester,
    ScrollInkCache cache,
    List<InkPath> marks, {
    bool white = false,
  }) async {
    cache.prepare(
      {marks: size},
      scrolling: false,
      whiteInk: {if (white) marks},
    );
    await tester.pump(const Duration(milliseconds: 160));
  }

  Future<List<int>> pixels(WidgetTester tester, ScrollInk ink) async =>
      (await tester.runAsync(
        () async => (await ink.image.toByteData())!.buffer.asUint8List(),
      ))!;

  testWidgets('appended ink reuses the page image with identical pixels', (
    tester,
  ) async {
    final cache = ScrollInkCache();
    addTearDown(cache.dispose);
    final marks = [for (var id = 0; id < 60; id++) _Mark(id)];
    var page = <InkPath>[...marks];
    await prepare(tester, cache, page);
    expect(marks.map((mark) => mark.draws), everyElement(1));

    for (var id = 60; id < 72; id++) {
      final mark = _Mark(id);
      marks.add(mark);
      page = [...page, mark];
      // A second stroke can land before the first one reaches the image.
      if (id.isEven) {
        cache.prepare({page: size}, scrolling: false);
        await tester.pump(const Duration(milliseconds: 50));
        expect(cache[page], isNull);
      } else {
        await prepare(tester, cache, page);
      }
    }
    expect(marks.map((mark) => mark.draws), everyElement(1));
    expect((cache[page]!.start, cache[page]!.end), (0, 72));

    final fresh = ScrollInkCache();
    addTearDown(fresh.dispose);
    await prepare(tester, fresh, page);
    expect(
      await pixels(tester, cache[page]!),
      await pixels(tester, fresh[page]!),
    );
  });

  testWidgets('edits, reordering and ink color rebuild the page image', (
    tester,
  ) async {
    final cache = ScrollInkCache();
    addTearDown(cache.dispose);
    final marks = [for (var id = 0; id < 60; id++) _Mark(id)];
    await prepare(tester, cache, [...marks]);

    var draws = 1;
    Future<void> rebuilds(List<InkPath> page, {bool white = false}) async {
      await prepare(tester, cache, page, white: white);
      expect(marks.last.draws, ++draws);
      expect(cache[page]!.end, page.length);
    }

    await rebuilds(marks.sublist(1));
    await rebuilds([...marks]);
    await rebuilds([_Mark(90, brush: InkBrush.highlighter), ...marks]);
    await rebuilds([...marks, _Mark(91)]);
    await rebuilds([...marks, _Mark(92)], white: true);
  });
}
