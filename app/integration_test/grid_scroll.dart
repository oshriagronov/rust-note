import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/bridge/local_notebook.dart';
import 'package:rust_note/features/editor/page_drafts.dart';
import 'package:rust_note/features/editor/page_browser.dart';
import 'package:rust_note/features/library/notebook_gallery.dart';
import 'package:rust_note/main.dart';
import 'package:rust_note/rendering/page_thumbnail.dart';

void registerGridScrollBenchmark() {
  testWidgets('measures notebook and page thumbnail scrolling', (tester) async {
    final root = await Directory.systemTemp.createTemp('rust_note_grid_');
    addTearDown(() => root.delete(recursive: true));
    await _seedGrid(root);

    await tester.pumpWidget(RustNoteApp(open: () => openLibraryIn(root.path)));
    final gallery = find.descendant(
      of: find.byType(NotebookGallery),
      matching: find.byType(CustomScrollView),
    );
    await _waitFor(tester, () => gallery.evaluate().length == 1);
    await _measure(tester, gallery, 'library');

    final first = find.text('00 Annotated scan');
    await tester.scrollUntilVisible(
      first,
      250,
      scrollable: _scrollable(gallery),
    );
    await tester.pumpAndSettle();
    await tester.tap(first);
    final grid = find.byType(GridView);
    final pages = find.byTooltip('Pages');
    await _waitFor(tester, () => pages.hitTestable().evaluate().isNotEmpty);
    await tester.tap(pages);
    await tester.pumpAndSettle();
    await _waitFor(tester, () => grid.evaluate().length == 1);
    await _measure(tester, grid, 'pages');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _seedGrid(Directory root) async {
  const columns = 3;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);
  final paint = Paint()..color = const Color(0xff64696d);
  final random = math.Random(223);
  for (var column = 0; column < columns; column++) {
    for (var line = 0; line < 72; line++) {
      final y = 84.0 + line * 22;
      var x = 85.0 + column * 350;
      for (var word = 0; word < 8; word++) {
        final width = 12.0 + random.nextInt(24);
        canvas.drawRect(Rect.fromLTWH(x, y, width, 5), paint);
        x += width + 5;
      }
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(1200, 1600);
  picture.dispose();
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  final staging = await Directory('${root.path}/staging').create();
  final scan = await File('${staging.path}/scan.png').writeAsBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );

  final library = await openLibraryIn(root.path);
  const count = 32;
  final imported = await library.importDocument(
    title: '00 Annotated scan',
    paths: [
      DocumentPageInput(
        path: scan.path,
        points: const PageDimensions(width: 768, height: 1024),
      ),
    ],
  );
  final session = imported.session;
  final pageId = (await session.loadSnapshot()).pageId;
  for (var stroke = 0; stroke < 175; stroke++) {
    await session.commitPageStroke(
      pageId: pageId,
      input: StrokeInput(
        width: 3.2,
        rgb: 0x1754b6,
        opacity: 1,
        brush: InkBrush.pen,
        line: StrokeLine.variable,
        samples: List.generate(
          48,
          (point) => PointerSample(
            x: 64 + (stroke ~/ 35) * 135 + point * 1.9,
            y: 55 + stroke % 35 * 26 + math.sin(point / 2.7) * 7,
            pressure: .4 + point % 12 * .035,
            timeMs: point * 8,
          ),
        ),
      ),
    );
  }
  session.dispose();

  // Seed identical covers for comparable work across newly visible cards.
  final backup = '${staging.path}/cover.rustnote';
  await library.exportBackup(id: imported.id, destination: backup);
  for (var index = 1; index < count; index++) {
    final copy = await library.restoreBackup(source: backup);
    await library.rename(
      id: copy.entry.id,
      title: '${index.toString().padLeft(2, '0')} Annotated scan',
    );
  }
  final editor = await library.openNotebook(id: imported.id);
  for (var index = 1; index < count; index++) {
    expect(
      await editor.managePage(pageId: pageId, action: PageAction.duplicate),
      isTrue,
    );
  }
  editor.dispose();
  library.dispose();
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed > const Duration(seconds: 30)) {
      fail('Timed out waiting for the grid or visible previews');
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Finder _scrollable(Finder grid) =>
    find.descendant(of: grid, matching: find.byType(Scrollable));

Future<void> _measure(WidgetTester tester, Finder grid, String name) async {
  final position = tester.state<ScrollableState>(_scrollable(grid)).position;
  // Count a page once, whether it shows a draft, a full thumbnail or both.
  final pictures = find.byWidgetPredicate(
    (widget) => widget is PageThumbnail || widget is PageDraftImage,
  );
  final thumbnails = name == 'pages'
      ? find.ancestor(of: pictures, matching: find.byType(PageTile))
      : find.descendant(of: grid, matching: pictures);
  int visibleThumbnails() {
    final viewport = tester.getRect(grid);
    return thumbnails.evaluate().where((element) {
      final box = element.renderObject as RenderBox;
      return viewport.contains(box.localToGlobal(box.size.center(Offset.zero)));
    }).length;
  }

  await _waitFor(tester, () => visibleThumbnails() > 0);
  final timings = <ui.FrameTiming>[];
  final callback = timings.addAll;
  // Flush the engine's batched reports before recording scroll frames.
  await tester.pumpAndSettle();
  final initial = visibleThumbnails();
  await Future<void>.delayed(const Duration(seconds: 1));
  tester.binding.addTimingsCallback(callback);
  final viewport = tester.getSize(grid).height;
  final readinessMs = <int>[];
  try {
    for (final direction in [-1, -1, 1, 1]) {
      final distance = viewport * .65 * direction;
      final before = position.pixels;
      final gesture = await tester.startGesture(
        tester.getRect(grid).center.translate(0, -distance / 2),
      );
      for (var step = 0; step < 22; step++) {
        await gesture.moveBy(Offset(0, distance / 22));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      expect((position.pixels - before).abs(), greaterThan(viewport * .1));
      final ready = Stopwatch()..start();
      await _waitFor(
        tester,
        () => visibleThumbnails() >= math.max(1, initial - 2),
      );
      readinessMs.add(ready.elapsedMilliseconds);
    }
    position.jumpTo(0);
    await tester.pumpAndSettle();
    await Future<void>.delayed(const Duration(seconds: 2));
  } finally {
    tester.binding.removeTimingsCallback(callback);
  }
  expect(timings, isNotEmpty);
  int p95(int Function(ui.FrameTiming) sample) {
    final sorted = timings.map(sample).toList()..sort();
    return sorted[(sorted.length * .95).ceil() - 1];
  }

  // Printed for before-and-after comparison on the same device and build mode.
  // ignore: avoid_print
  print(
    'RN_GRID_BENCH ${jsonEncode({'grid': name, 'frames': timings.length, 'build_p95_us': p95((frame) => frame.buildDuration.inMicroseconds), 'raster_p95_us': p95((frame) => frame.rasterDuration.inMicroseconds), 'span_p95_us': p95((frame) => frame.totalSpan.inMicroseconds), 'visible_thumbnail_wait_ms': readinessMs})}',
  );
}
