import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/editor_screen.dart';
import 'package:rust_note/features/editor/writing_canvas.dart';

void registerInkScrollBenchmark() {
  for (final count in [0, 400]) {
    testWidgets('scroll through $count strokes per page', (tester) async {
      final pages = [
        for (var id = 1; id <= 256; id++)
          PageSize(id: id, width: 768, height: 1024),
      ];
      final strokes = [
        for (var i = 0; i < count; i++)
          RenderedStroke(
            brush: InkBrush.pen,
            id: i + 1,
            rgb: 0x173876,
            opacity: 1,
            points: [
              for (var j = 0; j < 32; j++)
                RenderPoint(
                  x: 24 + i % 16 * 45 + j * 1.2,
                  y: 28 + i ~/ 16 * 40 + 9 * math.sin(j * .45 + i),
                  radius: 1.3,
                  breakBefore: false,
                ),
            ],
          ),
      ];
      PageSnapshot sheet(int id) => PageSnapshot(
        infiniteCanvas: false,
        paper: PagePaper.grid,
        canUndo: false,
        canRedo: false,
        notebookId: 'scroll',
        title: 'Scroll',
        pageId: id,
        width: 768,
        height: 1024,
        maxStrokeSamples: 16384,
        strokes: strokes,
      );
      final controller = EditorController(
        page: sheet(128),
        pages: pages,
        commitStroke: (_) => fail('unexpected stroke'),
        reopenPage: () async => sheet(128),
        loadPage: (id) async => sheet(id),
        loadSizes: () async => pages,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      final surface = find.byKey(writingSurfaceKey);
      final center = tester.getCenter(surface);
      final size = tester.getSize(surface);
      final step = 1040 * math.max(size.width / 768, size.height / 1024) / 24;
      await Future<void>.delayed(const Duration(seconds: 2));
      final frames = <ui.FrameTiming>[];
      final callback = frames.addAll;
      tester.binding.addTimingsCallback(callback);
      try {
        for (final direction in [1, -1]) {
          for (var i = 0; i < 144; i++) {
            await tester.sendEventToBinding(
              PointerScrollEvent(
                position: center,
                scrollDelta: Offset(0, direction * step),
              ),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(controller.pageNumber, direction == 1 ? 134 : 128);
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      } finally {
        tester.binding.removeTimingsCallback(callback);
      }
      expect(frames, isNotEmpty);
      int p95(Duration Function(ui.FrameTiming) get) {
        final samples = frames.map((f) => get(f).inMicroseconds).toList()
          ..sort();
        return samples[(samples.length * .95).ceil() - 1];
      }

      final over = frames
          .where(
            (f) =>
                math.max(
                  f.buildDuration.inMicroseconds,
                  f.rasterDuration.inMicroseconds,
                ) >
                16667,
          )
          .length;
      // ignore: avoid_print
      print(
        'RN243 strokes=$count frames=${frames.length} build_p95_us=${p95((f) => f.buildDuration)} raster_p95_us=${p95((f) => f.rasterDuration)} over_16ms=$over',
      );
    });
  }
}
