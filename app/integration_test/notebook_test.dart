import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show FrameTiming, PictureRecorder;

// ignore: implementation_imports
import 'package:flutter_office/src/drawingml/style.dart' show SolidFill;
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/model.dart' as ppt;
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/write.dart' show writePptx;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, StandardMethodCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    hide XFile;
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/local_notebook.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/inline_choice.dart';
import 'package:rust_note/features/editor/document_view.dart';
import 'package:rust_note/features/editor/editor_screen.dart';
import 'package:rust_note/features/editor/editor_toolbar.dart'
    show EditorPalette, EditorToolbar;
import 'package:rust_note/features/editor/laser.dart';
import 'package:rust_note/features/editor/page_browser.dart' show PageTile;
import 'package:rust_note/features/editor/selection_overlay.dart'
    show LassoOverlay;
import 'package:rust_note/features/editor/stroke_capture.dart'
    show HighlighterOpacity, WritingTool;
import 'package:rust_note/features/editor/writing_canvas.dart';
import 'package:rust_note/features/library/folder_badge.dart';
import 'package:rust_note/features/library/editor_settings.dart';
import 'package:rust_note/features/library/library_settings.dart';
import 'package:rust_note/features/library/library_sidebar.dart';
import 'package:rust_note/main.dart';
import 'package:rust_note/popup_menu.dart';
import 'package:rust_note/platform/document_import.dart';
import 'package:rust_note/rendering/ink_path.dart';

import '../test/editor_test.dart'
    show registerPaletteTests, registerTextSizeTests;
import '../test/thumbnail_grids_test.dart' show registerThumbnailGridTests;
import 'grid_scroll.dart';
import 'ink_scroll.dart';

const _legacyManifest =
    '{"format_version":1,"notebook_id":"first-notebook",'
    '"title":"Physics","page":{"id":1,"width":768.0,"height":1024.0,'
    '"background":"blank"}}';
const _legacyStroke =
    '{"id":1,"style":{"width":3.2,"rgb":2697282,"opacity":1.0,'
    '"brush":"pen"},"samples":[{"x":120.0,"y":250.0,"pressure":0.4,'
    '"time_ms":0,"tilt":0.25,"orientation":null}]}';
final _libraryLocation = find.byKey(const ValueKey('library-location'));
final _canvas = find.byKey(writingSurfaceKey);
final _editor = find.byType(EditorScreen);

class _FilePicker extends FileSelectorPlatform {
  File? selection;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => switch (selection) {
    final file? => XFile(file.path),
    null => null,
  };
}

class _PhotoPicker extends ImagePickerPlatform {
  XFile? selection;
  final sources = <ImageSource>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return selection;
  }
}

void _expectPageActions(WidgetTester tester, {required bool canvas}) {
  final rtl = Directionality.of(tester.element(_editor)) == TextDirection.rtl;
  Finder action(String english, String hebrew) =>
      find.byTooltip(rtl ? hebrew : english);
  final pages = action('Pages', 'עמודים');
  final add = action('Add page', 'הוספת עמוד');
  expect(action('Fit drawing', 'התאמת הציור למסך'), findsNothing);
  expect(pages, canvas ? findsNothing : findsOneWidget);
  expect(add, canvas ? findsNothing : findsOneWidget);

  final buttons = [
    action('Paper template', 'תבנית נייר'),
    if (!canvas) ...[pages, add],
    action('Undo', 'ביטול'),
    action('Redo', 'ביצוע חוזר'),
  ];
  final first = tester.getCenter(buttons.first);
  final spacing = tester.getCenter(buttons[1]).dy - first.dy;
  expect(spacing, greaterThan(0));
  for (final (index, button) in buttons.indexed) {
    expect(tester.getCenter(button), first + Offset(0, spacing * index));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    // Drive text entry without native keyboard animations moving dialog targets.
    binding.testTextInput.register();
    addTearDown(binding.testTextInput.unregister);
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(binding.platformDispatcher.clearLocalesTestValue);
  });

  if (const bool.fromEnvironment('RN_INK_BENCH')) {
    registerInkScrollBenchmark();
    return;
  }
  if (const bool.fromEnvironment('RN_GRID_BENCH')) {
    registerGridScrollBenchmark();
    return;
  }

  if (const bool.fromEnvironment('RN_DOCUMENT_BENCH')) {
    testWidgets('measures external document opening', (tester) async {
      const count = 12;
      final root = await _scratch();
      final library = await openLibraryIn(root.path);
      final source = await library.create(title: 'Source');
      final book = await library.openNotebook(id: source.entry.id);
      for (int i = 1; i < count; i++) {
        await book.addPage();
      }
      await book.setPaper(pageId: 1, paper: PagePaper.grid);
      final pdf = await book.exportPdf();
      book.dispose();
      library.dispose();
      final deck = writePptx(
        ppt.Presentation(
          slides: [
            for (int i = 0; i < count; i++)
              ppt.Slide(
                id: ppt.SlideId(256 + i),
                background: ppt.FillBackground(
                  SolidFill(ppt.ColorRef.rgb(ppt.Rgba(i * 18, 80, 120))),
                ),
              ),
          ],
        ),
      );
      const channel = MethodChannel('org.rustnote/inbox');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? pending;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final name = pending;
        pending = null;
        if (name == null) return null;
        final file = await File('${call.arguments}/$name')
            .writeAsBytes(name.endsWith('pdf') ? pdf : deck);
        return {'path': file.path, 'name': name};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (int run = 0; run < 3; run++) {
        for (final ext in ['pdf', 'pptx']) {
          await _launch(tester, _app(await _scratch()));
          pending = 'sample.$ext';
          final timer = Stopwatch()..start();
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('available'),
            ),
            (_) {},
          );
          await _waitUntil(
            tester,
            () => _editor.evaluate().isNotEmpty,
            attempts: 3000,
          );
          timer.stop();
          final editor = tester.widget<EditorScreen>(_editor).controller;
          expect(editor.pageCount, count);
          expect(editor.committed.value, hasLength(1));
          debugPrint('RN211_OPEN $ext $count ${timer.elapsedMilliseconds} ms');
          await tester.pumpAndSettle();
          await _returnToLibrary(tester);
          await _unmount(tester);
        }
      }
    });
    return;
  }

  testWidgets('keeps dense-page stroke bursts in order across reopen', (
    tester,
  ) async {
    const seedCount = 200;
    const sampleCount = 64;
    const warmupCount = 20;
    const burstCount = 3;
    const strokesPerBurst = 8;
    const title = 'Dense notebook baseline';
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final book = await library.create(title: title);
    final session = await library.openNotebook(id: book.entry.id);
    final commitTimes = <int>[];
    for (var stroke = 0; stroke < seedCount; stroke++) {
      final input = StrokeInput(
        width: 3.2,
        rgb: 0x292842,
        opacity: 1,
        brush: InkBrush.pen,
        line: StrokeLine.variable,
        samples: List.generate(
          sampleCount,
          (index) => PointerSample(
            x: 28 + (stroke ~/ 25) * 88 + index * 1.1,
            y: 36 + (stroke % 25) * 19 + ((index % 10) - 5).abs() * 1.2,
            pressure: 0.3 + (index % 16) * 0.04,
            timeMs: index * 8,
          ),
        ),
      );
      final timer = Stopwatch()..start();
      final update = await session.commitPageStroke(pageId: 1, input: input);
      timer.stop();
      if (stroke >= warmupCount) commitTimes.add(timer.elapsedMicroseconds);
      expect(update.stroke.id, stroke + 1);
      expect(update.durable, isTrue);
    }
    final pageGrid = await session.previewPage(pageId: 1);
    final cover = await library.thumbnail(id: book.entry.id);
    final expectedIds = List.generate(seedCount, (i) => i + 1);
    for (final marks in [pageGrid.strokes, cover.strokes]) {
      expect(marks.map((mark) => mark.id), expectedIds);
      expect(
        marks.last.points,
        (await session.loadPage(pageId: 1)).strokes.last.points,
      );
    }
    session.dispose();
    library.dispose();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.padding = const FakeViewPadding();
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text(title));
    await _waitFor(tester, _canvas);
    final controller = tester.widget<EditorScreen>(_editor).controller;
    expect(controller.committed.value, hasLength(seedCount));
    if (const bool.fromEnvironment('RN_ERASER_BENCH')) {
      controller.selectTool(WritingTool.eraser);
      for (final partial in [false, true]) {
        controller.selectEraserMode(partial: partial);
        await tester.pumpAndSettle();
        final samples = <int>[];
        final frames = <FrameTiming>[];
        final callback = frames.addAll;
        await Future<void>.delayed(const Duration(seconds: 2));
        binding.addTimingsCallback(callback);
        try {
          for (var column = 0; column < 3; column++) {
            final x = 60.0 + 88 * column;
            final timer = Stopwatch()..start();
            expect(
              controller.start(
                const PointerDownEvent(
                  pointer: 99,
                  kind: PointerDeviceKind.stylus,
                ),
                Offset(x, 36),
              ),
              isTrue,
            );
            samples.add(timer.elapsedMicroseconds);
            await tester.pump();
            for (var i = 1; i <= 114; i++) {
              timer.reset();
              controller.move(
                const PointerMoveEvent(
                  pointer: 99,
                  kind: PointerDeviceKind.stylus,
                ),
                Offset(x, 36.0 + 4 * i),
              );
              samples.add(timer.elapsedMicroseconds);
              await tester.pump();
            }
            controller.cancel(99);
            await tester.pumpAndSettle();
          }
          await Future<void>.delayed(const Duration(seconds: 2));
        } finally {
          binding.removeTimingsCallback(callback);
        }
        debugPrint(
          'RN212_ERASE ${jsonEncode({'partial': partial, 'samples': samples.length, 'input_p95_us': _p95(samples), 'max_us': samples.reduce(math.max), 'over_8ms': samples.where((t) => t > 8333).length, 'frames': frames.length, 'build_p95_us': _p95(frames.map((f) => f.buildDuration.inMicroseconds)), 'raster_p95_us': _p95(frames.map((f) => f.rasterDuration.inMicroseconds))})}',
        );
      }
      await _returnToLibrary(tester);
      await _unmount(tester);
      return;
    }
    final anchor = tester.getCenter(_canvas);

    // Flutter can deliver frame timings in one-second batches.
    await Future<void>.delayed(const Duration(seconds: 2));
    final frames = <FrameTiming>[];
    final recordFrames = frames.addAll;
    binding.addTimingsCallback(recordFrames);
    try {
      for (var burst = 0; burst < burstCount; burst++) {
        for (var stroke = 0; stroke < strokesPerBurst; stroke++) {
          final pen = await tester.startGesture(
            anchor + Offset(-90 + burst * 86, -85 + stroke * 20),
            kind: PointerDeviceKind.stylus,
          );
          for (var move = 0; move < 4; move++) {
            await pen.moveBy(Offset(16, move.isEven ? 3 : -3));
            await tester.pump();
          }
          await pen.up();
        }
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.saveError, isNull);
        expect(
          controller.committed.value,
          hasLength(seedCount + (burst + 1) * strokesPerBurst),
        );
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    } finally {
      binding.removeTimingsCallback(recordFrames);
    }

    final rss = ProcessInfo.currentRss;
    final strokeIds = controller.committed.value.map((ink) => ink.id).toList();
    expect(
      strokeIds,
      List.generate(seedCount + burstCount * strokesPerBurst, (i) => i + 1),
    );
    final lastInkBounds = controller.committed.value.last.path.getBounds();
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text(title));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.committed.value.map((ink) => ink.id), strokeIds);
    expect(reopened.committed.value.last.path.getBounds(), lastInkBounds);
    await _returnToLibrary(tester);
    await _unmount(tester);

    final baseline = {
      'frames': frames.length,
      'build_p95_us': _p95(
        frames.map((frame) => frame.buildDuration.inMicroseconds),
      ),
      'raster_p95_us': _p95(
        frames.map((frame) => frame.rasterDuration.inMicroseconds),
      ),
      'commit_samples': commitTimes.length,
      'commit_p95_us': _p95(commitTimes),
      'process_rss_bytes': rss,
    };
    debugPrint('RN102_BASELINE ${jsonEncode(baseline)}');
  });

  if (const bool.fromEnvironment('RN_ERASER_BENCH')) return;

  registerThumbnailGridTests();
  registerPaletteTests();
  registerTextSizeTests();

  testWidgets('RN-256 saves the top toolbar for pages and canvases', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.padding = const FakeViewPadding();
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Toolbar pages');
    await library.createCanvas(title: 'Toolbar canvas');
    library.dispose();
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text('Settings'));
    await _tap(tester, find.text('Backup and restore'));
    expect(find.text('Restore library'), findsOneWidget);
    await _tap(tester, find.text('Appearance'));
    await _tap(tester, find.text('Top'));
    await _tap(tester, find.byType(BackButton));
    await _restart(tester, app);

    for (final canvas in [false, true]) {
      await _tap(
        tester,
        find.text(canvas ? 'Toolbar canvas' : 'Toolbar pages'),
      );
      await _waitFor(tester, _canvas);
      for (final rtl in [false, true]) {
        binding.platformDispatcher.localesTestValue = [
          Locale(rtl ? 'he' : 'en'),
        ];
        tester.view.physicalSize = rtl
            ? const Size(800, 1200)
            : const Size(1200, 800);
        await tester.pumpAndSettle();
        final paper = find.byTooltip(rtl ? 'תבנית נייר' : 'Paper template');
        final share = find.byTooltip(rtl ? 'שיתוף' : 'Share');
        final pen = find.byTooltip(rtl ? 'עט' : 'Pen');
        Rect palette(Finder control) => tester.getRect(
          find.ancestor(of: control, matching: find.byType(EditorPalette)),
        );
        final writing = palette(pen);
        final actions = palette(paper);
        expect(writing.size, const Size(432, 48));
        expect(actions.size, Size(canvas ? 192 : 288, 48));
        expect(writing.top, actions.top);
        expect(writing.overlaps(actions), isFalse);
        expect(pen.hitTestable(), findsOneWidget);
        if (!rtl) {
          final editor = tester.widget<EditorScreen>(_editor).controller;
          final surface = tester.getRect(_canvas);
          final top = writing.bottom + 10;
          final point = Offset(surface.center.dx, top + 4);
          await tester.dragFrom(
            point,
            const Offset(60, 0),
            kind: PointerDeviceKind.stylus,
          );
          await _waitUntil(tester, () => editor.committed.value.isNotEmpty);
          await _waitUntil(tester, () => editor.canReopen);
          final ink = editor.committed.value.single.bounds;
          if (canvas) {
            expect(
              ink.center.dy,
              closeTo(16384 + point.dy - (top + surface.bottom) / 2, .1),
            );
          } else {
            expect(
              ink.center.dy,
              closeTo(4 * editor.pageSizeAt(0).width / surface.width, .1),
            );
          }
        }
        final start = tester.getCenter(paper);
        final end = tester.getCenter(share);
        expect(start.dy, end.dy);
        expect(start.dx > end.dx, rtl);
        expect(share.hitTestable(), findsOneWidget);
        expect(
          find.byTooltip(rtl ? 'עמודים' : 'Pages'),
          canvas ? findsNothing : findsOneWidget,
        );
        expect(
          find.byTooltip(rtl ? 'הוספת עמוד' : 'Add page'),
          canvas ? findsNothing : findsOneWidget,
        );
      }
      binding.platformDispatcher.localesTestValue = const [Locale('en')];
      await tester.pumpAndSettle();
      if (!canvas) {
        await _tap(tester, find.byTooltip('Add page'));
        await _waitFor(tester, find.text('1 of 2'));
        await _tap(tester, find.byTooltip('Pages'));
        await _tap(tester, find.bySemanticsLabel('Open page 2'));
        await _waitFor(tester, find.text('2 of 2'));
      }
      await _tap(tester, find.byTooltip('Share'));
      await _tap(tester, find.text('Cancel'));
      await _returnToLibrary(tester);
    }
    await _unmount(tester);
  });

  for (final (mode, action, draw, rtl) in [
    (0, 0, false, false),
    (1, 1, true, false),
    (2, 2, false, true),
    (3, 3, true, true),
    (3, 4, false, false),
  ]) {
    testWidgets('RN-246 history $mode stylus $action fingers $draw RTL $rtl', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = draw
          ? const Size(1200, 800)
          : const Size(800, 1200);
      tester.view.padding = const FakeViewPadding();
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      if (rtl) {
        binding.platformDispatcher.localesTestValue = const [Locale('he')];
      }
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      const title = 'Gesture notebook';
      await library.create(title: title);
      final defaults = defaultEditor.copyWith(
        historyGesture: mode,
        stylusAction: action,
        focusTap: action != 4,
      );
      await library.setPreferences(
        preferences: (await library.workspace()).preferences.withChanges(
          editor: defaults,
          fingerDrawing: draw,
        ),
      );
      library.dispose();
      await _launch(tester, _app(scratch));
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final editor = tester.widget<EditorScreen>(_editor).controller;
      // The bridge decodes fresh typed lists, whose equality compares identity.
      final restored = editor.editorDefaults!;
      expect(restored.paperColors, orderedEquals(defaults.paperColors));
      expect(restored.fontColors, orderedEquals(defaults.fontColors));
      expect(
        restored.copyWith(
          paperColors: defaults.paperColors,
          fontColors: defaults.fontColors,
        ),
        defaults,
      );
      expect(editor.fingerDrawing, draw);
      final center = tester.getCenter(_canvas);
      Future<void> chord(
        int count, {
        double dx = 0,
        bool cancel = false,
      }) async {
        final fingers = [
          for (var i = 0; i < count; i++)
            await tester.startGesture(center + Offset(50.0 * i - 75, 0)),
        ];
        if (dx != 0) {
          for (final finger in fingers) {
            await finger.moveBy(Offset(dx, 0));
          }
        }
        if (cancel) await fingers.removeLast().cancel();
        for (final finger in fingers) {
          await finger.up();
        }
        await tester.pump();
        await _waitUntil(tester, () => editor.canReopen);
      }

      await tester.dragFrom(center, const Offset(65, 0));
      await _waitUntil(tester, () => editor.canReopen);
      expect(editor.committed.value, hasLength(draw ? 1 : 0));
      if (!draw) {
        await tester.dragFrom(
          center,
          const Offset(65, 0),
          kind: PointerDeviceKind.stylus,
        );
        await _waitUntil(tester, () => editor.canReopen);
      }

      final canvas = tester.state<WritingCanvasState>(
        find.byType(WritingCanvas),
      );
      final before = canvas.photoPlacement!.center;
      final left = await tester.startGesture(center - const Offset(60, 0));
      final right = await tester.startGesture(center + const Offset(60, 0));
      await right.moveBy(const Offset(160, 0));
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(canvas.photoPlacement!.center, isNot(before));
      expect(editor.committed.value, hasLength(1));

      await chord(2, cancel: true);
      expect(editor.committed.value, hasLength(1));
      if (mode == 1) {
        await chord(2);
        expect(editor.committed.value, hasLength(1));
      }
      await chord(mode == 2 ? 3 : 2, dx: mode == 2 ? -80 : 0);
      expect(editor.committed.value, hasLength(mode == 3 ? 1 : 0));
      if (mode == 1) await chord(3);
      await chord(3, dx: mode == 2 ? 80 : 0);
      expect(editor.committed.value, hasLength(1));
      final exit = find.byTooltip(rtl ? 'יציאה ממצב ריכוז' : 'Exit focus mode');
      await chord(4);
      expect(exit, action == 4 ? findsNothing : findsOneWidget);
      await chord(4);
      expect(exit, findsNothing);

      Future<void> send(String name, [bool? pressed]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'org.rustnote/stylus',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(name, pressed),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      editor.selectTool(WritingTool.pencil);
      final button = Platform.isAndroid ? 'barrel' : 'squeeze';
      // The first barrel press may arrive after tip down. Repeated reports
      // must not trigger a second action or leave an ink dot.
      final contact = Platform.isAndroid && action != 0 && action != 4
          ? await tester.startGesture(center, kind: PointerDeviceKind.stylus)
          : null;
      await send(button, true);
      await send(button, true);
      await contact?.up();
      await tester.pumpAndSettle();
      expect(editor.tool, switch (action) {
        0 => WritingTool.eraser,
        1 => WritingTool.pen,
        _ => WritingTool.pencil,
      });
      await send(button, false);
      expect(editor.tool, action == 1 ? WritingTool.pen : WritingTool.pencil);
      await _waitUntil(tester, () => editor.canReopen);
      expect(editor.committed.value, hasLength(action == 2 ? 0 : 1));
      final options = find.byTooltip(rtl ? 'דק' : 'Fine width');
      expect(options, action == 3 ? findsOneWidget : findsNothing);
      if (action == 3) {
        await send(button, true);
        await send(button, true);
        await send(button, false);
        expect(options, findsNothing);
        await send('toggleEraser');
        expect(options, findsOneWidget);
        await send('toggleEraser');
        expect(options, findsNothing);
      }
      if (action == 1 || action == 4) {
        await send('toggleEraser');
        expect(editor.tool, WritingTool.pencil);
      }
      if (Platform.isAndroid) {
        if (action == 2) {
          await editor.editHistory(PageEdit.redo);
          expect(editor.committed.value, hasLength(1));
        }
        final count = editor.committed.value.length;
        Future<void> hover(int buttons) => tester.sendEventToBinding(
          PointerHoverEvent(
            kind: PointerDeviceKind.stylus,
            position: center,
            buttons: buttons,
          ),
        );
        await hover(kPrimaryStylusButton);
        await hover(kPrimaryStylusButton);
        await tester.pumpAndSettle();
        expect(editor.tool, switch (action) {
          0 => WritingTool.eraser,
          1 => WritingTool.pen,
          _ => WritingTool.pencil,
        });
        expect(options, action == 3 ? findsOneWidget : findsNothing);
        await hover(0);
        await _waitUntil(tester, () => editor.canReopen);
        expect(
          editor.committed.value,
          hasLength(action == 2 ? count - 1 : count),
        );
        expect(editor.tool, action == 1 ? WritingTool.pen : WritingTool.pencil);
      }
      await _unmount(tester);
    });
  }

  testWidgets('portable ink survives a failed import, editing and reopening', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    addTearDown(library.dispose);
    final source = await library.create(title: 'Portable מחברת');
    final session = await library.openNotebook(id: source.entry.id);
    const stroke = StrokeInput(
      width: 4,
      rgb: 0x3364c2,
      opacity: 1,
      brush: InkBrush.fountain,
      line: StrokeLine.fixed,
      samples: [
        PointerSample(x: 80, y: 90, pressure: .8, timeMs: 0),
        PointerSample(x: 140, y: 100, pressure: 1, timeMs: 10),
      ],
    );
    await session.addPage();
    await session.commitPageStroke(pageId: 2, input: stroke);
    await session.setPaper(pageId: 2, paper: PagePaper.grid);
    final expected = await session.loadPage(pageId: 2);
    session.dispose();
    final file = File('${scratch.path}/transfer.rustnote');
    await library.createFolder(name: 'לימודים', emoji: '⭐');
    final root = (await library.workspace()).folders.single;
    await library.createFolder(
      name: 'Notes',
      parentId: root.id,
      color: 0x3364c2,
    );
    final child = (await library.workspace()).folders.singleWhere(
      (f) => f.parentId == root.id,
    );
    await library.moveNotebook(id: source.entry.id, folderId: child.id);
    final canvas = await library.createCanvas(
      title: 'Canvas',
      folderId: root.id,
    );
    final drawing = await library.openNotebook(id: canvas.entry.id);
    await drawing.commitPageStroke(pageId: 1, input: stroke);
    drawing.dispose();
    final pdf = File('${scratch.path}/pdf.zip');
    await library.exportLibrary(destination: pdf.path, pdf: true);
    expect(latin1.decode(await pdf.readAsBytes()), contains('Canvas.pdf'));
    await library.exportLibrary(destination: file.path, pdf: false);
    // Only this synthetic fixture is printed. A second runner can import
    // those exact bytes without sharing a filesystem or a network service.
    final encoded = base64Encode(await file.readAsBytes());
    debugPrint('RN204_FIXTURE $encoded');
    const foreign = String.fromEnvironment('RN204_FIXTURE');
    final bytes = base64Decode(foreign.isEmpty ? encoded : foreign);
    final incoming = File('${scratch.path}/incoming.rustnote');
    await incoming.writeAsBytes(bytes.sublist(0, bytes.length - 4));
    await expectLater(
      library.restoreLibrary(source: incoming.path),
      throwsA(anything),
    );
    expect(await library.list(), hasLength(2));
    expect((await library.workspace()).folders, hasLength(2));
    await incoming.writeAsBytes(bytes);
    expect(await library.restoreLibrary(source: incoming.path), isTrue);
    final state = await library.workspace();
    expect(state.notebooks, hasLength(4));
    final newRoot = state.folders.singleWhere(
      (f) => f.parentId == null && f.id != root.id,
    );
    expect(newRoot.name, root.name);
    expect(newRoot.emoji, root.emoji);
    final newChild = state.folders.singleWhere((f) => f.parentId == newRoot.id);
    expect(newChild.color, child.color);
    expect(newChild.name, child.name);
    final newCanvas = state.notebooks.singleWhere(
      (b) => b.folderId == newRoot.id,
    );
    expect(newCanvas.infiniteCanvas, isTrue);
    final sketch = await library.openNotebook(id: newCanvas.id);
    expect(
      (await sketch.loadPage(pageId: 1)).strokes.single.brush,
      InkBrush.fountain,
    );
    sketch.dispose();
    final copy = state.notebooks.singleWhere((b) => b.folderId == newChild.id);
    expect(copy.title, source.entry.title);
    final restored = await library.openNotebook(id: copy.id);
    final page = await restored.loadPage(pageId: 2);
    expect(page.paper, PagePaper.grid);
    expect(page.strokes.single.brush, InkBrush.fountain);
    expect(
      page.strokes.single.points,
      orderedEquals(expected.strokes.single.points),
    );
    await restored.editHistory(pageId: 2, command: PageEdit.undo);
    expect((await restored.loadPage(pageId: 2)).paper, PagePaper.blank);
    await restored.editHistory(pageId: 2, command: PageEdit.redo);
    await restored.commitPageStroke(pageId: 1, input: stroke);
    restored.dispose();

    final reopened = await library.openNotebook(id: copy.id);
    expect((await reopened.loadSnapshot()).strokes.single.id, 1);
    expect((await reopened.loadPage(pageId: 2)).paper, PagePaper.grid);
    reopened.dispose();
    final original = await library.openNotebook(id: source.entry.id);
    expect((await original.loadSnapshot()).strokes, isEmpty);
    original.dispose();
    expect(await incoming.readAsBytes(), orderedEquals(bytes));
    debugPrint('RN204_RESTORED ${foreign.isEmpty ? "local" : "transferred"}');
  });

  testWidgets(
    'shares an editable .note and imports it beside a damaged original',
    (tester) async {
      final scratch = await _scratch();
      final app = _app(scratch);
      final library = await openLibraryIn(scratch.path);
      final original = await library.create(title: 'Field notes');
      final notebook = await library.openNotebook(id: original.entry.id);
      await notebook.commitPageStroke(
        pageId: 1,
        input: const StrokeInput(
          width: 4,
          rgb: 0x3364c2,
          opacity: 1,
          brush: InkBrush.pen,
          line: StrokeLine.fixed,
          samples: [
            PointerSample(x: 80, y: 90, pressure: .8, timeMs: 0),
            PointerSample(x: 140, y: 100, pressure: 1, timeMs: 10),
          ],
        ),
      );
      final second = await notebook.addPage();
      expect(second.page.pageId, 2);
      await notebook.setPaper(pageId: 1, paper: PagePaper.grid);
      notebook.dispose();
      library.dispose();

      final selector = FileSelectorPlatform.instance;
      final picker = _FilePicker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = selector);
      const channel = MethodChannel('org.rustnote/file_share');
      String? exportMethod;
      File? backup;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        exportMethod = call.method;
        final staged = File(call.arguments['path'] as String);
        backup = await staged.copy(
          '${scratch.path}/${staged.uri.pathSegments.last}',
        );
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await _launch(tester, app);
      await _tap(tester, find.text('Field notes'));
      await _waitFor(tester, _canvas);
      final editor = tester.widget<EditorScreen>(_editor).controller;
      final pdf = await editor.exportPdf!(editor.page.id);
      final history = (editor.canUndo, editor.canRedo);
      await _tap(tester, find.byTooltip('Laser pointer'));
      expect(find.text('No Tail'), findsNothing);
      await _tap(tester, find.byTooltip('Laser pointer'));
      await _tap(tester, find.byTooltip('Blue'));
      await _tap(tester, find.widgetWithText(ChoiceChip, 'No Tail'));
      expect(editor.laserTail, isFalse);
      await tester.dragFrom(
        tester.getCenter(_canvas),
        const Offset(45, 20),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pumpAndSettle();
      expect(find.text('No Tail'), findsNothing);
      await _tap(tester, find.byTooltip('Laser pointer'));
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Tail'));
      expect(editor.laserTail, isTrue);
      await _tap(tester, find.byTooltip('Red'));
      final laserLayer = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is LaserPainter,
      );
      // Check the marks as each gesture ends. The editor widget test uses a
      // controlled clock to check the two-second lifetime and timer reset.
      await tester.dragFrom(
        tester.getCenter(_canvas),
        const Offset(65, 30),
        kind: PointerDeviceKind.stylus,
      );
      expect(
        laserLayer,
        paints
          ..path(hasMaskFilter: true)
          ..path(hasMaskFilter: false),
      );
      await tester.dragFrom(
        tester.getCenter(_canvas),
        const Offset(-65, 30),
        kind: PointerDeviceKind.stylus,
      );
      expect(
        laserLayer,
        paints
          ..path(hasMaskFilter: true)
          ..path(hasMaskFilter: false)
          ..path(hasMaskFilter: true)
          ..path(hasMaskFilter: false),
      );
      await tester.pumpAndSettle();
      expect(laserLayer, isNot(paints..path()));
      expect(editor.preview.value, isEmpty);
      expect(editor.committed.value.single.id, 1);
      expect((editor.canUndo, editor.canRedo), history);
      expect(await editor.exportPdf!(editor.page.id), orderedEquals(pdf));
      for (final (name, brush, dy) in [
        ('Fountain pen', InkBrush.fountain, -35.0),
        ('Pencil', InkBrush.pencil, 35.0),
      ]) {
        await _tap(tester, find.byTooltip(name));
        await tester.dragFrom(
          tester.getCenter(_canvas) + Offset(-60, dy),
          const Offset(120, 28),
          kind: PointerDeviceKind.stylus,
        );
        await _waitUntil(tester, () => editor.canReopen);
        expect(editor.committed.value.last.brush, brush);
      }
      final brushPdf = await editor.exportPdf!(editor.page.id);
      await _tap(tester, find.byTooltip('Share'));
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Notebook'));
      expect(find.textContaining('editable .note'), findsOneWidget);
      await _tap(tester, find.text('Share Notebook'));
      final error = find.byType(SnackBar);
      await _waitUntil(
        tester,
        () => backup != null || error.evaluate().isNotEmpty,
      );
      if (backup == null) {
        fail((tester.widget<SnackBar>(error).content as Text).data!);
      }
      expect(exportMethod, 'shareFile');
      expect(backup!.path, endsWith('Field notes.note'));
      expect(await backup!.exists(), isTrue);
      await tester.pumpAndSettle();
      await _returnToLibrary(tester);
      await _tap(tester, find.byTooltip('Notebook options'));
      expect(find.text('Rename notebook'), findsOneWidget);
      expect(find.text('Export notebook backup'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await _waitFor(tester, _enabledNewNotebook());

      final damaged = File(
        '${scratch.path}/notebooks-v1/${original.entry.id}/manifest.json',
      );
      await damaged.writeAsString('{damaged');
      await _restart(tester, app);
      expect(
        find.textContaining('Some notebooks could not be read'),
        findsOneWidget,
      );
      expect(find.text('Field notes'), findsNothing);

      expect(find.byTooltip('Import notebook'), findsNothing);
      await _pickImport(tester);
      await _waitFor(tester, _enabledNewNotebook());
      expect(find.text('Field notes'), findsNothing);

      picker.selection = backup;
      await _pickImport(tester);
      await _waitFor(tester, find.text('Field notes'));
      await _tap(tester, find.text('Field notes'));
      await _waitFor(tester, _canvas);
      final controller = tester.widget<EditorScreen>(_editor).controller;
      expect(controller.paper, PagePaper.grid);
      expect(controller.committed.value.map((s) => s.brush), [
        InkBrush.pen,
        InkBrush.fountain,
        InkBrush.pencil,
      ]);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.committed.value.last.brush, InkBrush.fountain);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.committed.value.last.brush, InkBrush.pencil);
      expect(
        await controller.exportPdf!(controller.page.id),
        orderedEquals(brushPdf),
      );
      expect(
        controller.committed.value.first.paint.color.toARGB32(),
        0xff3364c2,
      );
      expect(find.text('1 of 2'), findsOneWidget);
      await _returnToLibrary(tester);
      await _unmount(tester);
      expect(await damaged.readAsString(), '{damaged');
    },
  );

  testWidgets('reopens each notebook on its own last viewed page', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    addTearDown(library.dispose);
    final first = (await library.create(title: 'Field journal')).entry;
    final second = (await library.create(title: 'Lab notes')).entry;
    for (final book in [first, second]) {
      final session = await library.openNotebook(id: book.id);
      await session.addPage();
      await session.addPage();
      session.dispose();
    }
    await library.create(title: 'Single sheet');
    await library.createCanvas(title: 'Sketch canvas');

    final app = _app(scratch);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _launch(tester, app);

    Future<void> open(String title, int page, int count) async {
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      if (count > 1) {
        await _waitFor(tester, find.text('$page of $count'));
      }
    }

    await open(first.title, 1, 3);
    await _tap(tester, find.byTooltip('Pages'));
    await _tap(tester, find.bySemanticsLabel('Open page 3'));
    await _waitFor(tester, find.text('3 of 3'));
    await _returnToLibrary(tester);

    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    await open(second.title, 1, 3);
    await _scrollPages(tester, 1);
    await _waitFor(tester, find.text('2 of 3'));
    // Save even when the app goes to the background with the editor open.
    final workspaceFile = File('${scratch.path}/notebooks-v1/.workspace.json');
    Future<int?> savedPage() async {
      // Read the atomically replaced record without taking the writer lock.
      final workspace = jsonDecode(await workspaceFile.readAsString());
      return workspace['notebooks'][second.id]['last_viewed_page'] as int?;
    }

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    try {
      for (var attempt = 0; attempt < 50 && await savedPage() != 2; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      expect(await savedPage(), 2);
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await _returnToLibrary(tester);
    await open(first.title, 3, 3);
    await _returnToLibrary(tester);

    final reordered = await library.openNotebook(id: first.id);
    await reordered.movePages(
      pageIds: Uint32List.fromList([3]),
      destination: 1,
    );
    reordered.dispose();
    await _restart(tester, app);
    await open(first.title, 2, 3);
    expect(tester.widget<EditorScreen>(_editor).controller.page.id, 3);
    final surface = tester.state<WritingCanvasState>(
      find.byType(WritingCanvas),
    );
    expect(surface.photoPlacement?.pageId, 3);
    await _returnToLibrary(tester);
    await open(second.title, 2, 3);
    await _returnToLibrary(tester);

    final deleted = await library.openNotebook(id: first.id);
    await deleted.deletePages(pageIds: Uint32List.fromList([3]));
    deleted.dispose();
    await _restart(tester, app);
    await open(first.title, 1, 2);
    await _returnToLibrary(tester);
    await open('Single sheet', 1, 1);
    final single = tester.widget<EditorScreen>(_editor).controller;
    expect(single.pageCount, 1);
    expect(single.page.id, 1);
    await _returnToLibrary(tester);
    await open('Sketch canvas', 1, 1);
    expect(
      tester.widget<EditorScreen>(_editor).controller.infiniteCanvas,
      true,
    );
    await _returnToLibrary(tester);
    expect(
      (await library.workspace()).notebooks
          .singleWhere((book) => book.infiniteCanvas)
          .lastViewedPage,
      isNull,
    );
    await _unmount(tester);
  });

  testWidgets('editor glides only when motion is enabled', (tester) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final book = await library.create(title: 'Motion');
    final seed = await library.openNotebook(id: book.entry.id);
    for (var i = 1; i < 12; i++) {
      await seed.addPage();
    }
    seed.dispose();
    library.dispose();
    final reduced = ValueNotifier(false);
    addTearDown(reduced.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: reduced,
        child: _app(scratch),
        builder: (context, value, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: value),
          child: child!,
        ),
      ),
    );
    await _waitFor(tester, find.text('Motion'));
    await _tap(tester, find.text('Motion'));
    await _waitFor(tester, _canvas);
    final surface = tester.state<WritingCanvasState>(
      find.byType(WritingCanvas),
    );
    double y() => surface.photoPlacement!.center.dy;
    for (final disabled in [false, true]) {
      reduced.value = disabled;
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Pen'));
      final presets = find.byTooltip('Blue ink');
      final switcher = tester.widget<AnimatedSwitcher>(
        find
            .ancestor(of: presets, matching: find.byType(AnimatedSwitcher))
            .first,
      );
      expect(switcher.duration == Duration.zero, disabled);
      await _tap(tester, find.byTooltip('Pen'));
      expect(presets, findsNothing);
      final start = y();
      await tester.fling(_canvas, const Offset(0, -70), 800);
      final released = y();
      expect(released, greaterThan(start));
      await tester.pumpAndSettle();
      expect(y(), disabled ? equals(released) : greaterThan(released));
    }
    reduced.value = false;
    await tester.pumpAndSettle();
    final controller = tester.widget<EditorScreen>(_editor).controller;
    expect(controller.pageNumber, 1);
    await tester.fling(_canvas, const Offset(0, -160), 6000);
    await tester.pumpAndSettle();
    await _waitUntil(tester, () => controller.pageNumber >= 4);
    await tester.fling(_canvas, const Offset(0, 160), 9000);
    await tester.pumpAndSettle();
    await _waitUntil(tester, () => controller.pageNumber == 1);

    final center = tester.getCenter(_canvas);
    final left = await tester.startGesture(center - const Offset(160, 0));
    final right = await tester.startGesture(center + const Offset(160, 0));
    await left.moveBy(const Offset(140, 0));
    await right.moveBy(const Offset(-140, 0));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    final first = controller.pageNumber;
    await tester.fling(_canvas, const Offset(0, -160), 3000);
    await tester.pumpAndSettle();
    await _waitUntil(tester, () => controller.pageNumber >= first + 3);
    await tester.fling(_canvas, const Offset(0, 160), 3000);
    await tester.pumpAndSettle();
    await _waitUntil(tester, () => controller.pageNumber == 1);
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('dense pen keeps marker coverage up to the maximum-width edge', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    addTearDown(library.dispose);
    final book = await library.create(title: 'Wide edges');
    final session = await library.openNotebook(id: book.entry.id);
    addTearDown(session.dispose);
    for (final marker in [false, true]) {
      await session.commitPageStroke(
        pageId: 1,
        input: StrokeInput(
          width: marker ? 16 : 128,
          rgb: marker ? 0xffff00 : 0,
          opacity: marker ? .45 : 1,
          brush: marker ? InkBrush.highlighter : InkBrush.pen,
          line: StrokeLine.fixed,
          samples: [
            for (final (i, x) in (marker ? [5, 395] : [100, 300]).indexed)
              PointerSample(
                x: x.toDouble(),
                y: marker ? 42 : 103,
                pressure: 1,
                timeMs: i * 200,
              ),
          ],
        ),
      );
    }
    final marks = (await session.loadPage(pageId: 1)).strokes
        .map(InkPath.committed)
        .toList();
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    for (final mark in inkPaintOrder(marks)) {
      mark.draw(canvas, const {});
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(400, 200);
    final data = (await image.toByteData())!;
    image.dispose();
    picture.dispose();
    for (final x in [90, 150, 310]) {
      expect(data.getUint8((41 * 400 + x) * 4), inInclusiveRange(113, 116));
    }
  });

  testWidgets('dense pen keeps the highlight after lift and reopen', (
    tester,
  ) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Dense highlights');
    library.dispose();
    await _launch(tester, app);
    await _tap(tester, find.text('Dense highlights'));
    await _waitFor(tester, _canvas);
    final center = tester.getCenter(_canvas);
    final pen = await tester.startGesture(
      center + const Offset(-45, -24),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 0; i <= 48; i++) {
      await pen.moveTo(center + Offset(i.isEven ? 45 : -45, i - 24.0));
    }
    await pen.up();
    final editor = tester.widget<EditorScreen>(_editor).controller;
    await _waitUntil(
      tester,
      () => editor.canReopen && editor.committed.value.isNotEmpty,
    );
    await _tap(tester, find.byTooltip('Highlighter'));
    final marker = await tester.startGesture(
      center + const Offset(-80, 0),
      kind: PointerDeviceKind.stylus,
    );
    await marker.moveBy(const Offset(160, 0));
    await marker.up();
    await _waitUntil(
      tester,
      () => editor.canReopen && editor.committed.value.length == 2,
    );
    Future<void> verifyInk() async {
      final marks = tester
          .widget<EditorScreen>(_editor)
          .controller
          .committed
          .value;
      final point = marks.last.bounds.center;
      Future<int> pixel(List<InkPath> strokes) async {
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder)..translate(1 - point.dx, 1 - point.dy);
        for (final stroke in inkPaintOrder(strokes)) {
          stroke.draw(canvas, const {});
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(2, 2);
        final value = (await image.toByteData())!.getUint32(0);
        image.dispose();
        picture.dispose();
        return value;
      }

      final base = await pixel([marks.first]);
      expect(base & 255, 255);
      expect(await pixel(marks), isNot(base));
    }

    await verifyInk();
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Dense highlights'));
    await _waitFor(tester, _canvas);
    await verifyInk();
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('highlighter opacity survives restart and PDF export', (
    tester,
  ) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Highlights');
    library.dispose();
    await _launch(tester, app);
    await _tap(tester, find.text('Highlights'));
    await _waitFor(tester, _canvas);
    final editor = tester.widget<EditorScreen>(_editor).controller;
    await _tap(tester, find.byTooltip('Highlighter'));
    expect(editor.highlighterOpacity, HighlighterOpacity.medium);
    final center = tester.getCenter(_canvas);
    for (final (i, percent) in [30, 45, 60].indexed) {
      await _tap(tester, find.byTooltip('Highlighter'));
      await _tap(tester, find.byTooltip('Line style'));
      final rail = tester.getRect(find.byType(Slider));
      await tester.tapAt(
        Offset(
          rail.left + 10 + (rail.width - 20) * (percent - 1) / 99,
          rail.center.dy,
        ),
      );
      await tester.pumpAndSettle();
      expect(editor.markerOpacity, percent);
      await tester.tapAt(const Offset(15, 400));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        center + Offset(-60, (i - 1) * 60.0),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(120, 0));
      await gesture.up();
      await _waitUntil(
        tester,
        () => editor.canReopen && editor.committed.value.length == i + 1,
      );
      await tester.pumpAndSettle();
    }
    await _tap(tester, find.byTooltip('Highlighter'));
    await _tap(tester, find.byTooltip('Line style'));
    await _tap(tester, find.byType(Slider));
    final custom = editor.markerOpacity;
    expect(custom, inInclusiveRange(49, 52));
    expect(find.text('$custom%'), findsOneWidget);
    await tester.tapAt(const Offset(15, 400));
    await tester.pumpAndSettle();
    final fourth = await tester.startGesture(
      center + const Offset(-60, 120),
      kind: PointerDeviceKind.stylus,
    );
    await fourth.moveBy(const Offset(120, 0));
    await fourth.up();
    await _waitUntil(
      tester,
      () => editor.canReopen && editor.committed.value.length == 4,
    );
    final original = editor.committed.value
        .map((stroke) => stroke.paint.color)
        .toList();
    expect(original.toSet(), hasLength(4));
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Highlights'));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.markerOpacity, custom);
    expect(
      reopened.committed.value.map((stroke) => stroke.paint.color),
      original,
    );
    final pdf = latin1.decode(await reopened.exportPdf!(reopened.page.id));
    for (final (i, alpha) in [.30, .45, .60, custom / 100].indexed) {
      expect(original[i].a, closeTo(alpha, .001));
      final value = alpha.toStringAsFixed(6);
      expect(pdf, contains('/ca $value /CA $value'));
    }
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets(
    'editor presets, whole-stroke history and paper survive reopening',
    (tester) async {
      final scratch = await _scratch();
      final app = _app(scratch);
      final library = await openLibraryIn(scratch.path);
      final book = await library.create(title: 'Sketchbook');
      final seed = await library.openNotebook(id: book.entry.id);
      await seed.addPage();
      seed.dispose();
      library.dispose();
      await _launch(tester, app);
      await _tap(tester, find.text('Sketchbook'));
      await _waitFor(tester, _canvas);

      final controller = tester.widget<EditorScreen>(_editor).controller;
      Future<void> drawAt(double fraction) async {
        final rect = tester.getRect(_canvas);
        final gesture = await tester.startGesture(
          Offset(rect.left + rect.width * fraction, rect.center.dy),
          kind: PointerDeviceKind.stylus,
        );
        if (controller.tool == WritingTool.eraser) {
          await tester.pump();
          final first = controller.committed.value.first;
          expect(controller.eraserPreview.hidden(first), isTrue);
          expect(controller.committed.value, hasLength(2));
        }
        await gesture.moveBy(const Offset(22, 12));
        await gesture.up();
        await _waitUntil(tester, () => controller.canReopen);
      }

      expect(find.byTooltip('Blue ink'), findsNothing);
      expect(find.byTooltip('Draw with finger'), findsNothing);
      await _tap(tester, find.byTooltip('Pen'));
      await _tap(tester, find.byTooltip('Blue ink'));
      await _tap(tester, find.byTooltip('Wide width'));
      await drawAt(.25);
      await _tap(tester, find.byTooltip('Highlighter'));
      expect(find.byTooltip('Pink ink'), findsNothing);
      await tester.pump(const Duration(milliseconds: 350));
      await _tap(tester, find.byTooltip('Highlighter'));
      await _tap(tester, find.byTooltip('Pink ink'));
      expect(find.text('Dotted'), findsNothing);
      await _tap(tester, find.byTooltip('Line style'));
      await _tap(tester, find.widgetWithText(TextButton, 'Dotted'));
      expect(controller.line, StrokeLine.dotted);
      await drawAt(.65);
      expect(find.byTooltip('Pink ink').hitTestable(), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pink ink'), findsNothing);
      final original = controller.committed.value;
      expect(original, hasLength(2));
      expect(original.first.paint.color.toARGB32(), 0xff3364c2);
      expect(original.last.paint.color.toARGB32() & 0xffffff, 0xc04968);
      expect(original.last.paint.color.a, closeTo(.45, .01));

      await _tap(tester, find.byTooltip('Eraser'));
      await drawAt(.25);
      expect(controller.committed.value.single.id, original.last.id);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(
        controller.committed.value.map((ink) => ink.id),
        original.map((ink) => ink.id),
      );
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.committed.value.single.id, original.last.id);

      await _tap(tester, find.byTooltip('Paper template'));
      await _tap(tester, find.text('Grid'));
      await _tap(tester, find.text('Cancel'));
      expect(controller.paper, PagePaper.blank);
      for (final (name, paper) in [
        ('Dots', PagePaper.dots),
        ('Dense grid', PagePaper.denseGrid),
        ('Plain', PagePaper.blank),
        ('Ruled', PagePaper.lined),
        ('Grid', PagePaper.grid),
      ]) {
        await _tap(tester, find.byTooltip('Paper template'));
        expect(find.text('Current'), findsOneWidget);
        await tester.ensureVisible(find.text(name));
        await _tap(tester, find.text(name));
        expect(controller.paper, isNot(paper));
        await _tap(tester, find.text('Save'));
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.paper, paper);
        expect((await controller.loadPagePreview!(2)).paper, paper);
        if (controller.artworkAt(2) case final cached?) {
          expect(cached.paper, paper);
        }
      }
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.paper, PagePaper.lined);
      await _returnToLibrary(tester);
      await _restart(tester, app);
      await _tap(tester, find.text('Sketchbook'));
      await _waitFor(tester, _canvas);

      final reopened = tester.widget<EditorScreen>(_editor).controller;
      expect(reopened.paper, PagePaper.lined);
      expect(
        reopened.committed.value.single.paint.color,
        original.last.paint.color,
      );
      expect(
        reopened.committed.value.single.path.getBounds(),
        original.last.path.getBounds(),
      );
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => reopened.canReopen);
      expect(reopened.paper, PagePaper.grid);
      await _returnToLibrary(tester);
      await _unmount(tester);

      final check = await openLibraryIn(scratch.path);
      final session = await check.openNotebook(id: book.entry.id);
      final snapshot = await session.loadSnapshot();
      expect(snapshot.strokes.single.id, original.last.id);
      expect(snapshot.paper, PagePaper.grid);
      expect((await session.loadPage(pageId: 2)).paper, PagePaper.grid);
      expect((await session.addPage()).page.paper, PagePaper.grid);
      session.dispose();
      check.dispose();
    },
  );

  testWidgets('draws across a bounded canvas and restores its occupied PDF', (
    tester,
  ) async {
    final scratch = await _scratch();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.padding = const FakeViewPadding();
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _launch(tester, _app(scratch));
    await _tap(tester, _enabledNewNotebook());
    final pages = find.text('Create notebook');
    final canvas = find.text('Infinite canvas');
    expect(
      tester.getBottomRight(canvas).dy,
      lessThan(tester.getTopRight(pages).dy),
    );
    expect(
      tester.getBottomRight(pages).dy,
      lessThan(tester.getTopRight(find.byType(FloatingActionButton)).dy),
    );
    final canvasTitle = defaultEditor.noteTitle(tester.element(canvas));
    await _tap(tester, canvas);
    await _tap(tester, find.widgetWithText(FilledButton, 'Create'));
    await _waitFor(tester, _canvas);
    _expectPageActions(tester, canvas: true);
    final controller = tester.widget<EditorScreen>(_editor).controller;
    expect(controller.page.title, canvasTitle);
    expect(controller.infiniteCanvas, isTrue);
    final center = _writingCenter(tester);
    Future<void> draw() async {
      final count = controller.committed.value.length;
      await tester.dragFrom(
        center,
        const Offset(60, 0),
        kind: PointerDeviceKind.stylus,
      );
      await _waitUntil(
        tester,
        () => controller.committed.value.length == count + 1,
      );
    }

    await draw();
    final a = await tester.startGesture(center - const Offset(100, 0));
    final b = await tester.startGesture(center + const Offset(100, 0));
    await a.moveBy(const Offset(-100, 0));
    await b.moveBy(const Offset(100, 0));
    await a.up();
    await b.up();
    await tester.pump();
    await draw();
    for (final delta in const [
      Offset(100000, 100000),
      Offset(-100000, 0),
      Offset(0, -100000),
      Offset(100000, 0),
    ]) {
      final pan = await tester.startGesture(center);
      await pan.moveBy(delta);
      await pan.up();
      await tester.pump();
      await draw();
    }
    final bounds = controller.committed.value
        .map((mark) => mark.bounds)
        .toList();
    await _returnToLibrary(tester);
    await _tap(tester, find.text(canvasTitle));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.infiniteCanvas, isTrue);
    final surface = tester.state<WritingCanvasState>(
      find.byType(WritingCanvas),
    );
    final content = bounds.reduce((a, b) => a.expandToInclude(b));
    expect(
      (surface.photoPlacement!.center - content.center).distance,
      lessThan(.01),
    );
    binding.platformDispatcher.localesTestValue = const [Locale('he')];
    tester.view.physicalSize = const Size(800, 1200);
    await tester.pumpAndSettle();
    _expectPageActions(tester, canvas: true);
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    await tester.pumpAndSettle();
    expect(reopened.committed.value.map((mark) => mark.bounds), bounds);
    await _returnToLibrary(tester);
    await _unmount(tester);
    final library = await openLibraryIn(scratch.path);
    final original = (await library.list()).single;
    final path = '${scratch.path}/map.rustnote';
    await library.exportBackup(id: original.id, destination: path);
    final copy = await library.restoreBackup(source: path);
    final session = await library.openNotebook(id: copy.entry.id);
    final page = await session.loadSnapshot();
    expect(page.infiniteCanvas, isTrue);
    expect(page.strokes, hasLength(6));
    var area = bounds.first;
    for (final (i, stroke) in page.strokes.indexed) {
      // At 2×, 40% of the unobstructed 1200 × 732 area in page units
      // separates each ink edge from the furthest reachable center.
      final start = switch (i) {
        0 || 1 => const Offset(16384, 16384),
        2 => area.topLeft - const Offset(240, 146.4),
        3 => Offset(area.right + 240, bounds[2].center.dy),
        4 => Offset(bounds[3].center.dx - 15, area.bottom + 146.4),
        _ => Offset(area.left - 240, bounds[4].center.dy),
      };
      expect(stroke.points.first.x, closeTo(start.dx, .02));
      expect(stroke.points.first.y, closeTo(start.dy, .02));
      area = area.expandToInclude(bounds[i]);
      expect(
        stroke.points.last.x - stroke.points.first.x,
        closeTo(i == 0 ? 60 : 30, .01),
      );
    }
    final pdf = latin1.decode(await session.exportPdf());
    expect(pdf, contains('/MediaBox [0 0 '));
    expect(pdf, isNot(contains('32768.000 32768.000')));
    session.dispose();
    library.dispose();
  });

  testWidgets('pinches and pans without moving page-relative ink', (
    tester,
  ) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    final library = await openLibraryIn(scratch.path);
    final book = await library.create(title: 'Zoom notebook');
    await library.setPreferences(
      preferences: const LocalPreferences(
        presets: [],
        toolSelections: [],
        appearance: AppearanceMode.system,
        view: NotebookView.grid,
        sortBy: NotebookSort.modified,
        ascending: false,
        leftHanded: false,
        fingerDrawing: true,
      ),
    );
    library.dispose();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.padding = const FakeViewPadding();
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _launch(tester, app);
    await _tap(tester, find.text('Zoom notebook'));
    await _waitFor(tester, _canvas);
    expect(tester.getSize(_canvas), const Size(1200, 800));
    final controller = tester.widget<EditorScreen>(_editor).controller;
    final anchor = tester.getCenter(_canvas) + const Offset(0, 68);
    final firstTool = tester.getCenter(find.byTooltip('Pen'));
    final lastTool = tester.getCenter(find.byTooltip('Add photo'));
    expect((firstTool.dx + lastTool.dx) / 2, closeTo(anchor.dx, 1));

    Future<void> draw(Offset from) async {
      await tester.dragFrom(
        from,
        const Offset(64, 0),
        kind: PointerDeviceKind.stylus,
      );
      await _waitUntil(tester, () => controller.canReopen);
    }

    await draw(anchor);
    final left = await tester.startGesture(anchor - const Offset(100, 0));
    expect(controller.preview.value, hasLength(1));
    final right = await tester.startGesture(anchor + const Offset(100, 0));
    expect(controller.preview.value, isEmpty);
    await left.moveBy(const Offset(-100, 0));
    await right.moveBy(const Offset(100, 0));
    await left.up();
    await right.up();
    expect(controller.committed.value, hasLength(1));

    await draw(anchor);
    const pan = Offset(60, -40);
    final panLeft = await tester.startGesture(anchor - const Offset(140, 0));
    final panRight = await tester.startGesture(anchor + const Offset(140, 0));
    await panLeft.moveBy(pan);
    await panRight.moveBy(pan);
    await panLeft.up();
    await panRight.up();
    await draw(anchor + pan);

    final zoomOutLeft = await tester.startGesture(
      anchor + pan - const Offset(200, 0),
    );
    final zoomOutRight = await tester.startGesture(
      anchor + pan + const Offset(200, 0),
    );
    await zoomOutLeft.moveBy(const Offset(100, 0));
    await zoomOutRight.moveBy(const Offset(-100, 0));
    await zoomOutLeft.up();
    await zoomOutRight.up();
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
    await draw(anchor + Offset(0, pan.dy));
    await _returnToLibrary(tester);
    await _unmount(tester);

    final check = await openLibraryIn(scratch.path);
    final session = await check.openNotebook(id: book.entry.id);
    final page = await session.loadSnapshot();
    expect(page.strokes, hasLength(4));
    for (final (index, stroke) in page.strokes.indexed) {
      final zoomed = index == 1 || index == 2;
      expect(stroke.points.first.x, closeTo(384, .01));
      expect(stroke.points.first.y, closeTo(256, .01));
      expect(
        stroke.points.last.x - stroke.points.first.x,
        closeTo(zoomed ? 20.48 : 40.96, .01),
      );
    }
    session.dispose();
    check.dispose();
  });

  testWidgets('committed highlights stay behind handwriting after restart', (
    tester,
  ) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Layer order');
    library.dispose();
    await _launch(tester, app);
    await _tap(tester, find.text('Layer order'));
    await _waitFor(tester, _canvas);
    final editor = tester.widget<EditorScreen>(_editor).controller;
    const blue = 0x3364c2;
    Future<void> draw(double x, WritingTool tool) async {
      final pen = tool == WritingTool.pen;
      editor
        ..selectTool(tool)
        ..selectColor(pen ? blue : 0xf1be49)
        ..selectWidth(pen ? 14 : 28)
        ..selectLine(StrokeLine.fixed);
      await tester.pumpAndSettle();
      final mid = tester.getCenter(_canvas) + Offset(x, 0);
      final delta = pen ? const Offset(44, 0) : const Offset(0, 44);
      final count = editor.committed.value.length;
      final gesture = await tester.startGesture(
        mid - delta,
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveTo(mid);
      await gesture.moveTo(mid + delta);
      await gesture.up();
      await _waitUntil(
        tester,
        () => editor.canReopen && editor.committed.value.length == count + 1,
      );
      await tester.pumpAndSettle();
    }

    Future<void> checkColors() async {
      await tester.pumpAndSettle();
      final sample = tester
          .widget<EditorToolbar>(find.byType(EditorToolbar))
          .sample;
      for (final x in [-60.0, 60.0]) {
        final mid = tester.getCenter(_canvas) + Offset(x, 0);
        expect(await sample(mid), blue);
        expect(
          await sample(mid + const Offset(0, 30)),
          isNot(await sample(mid + const Offset(40, 30))),
        );
      }
    }

    await draw(-60, WritingTool.pen);
    await draw(-60, WritingTool.highlighter);
    await draw(60, WritingTool.highlighter);
    await draw(60, WritingTool.pen);
    await checkColors();
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Layer order'));
    await _waitFor(tester, _canvas);
    await checkColors();
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('patterned hold corrections survive lift and restart', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    const title = 'Patterned symbols';
    await library.create(title: title);
    library.dispose();
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text(title));
    await _waitFor(tester, _canvas);
    final controller = tester.widget<EditorScreen>(_editor).controller;
    final center = tester.getCenter(_canvas);
    final previews = <Path>[];
    // Compare actual painted coverage, including the gaps. Rust can
    // subdivide the same visible dash into several vector segments.
    void checkOutline(Path preview, Path saved) {
      final bounds = preview.getBounds();
      int marked = 0, changed = 0;
      for (double y = bounds.top; y <= bounds.bottom; y += 2) {
        for (double x = bounds.left; x <= bounds.right; x += 2) {
          final point = Offset(x, y);
          final hit = preview.contains(point);
          if (hit) marked++;
          if (hit != saved.contains(point)) changed++;
        }
      }
      expect(marked, greaterThan(10));
      expect(changed, lessThanOrEqualTo(1 + marked * .02));
    }

    for (final style in [StrokeLine.dashed, StrokeLine.dotted]) {
      controller.selectLine(style);
      controller.selectWidth(4);
      for (final points in const [
        [
          Offset(-65, -50),
          Offset(65, -50),
          Offset(65, 50),
          Offset(-65, 50),
          Offset(-65, -50),
        ],
        [
          Offset(-70, 0),
          Offset(-6, 3),
          Offset(50, 0),
          Offset(21, -19),
          Offset(49, 2),
          Offset(19, 16),
        ],
        [
          Offset(0, -50),
          Offset(30, 42),
          Offset(-48, -16),
          Offset(46, -14),
          Offset(-30, 39),
          Offset(0, -50),
        ],
        [
          Offset(0, -26),
          Offset(15, -42),
          Offset(35, -42),
          Offset(50, -26),
          Offset(51, -10),
          Offset(42, 10),
          Offset(0, 50),
          Offset(-39, 13),
          Offset(-50, -10),
          Offset(-49, -30),
          Offset(-33, -43),
          Offset(-14, -42),
          Offset(0, -26),
        ],
      ]) {
        final pen = await tester.startGesture(
          center + points.first,
          kind: PointerDeviceKind.stylus,
        );
        for (final p in points.skip(1)) {
          await pen.moveTo(center + p);
        }
        final raw = controller.preview.value.single;
        await _waitUntil(tester, () => controller.preview.value.single != raw);
        final fitted = controller.preview.value.single.path;
        previews.add(fitted);
        await pen.up();
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.committed.value, hasLength(previews.length));
        checkOutline(fitted, controller.committed.value.last.path);
      }
    }
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text(title));
    await _waitFor(tester, _canvas);
    final saved = tester
        .widget<EditorScreen>(_editor)
        .controller
        .committed
        .value;
    expect(saved, hasLength(previews.length));
    for (final (i, preview) in previews.indexed) {
      checkOutline(preview, saved[i].path);
    }
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets(
    'pen shapes and highlighter lines stay fixed through lift and reopen',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      const title = 'Basic shapes';
      final created = await library.create(title: title);
      final book = await library.openNotebook(id: created.entry.id);
      await book.setPaper(pageId: 1, paper: PagePaper.grid);
      book.dispose();
      library.dispose();
      final app = _app(scratch);
      await _launch(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final controller = tester.widget<EditorScreen>(_editor).controller;
      final center = tester.getCenter(_canvas);
      Future<Path> hold(List<Offset> points) async {
        final count = controller.committed.value.length;
        final pen = await tester.startGesture(
          center + points.first,
          kind: PointerDeviceKind.stylus,
        );
        for (final p in points.skip(1)) {
          await pen.moveTo(center + p);
        }
        await _waitUntil(
          tester,
          () =>
              controller.preview.value.single.paint.style ==
              PaintingStyle.stroke,
        );
        final mark = controller.preview.value.single;
        final preview = mark.path;
        expect(mark.paint.strokeWidth, closeTo(controller.width, .001));
        if (points.length == 2 || controller.tool == WritingTool.highlighter) {
          expect(preview.getBounds().height, 0);
          await pen.moveBy(const Offset(15, 40));
          expect(
            controller.preview.value.single.path.getBounds().height,
            greaterThan(0),
          );
          await pen.moveTo(center + points.last);
          expect(
            controller.preview.value.single.path.getBounds(),
            preview.getBounds(),
          );
        } else {
          await pen.moveBy(const Offset(15, 24));
          expect(controller.preview.value.single, same(mark));
        }
        expect(controller.committed.value, hasLength(count));
        await pen.up();
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.committed.value, hasLength(count + 1));
        final saved = controller.committed.value.last;
        expect(saved.paint.color, mark.paint.color);
        expect(
          saved.bounds.height,
          closeTo(preview.getBounds().height + controller.width, .05),
        );
        return preview;
      }

      // TestGesture defaults to full pressure, which masks a snap to maximum width.
      controller.selectWidth(6);
      const start = Offset(120, 194), end = Offset(260, 194);
      const stylus = PointerDeviceKind.stylus;
      controller.start(
        const PointerDownEvent(
          kind: stylus,
          position: start,
          pressureMin: 0,
          pressure: .2,
        ),
        start,
      );
      controller.move(
        const PointerMoveEvent(
          kind: stylus,
          position: end,
          pressureMin: 0,
          pressure: .2,
        ),
        end,
      );
      final drawnWidth = controller.preview.value.single.bounds.height;
      expect(drawnWidth, closeTo(2.88, .001));
      await _waitUntil(
        tester,
        () =>
            controller.preview.value.single.paint.style == PaintingStyle.stroke,
      );
      expect(
        controller.preview.value.single.paint.strokeWidth,
        closeTo(drawnWidth, .001),
      );
      controller.end(const PointerUpEvent(kind: stylus, position: end), end);
      await _waitUntil(tester, () => controller.canReopen);
      expect(
        controller.committed.value.single.bounds.height,
        closeTo(drawnWidth, .001),
      );

      final snapped = controller.committed.value.single.bounds;
      expect(snapped.center.dy, closeTo(192, .001));
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.committed.value, isEmpty);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.committed.value.single.bounds, snapped);

      final line = await hold(const [Offset(-80, -95), Offset(80, -90)]);
      expect(line.computeMetrics().single.isClosed, isFalse);
      final square = await hold(const [
        Offset(-50, -50),
        Offset(-2, -47),
        Offset(55, -49),
        Offset(53, 48),
        Offset(-51, 47),
        Offset(-48, -44),
        Offset(-8, -48),
      ]);
      expect(square.getBounds().width, closeTo(square.getBounds().height, .01));
      expect(
        square.computeMetrics().single.length,
        closeTo(4 * square.getBounds().width, .1),
      );
      final triangle = await hold(const [
        Offset(-55, 170),
        Offset(-27, 116),
        Offset(0, 70),
        Offset(60, 170),
        Offset(2, 167),
        Offset(-13, 169),
      ]);
      expect(triangle.computeMetrics().single.isClosed, isTrue);
      expect(
        triangle.contains(triangle.getBounds().topLeft + const Offset(2, 2)),
        isFalse,
      );
      await _tap(tester, find.byTooltip('Highlighter'));
      controller.selectWidth(24);
      final highlight = await hold(const [
        Offset(-100, 0),
        Offset(0, 21),
        Offset(100, 0),
      ]);
      expect(highlight.getBounds().height, 0);
      final savedHighlight = controller.committed.value.last;
      expect(savedHighlight.bounds.height, closeTo(24, .01));
      expect(
        savedHighlight.paint.color.a,
        closeTo(WritingTool.highlighter.opacity, .001),
      );
      final pdf = await controller.exportPdf!(controller.page.id);
      await _returnToLibrary(tester);
      await _restart(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final reopened = tester.widget<EditorScreen>(_editor).controller;
      expect(reopened.committed.value, hasLength(5));
      expect(
        reopened.committed.value.first.bounds.height,
        closeTo(drawnWidth, .001),
      );
      expect(reopened.committed.value.first.bounds, snapped);
      expect(reopened.committed.value.last.bounds, savedHighlight.bounds);
      expect(
        reopened.committed.value.last.paint.color,
        savedHighlight.paint.color,
      );
      expect(await reopened.exportPdf!(reopened.page.id), orderedEquals(pdf));
      await _returnToLibrary(tester);
      await _unmount(tester);
    },
  );

  testWidgets('held pen circle at 2x survives history, PDF and restart', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    const title = 'Circle correction';
    await library.create(title: title);
    library.dispose();
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text(title));
    final controller = tester.widget<EditorScreen>(_editor).controller;
    final center = tester.getCenter(_canvas);
    final left = await tester.startGesture(center - const Offset(100, 0));
    final right = await tester.startGesture(center + const Offset(100, 0));
    await left.moveBy(const Offset(-100, 0));
    await right.moveBy(const Offset(100, 0));
    await left.up();
    await right.up();
    await tester.pump();
    Offset point(int i) =>
        center +
        Offset(
          65 * math.cos(i * math.pi / 16),
          (i == 8 ? 42 : 60) * math.sin(i * math.pi / 16),
        );
    final pen = await tester.startGesture(
      point(0),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 27; i++) {
      await pen.moveTo(point(i));
    }
    await _waitUntil(
      tester,
      () => controller.preview.value.single.paint.style == PaintingStyle.stroke,
    );
    final preview = controller.preview.value.single.bounds;
    expect(preview.width, closeTo(preview.height, .01));
    expect(controller.committed.value, isEmpty);
    await pen.up();
    await _waitUntil(tester, () => controller.canReopen);
    final circle = controller.committed.value.single.bounds;
    expect(circle.width, closeTo(circle.height, .05));
    expect(circle.center.dx, closeTo(preview.center.dx, .05));
    final pdf = await controller.exportPdf!(controller.page.id);
    await _tap(tester, find.byTooltip('Undo'));
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value, isEmpty);
    expect(
      await controller.exportPdf!(controller.page.id),
      isNot(orderedEquals(pdf)),
    );
    await _tap(tester, find.byTooltip('Redo'));
    await _waitUntil(tester, () => controller.canReopen);
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text(title));
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.committed.value.single.bounds, circle);
    expect(await reopened.exportPdf!(reopened.page.id), orderedEquals(pdf));
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('tool selections are independent and shared across notebooks', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Tool settings A');
    await library.create(title: 'Tool settings B');
    await library.setPreferences(
      preferences: LocalPreferences(
        appearance: AppearanceMode.system,
        view: NotebookView.grid,
        sortBy: NotebookSort.name,
        ascending: true,
        leftHanded: false,
        fingerDrawing: false,
        presets: [
          ToolPresets(
            tool: 'pen',
            widthsTenths: Uint32List.fromList([16, 32, 74]),
            colors: Uint32List.fromList([0x292842, 0x3364c2, 0xa15bc5]),
          ),
        ],
        toolSelections: const [],
      ),
    );
    library.dispose();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _app(scratch);
    await _launch(tester, app);

    Future<void> open(String notebook) async {
      await _tap(tester, find.text('Tool settings $notebook'));
      await _waitFor(tester, _canvas);
    }

    final tooltip = find.byTooltip;
    Future<void> selectStyle(String name) async {
      await _tap(tester, tooltip('Line style'));
      await _tap(tester, find.text(name));
    }

    Future<void> verifySettings({required bool updatedPen}) async {
      final editor = tester.widget<EditorScreen>(_editor).controller;
      await _tap(tester, tooltip('Highlighter'));
      expect(editor.widthSlot, 0);
      expect(editor.width, 10);
      expect(editor.color, 0xc04968);
      expect(editor.line, StrokeLine.dotted);
      await _tap(tester, tooltip('Eraser'));
      expect(editor.width, 32);
      expect(editor.partialEraser, isTrue);
      await _tap(tester, tooltip('Laser pointer'));
      expect(editor.width, 2);
      expect(editor.color, 0x2089df);
      expect(editor.laserTail, isFalse);
      await _tap(tester, tooltip('Lasso'));
      expect(editor.boxSelection, isTrue);
      await _tap(tester, tooltip('Fountain pen'));
      expect(editor.width, 3.2);
      expect(editor.line, StrokeLine.variable);
      await _tap(tester, tooltip('Pen'));
      expect(editor.widths, [1.6, 3.2, 7.4]);
      expect(editor.swatches, [0x292842, 0x3364c2, 0xa15bc5]);
      expect(editor.widthSlot, updatedPen ? 0 : 2);
      expect(editor.width, updatedPen ? 1.6 : 7.4);
      expect(editor.color, updatedPen ? 0xa15bc5 : 0x3364c2);
      expect(editor.line, updatedPen ? StrokeLine.fixed : StrokeLine.dashed);
    }

    Future<void> drawWithRestoredSettings(
      int rgb,
      double width,
      InkBrush brush,
      bool patterned,
    ) async {
      final editor = tester.widget<EditorScreen>(_editor).controller;
      final count = editor.committed.value.length;
      final pen = await tester.startGesture(
        tester.getCenter(_canvas) - const Offset(70, 0),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(140, 0));
      await pen.up();
      await _waitUntil(
        tester,
        () => editor.committed.value.length == count + 1,
      );
      final page = await editor.loadPage!(editor.page.id);
      final stroke = page.strokes.last;
      expect(stroke.rgb, rgb);
      expect(stroke.brush, brush);
      expect(stroke.points.first.radius, closeTo(width / 2, .01));
      expect(
        stroke.points.skip(1).any((point) => point.breakBefore),
        patterned,
      );
    }

    await open('A');
    await _tap(tester, tooltip('Pen'));
    await _tap(tester, tooltip('Wide width'));
    await _tap(tester, tooltip('Blue ink'));
    await selectStyle('Dashed');
    await _tap(tester, tooltip('Highlighter'));
    await _tap(tester, tooltip('Highlighter'));
    await _tap(tester, tooltip('Fine width'));
    await _tap(tester, tooltip('Pink ink'));
    await selectStyle('Dotted');
    await _tap(tester, tooltip('Eraser'));
    await _tap(tester, tooltip('Eraser'));
    await _tap(tester, tooltip('Wide width'));
    await _tap(tester, tooltip('Partial erase'));
    await _tap(tester, tooltip('Laser pointer'));
    await _tap(tester, tooltip('Laser pointer'));
    await _tap(tester, tooltip('Fine width'));
    await _tap(tester, tooltip('Blue'));
    await _tap(tester, find.text('No Tail'));
    await _tap(tester, tooltip('Lasso'));
    await _tap(tester, tooltip('Lasso'));
    await _tap(tester, find.text('Box'));
    await verifySettings(updatedPen: false);
    await _returnToLibrary(tester);

    await open('A');
    await verifySettings(updatedPen: false);
    await drawWithRestoredSettings(0x3364c2, 7.4, InkBrush.pen, true);
    await _returnToLibrary(tester);

    await open('B');
    await verifySettings(updatedPen: false);
    await _tap(tester, tooltip('Pen'));
    await _tap(tester, tooltip('Fine width'));
    await _tap(tester, tooltip('Purple ink'));
    await selectStyle('Fixed');
    await _returnToLibrary(tester);
    await _restart(tester, app);

    await open('A');
    await verifySettings(updatedPen: true);
    await drawWithRestoredSettings(0xa15bc5, 1.6, InkBrush.pen, false);
    await _tap(tester, tooltip('Highlighter'));
    await drawWithRestoredSettings(0xc04968, 10, InkBrush.highlighter, true);
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('tool presets survive reopening and support RTL menus', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Presets');
    library.dispose();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text('Presets'));
    await _waitFor(tester, _canvas);
    final editor = tester.widget<EditorScreen>(_editor).controller;
    for (final name in [
      'Pen',
      'Fountain pen',
      'Pencil',
      'Highlighter',
      'Eraser',
      'Laser pointer',
    ]) {
      if (name != 'Pen') await _tap(tester, find.byTooltip(name));
      await _tap(tester, find.byTooltip(name));
      final defaults = editor.widths;
      for (final (i, slot) in [
        'Fine width',
        'Medium width',
        'Wide width',
      ].indexed) {
        await _tap(tester, find.byTooltip(slot));
        await _tap(tester, find.byTooltip(slot));
        final track = tester.getRect(find.byType(Slider));
        await tester.tapAt(
          track.centerLeft + Offset(track.width * [.24, .10, .75][i], 0),
        );
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(_canvas));
        await tester.pumpAndSettle();
        expect(
          editor.width,
          i == 1 ? lessThan(defaults[i]) : greaterThan(defaults[i]),
        );
      }
      if (name == 'Eraser') {
        final ring = find.byKey(const ValueKey('eraser-tip'));
        Future<void> exitHover() async {
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'org.rustnote/stylus',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('hoverExit'),
            ),
            (_) {},
          );
          await tester.pump();
        }

        final hover = await tester.createGesture(
          kind: PointerDeviceKind.stylus,
        );
        final center = tester.getCenter(_canvas);
        await hover.addPointer(location: center);
        await hover.moveTo(center + const Offset(10, 0));
        await tester.pump();
        expect(ring, paints..circle());
        await exitHover();
        expect(ring, isNot(paints..circle()));
        await hover.removePointer();
        final pen = await tester.startGesture(
          tester.getCenter(_canvas),
          kind: PointerDeviceKind.stylus,
        );
        await pen.moveBy(const Offset(20, 20));
        await exitHover();
        expect(
          ring,
          paints
            ..circle()
            ..circle(),
        );
        expect(editor.preview.value, isEmpty);
        await pen.up();
        await tester.pump();
        expect(ring, isNot(paints..circle()));
        await _waitUntil(tester, () => editor.canReopen);
      }
    }
    await _tap(tester, find.byTooltip('Pen'));
    await _tap(tester, find.byTooltip('Pen'));
    await _tap(tester, find.byTooltip('More colors'));
    await _tap(tester, find.byTooltip('Purple ink'));
    final penWidths = editor.widths;
    expect(editor.color, 0xa15bc5);
    final before = editor.swatches.toList();
    await _tap(tester, find.byTooltip('Pink ink'));
    await _tap(tester, find.byTooltip('Pink ink'));
    await _tap(tester, find.byTooltip('Sample from page'));
    await tester.tapAt(tester.getCenter(_canvas));
    await _waitUntil(tester, () => editor.color != 0xc04968);
    final sampled = editor.color;
    await tester.pumpAndSettle();
    expect(editor.committed.value, isEmpty);
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Presets'));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.widths, penWidths);
    expect(reopened.widthSlot, 2);
    expect(reopened.swatches, before..[before.indexOf(0xc04968)] = sampled);
    tester.view.physicalSize = const Size(800, 1200);
    binding.platformDispatcher.localesTestValue = const [Locale('he')];
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('עט'));
    await tester.drag(find.byTooltip('כחול'), const Offset(90, 0));
    await tester.pumpAndSettle();
    await tester.longPress(find.byTooltip('סגול'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('מחיקת צבע'));
    expect(reopened.swatches, isNot(contains(0xa15bc5)));
    await _tap(tester, find.byTooltip('רחב'));
    expect(find.byType(Slider), findsOneWidget);
    await tester.tapAt(tester.getCenter(_canvas));
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('צבעים נוספים'));
    await _tap(tester, find.byTooltip('צבע מותאם אישית'));
    await _tap(tester, find.byTooltip('חזרה לצבעים'));
    await _tap(tester, find.byTooltip('צבע מותאם אישית'));
    await tester.enterText(find.byType(TextField), '1724CB');
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('אישור צבע'));
    expect(reopened.color, 0x1724cb);
    await _tap(tester, find.byTooltip('לאסו'));
    await _tap(tester, find.byTooltip('לאסו'));
    await _tap(tester, find.text('מלבן'));
    expect(reopened.boxSelection, isTrue);
    await _tap(tester, find.text('חופשי'));
    expect(reopened.boxSelection, isFalse);
    await _unmount(tester);
  });

  for (final (size, fingerDrawing) in [
    (const Size(800, 1200), false),
    (const Size(1200, 800), true),
  ]) {
    testWidgets(
      'lasso traces are pen only at $size with finger drawing $fingerDrawing',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.view.padding = const FakeViewPadding();
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetPadding);
        final scratch = await _scratch();
        final library = await openLibraryIn(scratch.path);
        const title = 'Pen-only lasso';
        final book = await library.create(title: title);
        final session = await library.openNotebook(id: book.entry.id);
        await session.addPage();
        session.dispose();
        await library.setPreferences(
          preferences: LocalPreferences(
            presets: [],
            toolSelections: [],
            appearance: AppearanceMode.system,
            view: NotebookView.grid,
            sortBy: NotebookSort.modified,
            ascending: false,
            leftHanded: false,
            fingerDrawing: fingerDrawing,
          ),
        );
        library.dispose();
        await _launch(tester, _app(scratch));
        await _tap(tester, find.text(title));
        await _waitFor(tester, _canvas);

        final controller = tester.widget<EditorScreen>(_editor).controller;
        expect(controller.fingerDrawing, fingerDrawing);
        final center = tester.getCenter(_canvas);
        final rect = Rect.fromCenter(center: center, width: 140, height: 100);
        final selection = find.byKey(lassoSelectionKey);
        final outline = find.byType(LassoOverlay);
        await tester.dragFrom(
          center - const Offset(40, 0),
          const Offset(80, 0),
          kind: PointerDeviceKind.stylus,
        );
        await _waitUntil(tester, () => controller.canReopen);

        Future<void> trace(PointerDeviceKind kind) async {
          final gesture = await tester.startGesture(
            rect.bottomLeft,
            kind: kind,
          );
          if (!controller.boxSelection) {
            await gesture.moveTo(rect.topLeft);
          }
          await gesture.moveTo(rect.topRight);
          if (!controller.boxSelection) await gesture.moveTo(rect.bottomRight);
          await tester.pump();
          expect(
            outline,
            kind == PointerDeviceKind.stylus ? findsOneWidget : findsNothing,
          );
          await gesture.up();
          await tester.pumpAndSettle();
        }

        await _tap(tester, find.byTooltip('Lasso'));
        for (final mode in ['Free', 'Box']) {
          await _tap(tester, find.byTooltip('Lasso'));
          await _tap(tester, find.text(mode).hitTestable());
          await trace(PointerDeviceKind.stylus);
          await _waitFor(tester, selection);

          // Close the selection before trying the same trace with a finger.
          await tester.tapAt(center + const Offset(0, 130));
          await tester.pumpAndSettle();
          expect(selection, findsNothing);
          await trace(PointerDeviceKind.touch);
          expect(selection, findsNothing);

          // Recenter on page 1 after the finger trace pans the document.
          await _tap(tester, find.byTooltip('Pages'));
          await _tap(tester, find.bySemanticsLabel('Open page 1'));
        }

        await trace(PointerDeviceKind.stylus);
        await _waitFor(tester, selection);
        double selectionWidth() {
          final left = find.byKey(const ValueKey(SelectionHandle.topLeft));
          final right = find.byKey(const ValueKey(SelectionHandle.bottomRight));
          return tester.getCenter(right).dx - tester.getCenter(left).dx;
        }

        final beforeZoom = selectionWidth();
        final left = await tester.startGesture(center - const Offset(130, 0));
        final right = await tester.startGesture(center + const Offset(130, 0));
        await left.moveBy(const Offset(-75, 0));
        await right.moveBy(const Offset(75, 0));
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        expect(selectionWidth(), greaterThan(beforeZoom));
        expect(controller.committed.value, hasLength(1));

        for (var i = 0; i < 5 && controller.pageNumber == 1; i++) {
          final swipe = await tester.startGesture(
            center + Offset(0, size.height / 3),
          );
          await swipe.moveBy(Offset(0, -size.height * .7));
          await swipe.up();
          await tester.pumpAndSettle();
        }
        await _waitUntil(tester, () => controller.pageNumber == 2);
        expect(selection, findsNothing);
        await _returnToLibrary(tester);
        await _unmount(tester);
      },
    );
  }

  for (final canvas in [false, true]) {
    testWidgets('RN-252 scribble to erase (canvas $canvas)', (tester) async {
      final scratch = await _scratch();
      final app = _app(scratch);
      final library = await openLibraryIn(scratch.path);
      const title = 'Scribble test';
      if (canvas) {
        await library.createCanvas(title: title);
      } else {
        await library.create(title: title);
      }
      library.dispose();
      await _launch(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final controller = tester.widget<EditorScreen>(_editor).controller;
      final center = _writingCenter(tester);
      if (canvas) {
        final a = await tester.startGesture(center - const Offset(100, 0));
        final b = await tester.startGesture(center + const Offset(100, 0));
        await a.moveBy(const Offset(-70, 0));
        await b.moveBy(const Offset(70, 0));
        await a.up();
        await b.up();
        await tester.pumpAndSettle();
      }

      Future<void> draw(List<Offset> path) async {
        final pen = await tester.startGesture(
          center + path.first,
          kind: PointerDeviceKind.stylus,
        );
        for (final point in path.skip(1)) {
          await pen.moveTo(center + point);
        }
        await pen.up();
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.saveError, isNull);
      }

      const sweep = [
        Offset(82, -3),
        Offset(61, -43),
        Offset(53, -39),
        Offset(37, 10),
        Offset(14, -23),
        Offset(5, -16),
        Offset(-9, 26),
        Offset(-35, -9),
        Offset(-47, -7),
        Offset(-64, 45),
        Offset(-72, 44),
        Offset(-85, 23),
      ];
      for (final tool in [
        WritingTool.pen,
        WritingTool.fountain,
        WritingTool.pencil,
      ]) {
        controller.selectTool(tool);
        await tester.pumpAndSettle();
        await draw(const [Offset(0, -32), Offset(0, 32)]);
        expect(controller.committed.value, hasLength(1));
        await draw(sweep);
        expect(controller.committed.value, isEmpty);
        expect(controller.tool, tool);
        await _tap(tester, find.byTooltip('Undo'));
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.committed.value, hasLength(1));
        await _tap(tester, find.byTooltip('Redo'));
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.committed.value, isEmpty);
      }
      await draw(sweep);
      expect(controller.committed.value, hasLength(1));
      await _returnToLibrary(tester);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      expect(
        tester.widget<EditorScreen>(_editor).controller.committed.value,
        hasLength(1),
      );
    });

    testWidgets('RN-254 drags vertices and custom controls (canvas $canvas)', (
      tester,
    ) async {
      final scratch = await _scratch();
      final app = _app(scratch);
      final library = await openLibraryIn(scratch.path);
      const title = 'Control points';
      if (canvas) {
        await library.createCanvas(title: title);
      } else {
        await library.create(title: title);
      }
      library.dispose();
      await _launch(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final controller = tester.widget<EditorScreen>(_editor).controller;
      final center = tester.getCenter(_canvas);
      if (canvas) {
        final left = await tester.startGesture(center - const Offset(100, 0));
        final right = await tester.startGesture(center + const Offset(100, 0));
        await left.moveBy(const Offset(-70, 0));
        await right.moveBy(const Offset(70, 0));
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
      }
      final rect = Rect.fromCenter(center: center, width: 140, height: 90);
      final pen = await tester.startGesture(
        rect.topLeft,
        kind: PointerDeviceKind.stylus,
      );
      for (final p
          in canvas
              ? [
                  rect.topCenter,
                  rect.topRight,
                  rect.centerRight,
                  rect.bottomLeft,
                ]
              : [
                  rect.topRight,
                  rect.bottomRight,
                  rect.bottomLeft,
                  rect.topLeft,
                ]) {
        await pen.moveTo(p);
      }
      if (!canvas) {
        await _waitUntil(
          tester,
          () =>
              controller.preview.value.single.paint.style ==
              PaintingStyle.stroke,
        );
      }
      await pen.up();
      await _waitUntil(
        tester,
        () => controller.committed.value.length == 1 && controller.canReopen,
      );
      final before = controller.committed.value.single;
      await _tap(tester, find.byTooltip('Lasso'));
      final box = rect.inflate(24);
      final lasso = await tester.startGesture(
        box.topLeft,
        kind: PointerDeviceKind.stylus,
      );
      for (final p in [
        box.topRight,
        box.bottomRight,
        box.bottomLeft,
        box.topLeft,
      ]) {
        await lasso.moveTo(p);
      }
      await lasso.up();
      final handle = find.byKey(const ValueKey('shape-control-0'));
      void expectPointsOnly() {
        expect(handle, findsOneWidget);
        expect(find.byType(LassoOverlay), findsNothing);
        expect(find.byKey(lassoSelectionKey), findsNothing);
        for (final h in SelectionHandle.values) {
          expect(find.byKey(ValueKey(h)), findsNothing);
        }
        expect(find.text('Copy'), findsNothing);
        expect(find.text('Delete'), findsNothing);
      }

      await _waitFor(tester, find.byKey(lassoSelectionKey));
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      await tester.tapAt(rect.topCenter, kind: PointerDeviceKind.stylus);
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      await tester.tapAt(rect.topCenter, kind: PointerDeviceKind.touch);
      await _waitFor(tester, handle);
      expectPointsOnly();
      // Start again without a lasso, this time with the pen active.
      await tester.tapAt(box.bottomRight + const Offset(40, 20));
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      await _tap(tester, find.byTooltip('Pen'));
      await tester.tapAt(rect.topCenter);
      await _waitFor(tester, handle);
      expectPointsOnly();
      final start = tester.getCenter(handle);
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.stylus,
      );
      await drag.moveBy(const Offset(-28, -18));
      await tester.pump();
      expect(controller.committed.value.single, same(before));
      expect(tester.getCenter(handle).dx, closeTo(start.dx - 28, 1));
      expectPointsOnly();
      await drag.up();
      await _waitUntil(
        tester,
        () =>
            controller.canReopen && controller.committed.value.single != before,
      );
      await _waitFor(tester, handle);
      expectPointsOnly();
      final edited = controller.committed.value.single.bounds;
      expect(edited.left, lessThan(before.bounds.left));
      expect(edited.right, closeTo(before.bounds.right, .1));
      await controller.editHistory(PageEdit.undo);
      expect(controller.committed.value.single.bounds, before.bounds);
      await controller.editHistory(PageEdit.redo);
      expect(controller.committed.value.single.bounds, edited);
      // Direct controller calls can finish before PopScope rebuilds.
      await tester.pumpAndSettle();
      await _returnToLibrary(tester);
      await _restart(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      expect(
        tester
            .widget<EditorScreen>(_editor)
            .controller
            .committed
            .value
            .single
            .bounds,
        edited,
      );
      await _returnToLibrary(tester);
      await _unmount(tester);
    });
  }

  testWidgets('lasso moves selected ink and persists the edit', (tester) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    final library = await openLibraryIn(scratch.path);
    await library.create(title: 'Lasso notebook');
    library.dispose();
    await _launch(tester, app);
    await _tap(tester, find.text('Lasso notebook'));
    await _waitFor(tester, _canvas);
    expect(find.text('Write with your stylus'), findsNothing);
    expect(find.byTooltip('Reopen notebook'), findsNothing);

    final controller = tester.widget<EditorScreen>(_editor).controller;
    final center = tester.getCenter(_canvas);
    for (final offset in [const Offset(-95, -30), const Offset(120, 40)]) {
      await tester.dragFrom(
        center + offset,
        const Offset(45, 15),
        kind: PointerDeviceKind.stylus,
      );
      await _waitUntil(tester, () => controller.canReopen);
    }
    final original = controller.committed.value;
    final first = original.first.path.getBounds();
    final second = original.last.path.getBounds();

    await _tap(tester, find.byTooltip('Lasso'));
    await _tap(tester, find.byTooltip('Lasso'));
    await _tap(tester, find.text('Box'));
    await tester.dragFrom(
      center + const Offset(-25, 0),
      const Offset(-90, -50),
      kind: PointerDeviceKind.stylus,
    );
    await _waitFor(tester, find.byKey(lassoSelectionKey));
    await tester.dragFrom(
      center + const Offset(-74, -22),
      const Offset(66, 45),
    );
    await _waitUntil(tester, () => controller.canReopen);
    final moved = controller.committed.value.first.path.getBounds();
    expect(moved.left, greaterThan(first.left));
    expect(moved.top, greaterThan(first.top));
    expect(controller.committed.value.last.path.getBounds(), second);
    expect(controller.committed.value.map((ink) => ink.id), [1, 2]);

    await _tap(tester, find.byTooltip('Undo'));
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value.first.path.getBounds(), first);
    await _tap(tester, find.byTooltip('Redo'));
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value.first.path.getBounds(), moved);

    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Lasso notebook'));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.committed.value.first.path.getBounds(), moved);
    expect(reopened.committed.value.last.path.getBounds(), second);
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets('lasso moves a selection between pages in both modes', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    const title = 'Move selection';
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAoCAYAAABOzvzpAAAAa0lEQVR4nO3QMREAIBDAsNeC'
      'SlRiCWRkoEP2Xmftc382OkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqAD'
      'tAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAO0BQyIHaZ4qBT4AAAAASUVORK5CYII=',
    );
    final raster = await File('${scratch.path}/move-page.png')
        .writeAsBytes(png);
    final imported = await library.importDocument(
      title: title,
      paths: [
        for (final width in [600.0, 320.0])
          DocumentPageInput(
            path: raster.path,
            points: PageDimensions(width: width, height: 800),
          ),
      ],
    );
    final book = imported.session;
    final [sourceId, destinationId] = await book.pageIds();
    await book.commitPageStroke(
      pageId: sourceId,
      input: const StrokeInput(
        width: 4,
        rgb: 0x143eb2,
        opacity: 1,
        brush: InkBrush.pen,
        line: StrokeLine.fixed,
        samples: [
          PointerSample(x: 275, y: 115, pressure: 1, timeMs: 0),
          PointerSample(x: 340, y: 123, pressure: 1, timeMs: 10),
        ],
      ),
    );
    await book.commitShape(
      pageId: sourceId,
      input: const ShapeInput(
        kind: ShapeKind.rectangle,
        start: EraserPoint(x: 275, y: 140),
        end: EraserPoint(x: 315, y: 170),
        opacity: 1,
        brush: InkBrush.pen,
        width: 4,
        rgb: 0xc9223d,
      ),
    );
    await book.commitText(
      pageId: sourceId,
      position: const EraserPoint(x: 275, y: 190),
      text: 'Rust שלום',
      size: 20,
      rgb: 0x18294a,
    );
    await book.commitImage(
      pageId: sourceId,
      position: const EraserPoint(x: 360, y: 148),
      bytes: png,
    );
    final originalPdf = await book.exportPdf();
    book.dispose();
    library.dispose();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.padding = const FakeViewPadding();
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text(title));
    final controller = tester.widget<EditorScreen>(_editor).controller;
    List<Rect> annotations() => controller.committed.value
        .where((mark) => mark.media?.fixed != true)
        .map((mark) => mark.bounds)
        .toList();

    final sourceBounds = annotations();
    expect(sourceBounds, hasLength(4));
    final group = sourceBounds.reduce((a, b) => a.expandToInclude(b));
    final viewport = tester.getRect(_canvas);
    final layout = DocumentLayout(
      [controller.pageSizeAt(0), controller.pageSizeAt(1)],
      topInset: tester
          .widget<WritingCanvas>(find.byType(WritingCanvas))
          .topInset,
    );
    final sourceView = DocumentView.open(layout, viewport.size, 0).pageAt(0);
    final outline = Rect.fromPoints(
      viewport.topLeft + sourceView.toScreen(group.topLeft),
      viewport.topLeft + sourceView.toScreen(group.bottomRight),
    ).inflate(14);
    late List<Rect> movedBounds;
    final selection = find.byKey(lassoSelectionKey);

    Future<void> dragToNextPage({bool cancel = false}) async {
      final topLeft = tester.getCenter(
        find.byKey(const ValueKey(SelectionHandle.topLeft)),
      );
      final bottomRight = tester.getCenter(
        find.byKey(const ValueKey(SelectionHandle.bottomRight)),
      );
      final drag = await tester.startGesture((topLeft + bottomRight) / 2);
      await drag.moveTo(Offset(viewport.center.dx, viewport.bottom - 8));
      await tester.pump(const Duration(seconds: 2));
      expect(controller.pageNumber, 1);
      if (cancel) {
        await drag.cancel();
      } else {
        await drag.up();
      }
      await tester.pump();
    }

    await _tap(tester, find.byTooltip('Lasso'));
    for (final mode in ['Free', 'Box']) {
      await controller.goToPage(1);
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Lasso'));
      await _tap(tester, find.text(mode).hitTestable());
      final rect = outline;
      final pen = await tester.startGesture(
        rect.topLeft,
        kind: PointerDeviceKind.stylus,
      );
      if (mode == 'Free') {
        await pen.moveTo(rect.topRight);
        await pen.moveTo(rect.bottomRight);
      }
      await pen.moveTo(mode == 'Free' ? rect.bottomLeft : rect.bottomRight);
      await pen.up();
      await _waitFor(tester, selection);
      if (mode == 'Free') {
        await dragToNextPage(cancel: true);
        await controller.goToPage(1);
        await tester.pumpAndSettle();
        expect(controller.pageNumber, 1);
        expect(annotations(), sourceBounds);
        expect(controller.canRedo, isFalse);
      }
      await dragToNextPage();
      await _waitUntil(tester, () => controller.pageNumber == 2);
      expect(controller.editError, isNull);
      expect(controller.committed.value.first.media?.fixed, isTrue);
      movedBounds = annotations();
      expect(movedBounds, hasLength(sourceBounds.length));
      final displacement = movedBounds.first.center - sourceBounds.first.center;
      expect(displacement.dx, lessThan(0));
      for (final (index, bounds) in movedBounds.indexed) {
        final expected = sourceBounds[index].shift(displacement);
        expect(bounds.left, closeTo(expected.left, .001));
        expect(bounds.top, closeTo(expected.top, .001));
        expect(bounds.width, closeTo(expected.width, .001));
        expect(bounds.height, closeTo(expected.height, .001));
      }
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(
        tester,
        () => controller.canReopen && controller.canRedo,
      );
      expect(controller.committed.value.single.media?.fixed, isTrue);
      await controller.goToPage(1);
      await tester.pumpAndSettle();
      expect(annotations(), sourceBounds);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(
        tester,
        () => controller.canReopen && !controller.canRedo,
      );
      expect(controller.committed.value.single.media?.fixed, isTrue);
      if (mode == 'Free') {
        await _tap(tester, find.byTooltip('Undo'));
        await _waitUntil(
          tester,
          () => controller.canReopen && controller.canRedo,
        );
      }
    }

    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text(title));
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    await reopened.goToPage(2);
    await tester.pumpAndSettle();
    expect(reopened.committed.value.first.media?.fixed, isTrue);
    expect(
      reopened.committed.value.skip(1).map((mark) => mark.bounds),
      movedBounds,
    );
    await _returnToLibrary(tester);
    await _unmount(tester);

    final verification = await openLibraryIn(scratch.path);
    final saved = await verification.openNotebook(id: imported.id);
    final movedPdf = await saved.exportPdf();
    expect(movedPdf, isNot(orderedEquals(originalPdf)));
    final backup = '${scratch.path}/move.rustnote';
    await saved.exportNote(destination: backup);
    saved.dispose();
    final restored = await verification.restoreBackup(source: backup);
    final restoredBook = await verification.openNotebook(id: restored.entry.id);
    expect(await restoredBook.exportPdf(), orderedEquals(movedPdf));
    final undo = await restoredBook.editHistory(
      pageId: destinationId,
      command: PageEdit.undo,
    );
    expect(undo.otherPage, isNotNull);
    expect(await restoredBook.exportPdf(), orderedEquals(originalPdf));
    restoredBook.dispose();
    verification.dispose();
  });

  testWidgets(
    'lasso resizes and rotates mixed elements across zoom and reopen',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      const title = 'Shapes and ink';
      await library.create(title: title);
      library.dispose();
      final app = _app(scratch);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.padding = const FakeViewPadding();
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _launch(tester, app);
      await _tap(tester, find.text(title));
      final controller = tester.widget<EditorScreen>(_editor).controller;
      final center = tester.getCenter(_canvas);
      List<Rect> bounds() => controller.committed.value
          .map((ink) => ink.path.getBounds())
          .toList();
      List<int?> ids() =>
          controller.committed.value.map((ink) => ink.id).toList();

      Future<void> drag(Offset from, Offset by, {bool stylus = false}) async {
        await tester.dragFrom(
          from,
          by,
          kind: stylus ? PointerDeviceKind.stylus : PointerDeviceKind.touch,
        );
        await _waitUntil(tester, () => controller.canReopen);
        await tester.pump();
        expect(controller.editError, isNull);
      }

      await drag(
        center + const Offset(-70, -25),
        const Offset(45, 10),
        stylus: true,
      );
      await drag(
        center + const Offset(170, 70),
        const Offset(24, 16),
        stylus: true,
      );
      expect(find.byTooltip('Shapes'), findsNothing);
      final rect = (center + const Offset(-14, -10)) & const Size(61, 33);
      final pen = await tester.startGesture(
        rect.topLeft,
        kind: PointerDeviceKind.stylus,
      );
      for (final point in [
        rect.topRight,
        rect.bottomRight,
        rect.bottomLeft,
        rect.topLeft,
      ]) {
        await pen.moveTo(point);
      }
      await _waitUntil(
        tester,
        () =>
            controller.preview.value.single.paint.style == PaintingStyle.stroke,
      );
      expect(ids(), [1, 2]);
      await pen.up();
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [1, 2, 3]);
      final original = bounds();

      Future<void> traceRect(Rect rect) async {
        final lasso = await tester.startGesture(
          rect.topLeft,
          kind: PointerDeviceKind.stylus,
        );
        await lasso.moveTo(rect.topRight);
        await lasso.moveTo(rect.bottomRight);
        await lasso.moveTo(rect.bottomLeft);
        await lasso.up();
        await tester.pump();
      }

      Future<void> trace(Offset corner) =>
          traceRect(corner & const Size(90, 78));

      Future<void> doubleTap(Offset at, {bool stylus = false}) async {
        final kind = stylus
            ? PointerDeviceKind.stylus
            : PointerDeviceKind.touch;
        await tester.tapAt(at, kind: kind);
        await tester.pump(const Duration(milliseconds: 70));
        await tester.tapAt(at, kind: kind);
        await tester.pump();
      }

      await _tap(tester, find.byTooltip('Lasso'));
      await trace(center + const Offset(-280, 20));
      await _waitUntil(
        tester,
        () => find.byType(LassoOverlay).evaluate().isEmpty,
      );
      expect(find.byKey(lassoSelectionKey), findsNothing);
      final corner = center + const Offset(-85, -39);
      await trace(corner);
      final selection = find.byKey(lassoSelectionKey);
      final delete = find.text('Delete');
      await _waitFor(tester, selection);
      expect(find.byIcon(Icons.rotate_right), findsOneWidget);
      for (final handle in SelectionHandle.values) {
        final widget = tester.widget<DecoratedBox>(
          find.byKey(ValueKey(handle)),
        );
        expect((widget.decoration as BoxDecoration).shape, BoxShape.circle);
      }
      expect(find.byTooltip('Clear selection'), findsNothing);
      await tester.tapAt(center + const Offset(-12, 7));
      await tester.pump();
      expect(selection, findsOneWidget);
      expect(delete, findsNothing);

      await tester.tapAt(center + const Offset(170, 70));
      await tester.pump();
      expect(selection, findsNothing);
      expect(delete, findsNothing);
      expect(bounds(), original);
      expect(controller.tool, WritingTool.lasso);

      await trace(corner);
      await _waitFor(tester, selection);
      await tester.tapAt(
        center + const Offset(-170, 0),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();
      expect(find.byKey(lassoSelectionKey), findsNothing);
      await trace(corner);
      final resize = find.byKey(const ValueKey(SelectionHandle.bottomRight));
      await _waitFor(tester, resize);
      await drag(tester.getCenter(resize), const Offset(42, 18));
      final resized = bounds();
      expect(resized[0].width, greaterThan(original[0].width));
      expect(resized[1], original[1]);
      expect(resized[2].width, greaterThan(original[2].width));
      expect(ids(), [1, 2, 3]);

      final beforePinch = tester.getCenter(resize);
      final left = await tester.startGesture(center - const Offset(95, 0));
      final right = await tester.startGesture(center + const Offset(95, 0));
      await left.moveTo(center - const Offset(135, 0));
      await right.moveTo(center + const Offset(135, 0));
      await left.up();
      await right.up();
      await tester.pump();
      expect(bounds(), resized);
      expect(tester.getCenter(resize).dx, greaterThan(beforePinch.dx));

      final rotation = tester.getCenter(
        find.byKey(const ValueKey(SelectionHandle.rotate)),
      );
      final topLeftHandle = find.byKey(const ValueKey(SelectionHandle.topLeft));
      final topLeft = tester.getCenter(topLeftHandle);
      final pivot = (topLeft + tester.getCenter(resize)) / 2;
      final arm = rotation - pivot;
      await drag(
        rotation,
        pivot + Offset(-arm.dy, arm.dx) - rotation,
        stylus: true,
      );
      final rotated = bounds();
      expect(rotated[0].height, closeTo(resized[0].width, 0.05));
      expect(rotated[1], original[1]);
      expect(rotated[2].height, closeTo(resized[2].width, 0.05));

      final rotatedFrame = Rect.fromPoints(
        tester.getCenter(topLeftHandle),
        tester.getCenter(resize),
      );
      final reselection = rotatedFrame.inflate(18);
      expect(delete, findsNothing);
      await doubleTap(rotatedFrame.center, stylus: true);
      expect(delete, findsOneWidget);
      expect(find.text('Cut'), findsOneWidget);
      await _tap(tester, find.text('Copy'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [1, 2, 3]);
      expect(selection, findsOneWidget);
      await doubleTap(center + const Offset(-180, 110));
      await _tap(tester, find.text('Paste'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [1, 2, 3, 4, 5]);
      expect(bounds()[3].height, closeTo(rotated[0].height, 0.05));
      expect(bounds()[4].height, closeTo(rotated[2].height, 0.05));
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(bounds(), rotated);

      await traceRect(reselection);
      await _waitFor(tester, selection);
      await doubleTap(rotatedFrame.center);
      expect(find.byKey(const ValueKey('shape-control-0')), findsNothing);
      await _tap(tester, find.text('Cut'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [2]);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(bounds(), rotated);

      await traceRect(reselection);
      await _waitFor(tester, selection);
      await doubleTap(rotatedFrame.center);
      await _tap(tester, delete);
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [2]);
      expect(controller.tool, WritingTool.lasso);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(ids(), [1, 2, 3]);
      expect(bounds(), rotated);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(bounds(), resized);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => controller.canReopen);
      expect(bounds(), rotated);
      await _returnToLibrary(tester);
      await _restart(tester, app);
      await _tap(tester, find.text(title));
      final reopened = tester.widget<EditorScreen>(_editor).controller;
      expect(reopened.committed.value.map((ink) => ink.id), [1, 2, 3]);
      expect(
        reopened.committed.value.map((ink) => ink.path.getBounds()),
        rotated,
      );
      await _returnToLibrary(tester);
      await _unmount(tester);
    },
  );

  testWidgets('partial eraser cuts a gap and preserves the stroke', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final book = await library.create(title: 'Eraser notebook');
    library.dispose();
    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text('Eraser notebook'));
    await _waitFor(tester, _canvas);
    final controller = tester.widget<EditorScreen>(_editor).controller;
    final center = tester.getCenter(_canvas);
    final pen = await tester.startGesture(
      center - const Offset(110, 0),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveTo(center + const Offset(110, 0));
    await pen.up();
    await _waitUntil(tester, () => controller.canReopen);
    final ink = controller.committed.value.single;
    final midpoint = ink.path.getBounds().center;
    expect(ink.path.contains(midpoint), isTrue);

    await _tap(tester, find.byTooltip('Eraser'));
    expect(find.byTooltip('Partial erase'), findsNothing);
    await _tap(tester, find.byTooltip('Eraser'));
    expect(find.byTooltip('Line style'), findsNothing);
    expect(find.byTooltip('Blue ink'), findsNothing);
    await _tap(tester, find.byTooltip('Wide width'));
    await _tap(tester, find.byTooltip('Partial erase'));
    expect(controller.width, 32);
    expect(controller.partialEraser, isTrue);
    await _tap(tester, find.byTooltip('Highlighter'));
    // Exercise native gesture messages without requiring paired hardware.
    Future<void> hold(bool pressed) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'org.rustnote/stylus',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(Platform.isIOS ? 'squeeze' : 'barrel', pressed),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await hold(true);
    expect(controller.tool, WritingTool.eraser);
    final eraser = await tester.startGesture(
      center - const Offset(0, 35),
      buttons: Platform.isIOS ? kPrimaryButton : kPrimaryStylusButton,
      kind: PointerDeviceKind.stylus,
    );
    expect(controller.tool, WritingTool.eraser);
    expect(controller.width, 32);
    await eraser.moveTo(center + const Offset(0, 35));
    await tester.pump();
    final cut = controller.eraserPreview.cut(ink)!;
    expect(cut.contains(midpoint), isTrue);
    expect(cut.getBounds().width, greaterThan(0));
    expect(ink.path.contains(midpoint), isTrue);
    expect(controller.preview.value, isEmpty);
    await eraser.up();
    expect(controller.tool, WritingTool.eraser);
    await hold(false);
    expect(controller.tool, WritingTool.highlighter);
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value.single.id, ink.id);
    expect(
      controller.committed.value.single.path.getBounds(),
      ink.path.getBounds(),
    );
    expect(controller.committed.value.single.path.contains(midpoint), isFalse);

    await _tap(tester, find.byTooltip('Undo'));
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value.single.path.contains(midpoint), isTrue);
    await _tap(tester, find.byTooltip('Redo'));
    await _waitUntil(tester, () => controller.canReopen);
    expect(controller.committed.value.single.path.contains(midpoint), isFalse);
    await _returnToLibrary(tester);
    await _unmount(tester);

    final check = await openLibraryIn(scratch.path);
    final session = await check.openNotebook(id: book.entry.id);
    final snapshot = await session.loadSnapshot();
    expect(
      snapshot.strokes.single.points.where((p) => p.breakBefore),
      hasLength(2),
    );
    final thumbnail = await check.thumbnail(id: book.entry.id);
    expect(
      thumbnail.strokes.single.points.where((p) => p.breakBefore),
      hasLength(2),
    );
    session.dispose();
    check.dispose();
  });

  testWidgets('undo and redo follow notebook order across pages and previews', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final entry = (await library.create(title: 'Notebook history')).entry;
    final session = await library.openNotebook(id: entry.id);
    await session.addPage();
    await session.addPage();
    const stroke = StrokeInput(
      width: 8,
      rgb: 0,
      opacity: 1,
      brush: InkBrush.pen,
      line: StrokeLine.fixed,
      samples: [PointerSample(x: 90, y: 120, pressure: 1, timeMs: 0)],
    );
    for (final id in [1, 2, 1]) {
      await session.commitPageStroke(pageId: id, input: stroke);
    }
    await session.setPaper(pageId: 1, paper: PagePaper.grid);
    session.dispose();
    library.dispose();

    final app = _app(scratch);
    await _launch(tester, app);
    await _tap(tester, find.text('Notebook history'));
    await _waitFor(tester, _canvas);
    final controller = tester.widget<EditorScreen>(_editor).controller;
    await controller.changePages(
      2,
      PageAction.setTemplate,
      template: PagePaper.dots,
    );
    await controller.goToPage(3);
    await tester.pumpAndSettle();

    Future<List<(int, PagePaper)>> previews() async {
      await _tap(tester, find.byTooltip('Pages'));
      await _waitFor(tester, find.byType(PageTile));
      final tiles = tester.widgetList<PageTile>(find.byType(PageTile)).toList()
        ..sort((first, second) => first.number.compareTo(second.number));
      final result = [
        for (final tile in tiles)
          await tile.load().then((page) => (page.strokes.length, page.paper)),
      ];
      await _tap(tester, find.byTooltip('Close pages'));
      return result;
    }

    Future<void> step(String label) async {
      await _tap(tester, find.byTooltip(label));
      await _waitUntil(tester, () => controller.canReopen);
      expect(controller.pageNumber, 3);
      expect(controller.committed.value, isEmpty);
    }

    expect(await previews(), [
      (2, PagePaper.grid),
      (1, PagePaper.dots),
      (0, PagePaper.grid),
    ]);
    await step('Undo');
    expect(await previews(), [
      (2, PagePaper.grid),
      (1, PagePaper.grid),
      (0, PagePaper.grid),
    ]);
    await step('Undo');
    expect(controller.paper, PagePaper.blank);
    await step('Undo');
    expect(await previews(), [
      (1, PagePaper.blank),
      (1, PagePaper.blank),
      (0, PagePaper.blank),
    ]);
    await step('Undo');
    expect(await previews(), [
      (1, PagePaper.blank),
      (0, PagePaper.blank),
      (0, PagePaper.blank),
    ]);
    await step('Undo');
    expect(controller.canUndo, isFalse);
    expect(controller.canRedo, isTrue);
    for (var count = 0; count < 5; count++) {
      await step('Redo');
    }
    expect(controller.canRedo, isFalse);
    expect(await previews(), [
      (2, PagePaper.grid),
      (1, PagePaper.dots),
      (0, PagePaper.grid),
    ]);
    await step('Undo');
    await step('Undo');
    expect(controller.canRedo, isTrue);
    expect(
      await controller.insertText(const Offset(160, 200), 'New edit', 24),
      isTrue,
    );
    expect(controller.canRedo, isFalse);
    await _returnToLibrary(tester);
    await _restart(tester, app);
    await _tap(tester, find.text('Notebook history'));
    await _waitFor(tester, _canvas);
    final reopened = tester.widget<EditorScreen>(_editor).controller;
    expect(reopened.pageNumber, 3);
    await reopened.goToPage(1);
    await tester.pumpAndSettle();
    expect(reopened.canRedo, isFalse);
    await _tap(tester, find.byTooltip('Undo'));
    await _waitUntil(tester, () => reopened.canReopen && reopened.canRedo);
    expect(reopened.pageNumber, 1);
    expect(reopened.committed.value, hasLength(2));
    expect((await reopened.loadPagePreview!(3)).strokes, isEmpty);
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  for (final hebrew in [false, true]) {
    testWidgets('pulling past the last page adds a saved page '
        '(${hebrew ? "Hebrew portrait" : "English landscape"})', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = hebrew
          ? const Size(800, 1200)
          : const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (hebrew) {
        tester.platformDispatcher.localesTestValue = const [Locale('he')];
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      }
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final created = await library.create(title: 'Pull');
      final session = await library.openNotebook(id: created.entry.id);
      await session.addPage();
      session.dispose();
      library.dispose();
      await _launch(tester, _app(scratch));
      await _tap(tester, find.text('Pull'));
      await _waitFor(tester, _canvas);
      final editor = tester.widget<EditorScreen>(_editor).controller;
      final armed = find.text(
        hebrew ? 'שחררו להוספת עמוד' : 'Release to add a page',
      );
      Future<void> toEnd() async {
        await _scrollPages(tester, 1);
        await _scrollPages(tester, 1);
        await _waitUntil(
          tester,
          () => editor.pageNumber == editor.pageCount && editor.canReopen,
        );
        await tester.pumpAndSettle();
      }

      Future<void> pull(double distance, {bool arms = false}) async {
        final finger = await tester.startGesture(tester.getCenter(_canvas));
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(Offset(0, -distance / 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await tester.pump();
        expect(armed, arms ? findsOneWidget : findsNothing);
        await finger.up();
        await tester.pumpAndSettle();
      }

      await toEnd();
      await pull(100);
      for (var i = 0; i < 3; i++) {
        await tester.fling(_canvas, const Offset(0, -240), 6000);
        await tester.pumpAndSettle();
      }
      expect(editor.pageCount, 2);
      await pull(240, arms: true);
      await _waitUntil(
        tester,
        () => editor.pageCount == 3 && editor.pageNumber == 3,
      );
      await tester.pumpAndSettle();
      expect(editor.pageError, isNull);
      expect(armed, findsNothing);
      final ids = [for (var i = 0; i < 3; i++) editor.pageIdAt(i)];
      await _returnToLibrary(
        tester,
        newNotebook: hebrew ? 'יצירת מחברת' : 'Create notebook',
      );
      await _unmount(tester);

      final check = await openLibraryIn(scratch.path);
      final backup = '${scratch.path}/pull.rustnote';
      await check.exportBackup(id: created.entry.id, destination: backup);
      final copy = await check.restoreBackup(source: backup);
      for (final id in [created.entry.id, copy.entry.id]) {
        final book = await check.openNotebook(id: id);
        expect(await book.pageIds(), ids);
        final pdf = latin1.decode(await book.exportPdf());
        expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(3));
        if (id == created.entry.id) {
          await book.deletePages(pageIds: [ids.last]);
          expect(await book.pageIds(), ids.take(2));
        }
        book.dispose();
      }
      check.dispose();
    });
  }

  testWidgets('page menu edits one sheet and preserves order on reopen', (
    tester,
  ) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final created = await library.create(title: 'Page actions');
    final session = await library.openNotebook(id: created.entry.id);
    await session.addPage();
    await session.setPaper(pageId: 1, paper: PagePaper.grid);
    session.dispose();
    library.dispose();
    await _launch(tester, _app(scratch));
    await _tap(tester, find.text('Page actions'));
    await _waitFor(tester, _canvas);
    final editor = tester.widget<EditorScreen>(_editor).controller;
    await _tap(tester, find.byTooltip('Pages'));
    Future<void> menu(String name) async {
      await _tap(tester, find.byTooltip('Page 1 options'));
      await _tap(tester, _menuItem(name));
    }

    Future<void> ready() async {
      await _waitUntil(tester, () => editor.canReopen);
      await tester.pumpAndSettle();
      expect(editor.pageError, isNull);
    }

    await menu('Set template');
    await _waitFor(tester, find.text('Applies only to page 1'));
    await _tap(tester, find.text('Dots'));
    await _tap(tester, find.text('Save'));
    await ready();
    expect(editor.paper, PagePaper.dots);
    expect((await editor.loadPagePreview!(2)).paper, PagePaper.grid);
    await menu('Duplicate');
    await ready();
    expect(editor.pageIdAt(1), 3);
    expect((await editor.loadPagePreview!(3)).paper, PagePaper.dots);
    await menu('Clear page');
    await _tap(tester, find.text('Clear'));
    await ready();
    await menu('Delete');
    await _tap(tester, find.text('Delete'));
    await ready();
    expect(editor.page.id, 3);
    await menu('Add page');
    await ready();
    expect(editor.pageIdAt(1), 4);
    await menu('Move page');
    await _tap(tester, find.text('Before page 3'));
    await _tap(tester, find.text('Move'));
    await ready();
    expect(editor.pageNumber, 2);
    await _tap(tester, find.byTooltip('Close pages'));
    await _returnToLibrary(tester);
    await _unmount(tester);
    final check = await openLibraryIn(scratch.path);
    final reopened = await check.openNotebook(id: created.entry.id);
    expect(await reopened.pageIds(), [4, 3, 2]);
    expect((await reopened.loadPage(pageId: 3)).paper, PagePaper.dots);
    reopened.dispose();
    check.dispose();
  });

  testWidgets('page grid moves and deletes selections across layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    final created = await library.create(title: 'Page grid');
    final session = await library.openNotebook(id: created.entry.id);
    final pdfByPage = <int, List<int>>{};
    for (var id = 1; id <= 6; id++) {
      if (id > 1) await session.addPage();
      await session.commitPageStroke(
        pageId: id,
        input: StrokeInput(
          width: 5,
          rgb: 0x102030 + id,
          opacity: 1,
          brush: InkBrush.pen,
          line: StrokeLine.fixed,
          samples: [
            PointerSample(x: 100, y: id * 50, pressure: 1, timeMs: 0),
            PointerSample(x: 200, y: id * 50, pressure: 1, timeMs: 10),
          ],
        ),
      );
      pdfByPage[id] = await session.exportPdf(pageId: id);
    }
    session.dispose();
    library.dispose();

    await _launch(tester, _app(scratch));
    await _tap(tester, find.text('Page grid'));
    await _waitFor(tester, _canvas);
    final editor = tester.widget<EditorScreen>(_editor).controller;
    List<int> pageIds() => List.generate(editor.pageCount, editor.pageIdAt);
    Finder tile(int number) => find.bySemanticsLabel('Open page $number');
    Finder select(int number) => find.bySemanticsLabel('Select page $number');
    Offset center(int number) => tester.getCenter(tile(number));
    Finder selected(int number) =>
        find.bySemanticsLabel('Deselect page $number');
    final feedback = find.byKey(const ValueKey('page-drag-feedback'));

    void expectFeedback(List<int> numbers) {
      final thumbnails = find.descendant(
        of: feedback,
        matching: find.byType(PageTile),
      );
      expect(
        tester.widgetList<PageTile>(thumbnails).map((tile) => tile.number),
        unorderedEquals(numbers),
      );
    }

    Future<void> dragPage(
      Finder source,
      Offset destination, {
      VoidCallback? whileDragging,
      Offset? cancelAt,
    }) async {
      final start = tester.getCenter(source);
      final drag = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 650));
      for (var step = 1; step <= 12; step++) {
        await drag.moveTo(Offset.lerp(start, destination, step / 12)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      if (whileDragging != null) {
        await tester.pumpAndSettle();
        whileDragging();
      }
      if (cancelAt != null) {
        await drag.moveTo(cancelAt);
        await tester.pumpAndSettle();
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(feedback, findsNothing);
    }

    Future<void> tapTile(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await _tap(tester, finder);
    }

    final pagesButton = find.byTooltip('Pages');
    final templateButton = find.byTooltip('Paper template');
    _expectPageActions(tester, canvas: false);
    await _tap(tester, templateButton);
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    final dialogSurface = find
        .descendant(of: dialog, matching: find.byType(Material))
        .first;
    final templateBounds = tester.getRect(dialogSurface);
    await _tap(tester, find.byType(CloseButton));

    await tester.tap(pagesButton);
    await _waitFor(tester, find.byType(PageTile));
    // Inspect the first grid frame, before waiting for the transition to finish.
    final previews = find.descendant(
      of: find.byType(PageTile),
      matching: find.byType(RawImage),
    );
    expect(previews, findsNWidgets(6));
    expect(
      tester
          .widgetList<RawImage>(previews)
          .every((image) => image.image != null),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    final pageBounds = tester.getRect(dialogSurface);
    expect(pageBounds.center.dx, closeTo(templateBounds.center.dx, 1));
    expect(pageBounds.center.dy, closeTo(templateBounds.center.dy, 1));
    expect(pageBounds.left, greaterThanOrEqualTo(20));
    expect(pageBounds.width, lessThan(800));
    expect(pageBounds.height, lessThan(1200));
    expect(center(1).dy, center(3).dy);
    expect(center(4).dy, greaterThan(center(1).dy));
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(center(1).dy, center(4).dy);
    expect(tester.getSize(dialogSurface).width, lessThanOrEqualTo(1040));

    final secondPosition = center(2);
    final thirdPosition = center(3);
    await dragPage(
      tile(2),
      thirdPosition + const Offset(25, 0),
      whileDragging: () {
        expectFeedback([2]);
        expect(tester.getCenter(feedback).dx, greaterThan(secondPosition.dx));
        expect(center(3).dx, closeTo(secondPosition.dx, 1));
        expect(pageIds(), [1, 2, 3, 4, 5, 6]);
      },
    );
    await _waitUntil(tester, () => editor.canReopen && editor.pageIdAt(1) == 3);
    expect(pageIds(), [1, 3, 2, 4, 5, 6]);

    await _tap(tester, find.byTooltip('Select pages'));
    // Select out of order to verify that dragging follows document order.
    await _tap(tester, select(4));
    await _tap(tester, select(3));
    expect(find.text('Move'), findsNothing);
    final firstPosition = tester.getCenter(select(1));
    final positions = [
      for (var number = 1; number <= 4; number++)
        tester.getCenter(number < 3 ? select(number) : selected(number)),
    ];
    final groupDestination = firstPosition - const Offset(25, 0);
    void expectGroupPreview() {
      expectFeedback([3, 4]);
      expect(tester.getCenter(selected(3)).dx, closeTo(positions[0].dx, 1));
      expect(tester.getCenter(selected(4)).dx, closeTo(positions[1].dx, 1));
      expect(tester.getCenter(select(1)).dx, closeTo(positions[2].dx, 1));
      expect(tester.getCenter(select(2)).dx, closeTo(positions[3].dx, 1));
      expect(pageIds(), [1, 3, 2, 4, 5, 6]);
    }

    await dragPage(
      selected(4),
      groupDestination,
      whileDragging: expectGroupPreview,
      cancelAt: Offset(tester.getRect(dialog).center.dx, 8),
    );
    expect(pageIds(), [1, 3, 2, 4, 5, 6]);
    expect(tester.getCenter(selected(3)).dx, closeTo(positions[2].dx, 1));
    expect(tester.getCenter(selected(4)).dx, closeTo(positions[3].dx, 1));

    await dragPage(
      selected(4),
      groupDestination,
      whileDragging: expectGroupPreview,
    );
    await _waitUntil(tester, () => editor.canReopen && editor.pageIdAt(0) == 2);
    expect(pageIds(), [2, 4, 1, 3, 5, 6]);
    expect(editor.page.id, 1);

    expect(find.byTooltip('Cancel selection'), findsNothing);
    await _tap(tester, find.byTooltip('Select pages'));
    for (var number = 1; number <= 6; number++) {
      await tapTile(select(number));
    }
    final deleteButton = find.ancestor(
      of: find.text('Delete'),
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(tester.widget<OutlinedButton>(deleteButton).onPressed, isNull);
    expect(pageIds(), [2, 4, 1, 3, 5, 6]);
    for (final number in [6, 5, 3, 1]) {
      await tapTile(selected(number));
    }
    await _tap(tester, find.text('Delete'));
    await _waitFor(tester, find.text('Delete 2 pages?'));
    await _tap(tester, find.text('Cancel'));
    expect(pageIds(), [2, 4, 1, 3, 5, 6]);
    await _tap(tester, find.text('Delete'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    await _waitUntil(tester, () => editor.canReopen && editor.pageCount == 4);
    expect(pageIds(), [2, 1, 5, 6]);
    await _tap(tester, find.byTooltip('Close pages'));
    _expectPageActions(tester, canvas: false);

    binding.platformDispatcher.localesTestValue = const [Locale('he')];
    tester.view.physicalSize = const Size(800, 1200);
    await tester.pumpAndSettle();
    _expectPageActions(tester, canvas: false);
    await _tap(tester, find.byTooltip('עמודים'));
    final first = find.bySemanticsLabel('פתיחת עמוד 1');
    final second = find.bySemanticsLabel('פתיחת עמוד 2');
    final third = find.bySemanticsLabel('פתיחת עמוד 3');
    expect(Directionality.of(tester.element(first)), TextDirection.rtl);
    expect(
      tester.getCenter(first).dx,
      greaterThan(tester.getCenter(second).dx),
    );
    await dragPage(third, tester.getCenter(second) + const Offset(25, 0));
    await _waitUntil(tester, () => editor.canReopen && editor.pageIdAt(1) == 5);
    const remaining = [2, 5, 1, 6];
    expect(pageIds(), remaining);
    await _tap(tester, second);
    await _waitUntil(tester, () => editor.canReopen && editor.page.id == 5);
    await _returnToLibrary(tester, newNotebook: 'יצירת מחברת');
    await _unmount(tester);

    final check = await openLibraryIn(scratch.path);
    final reopened = await check.openNotebook(id: created.entry.id);
    expect(await reopened.pageIds(), remaining);
    for (final id in remaining) {
      expect(await reopened.exportPdf(pageId: id), pdfByPage[id]);
    }
    final backup = File('${scratch.path}/grid.rustnote');
    await reopened.exportNote(destination: backup.path);
    final lines = const LineSplitter()
        .convert(utf8.decode(gzip.decode(await backup.readAsBytes())))
        .map(jsonDecode)
        .toList();
    final pages = lines.first['manifest']['pages'] as List<dynamic>;
    expect(pages.map((page) => page['id']), remaining);
    expect(lines.skip(1).map((stroke) => stroke['style']['rgb']), [
      for (final id in remaining) 0x102030 + id,
    ]);
    reopened.dispose();
    check.dispose();
  });

  testWidgets(
    'opening a document creates an independent notebook on launch and while editing',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final source = await library.create(title: 'Source');
      final book = await library.openNotebook(id: source.entry.id);
      await book.addPage();
      final pdf = await book.exportPdf();
      book.dispose();
      library.dispose();
      const channel = MethodChannel('org.rustnote/inbox');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? incoming = 'Lecture.pdf';
      messenger.setMockMethodCallHandler(channel, (call) async {
        final name = incoming;
        if (name == null) return null;
        incoming = null;
        final file = await File('${call.arguments}/source.pdf')
            .writeAsBytes(pdf);
        return {'name': name, 'path': file.path};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(_app(scratch));
      await _waitUntil(
        tester,
        () => _editor.evaluate().isNotEmpty,
        attempts: 800,
      );
      await tester.pumpAndSettle();
      final first = tester.widget<EditorScreen>(_editor).controller;
      expect(first.page.title, 'Lecture');
      expect(first.pageCount, 2);
      expect(first.committed.value, hasLength(1));
      first.selectColor(0x3364c2);
      incoming = 'Second.PDF';
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('available'),
        ),
        (_) {},
      );
      await _waitUntil(
        tester,
        () => tester
            .widgetList<EditorScreen>(_editor)
            .any((w) => w.controller.page.title == 'Second'),
        attempts: 800,
      );
      await tester.pumpAndSettle();
      final second = tester.widget<EditorScreen>(_editor).controller;
      expect(second.color, 0x3364c2);
      second.selectColor(0xc04968);
      second.selectSlot(2);
      await _tap(tester, find.byTooltip('Back'));
      expect(tester.widget<EditorScreen>(_editor).controller, same(first));
      expect(first.color, 0xc04968);
      expect(first.width, 6);
      await _returnToLibrary(tester);
      await _unmount(tester);
      final reopened = await openLibraryIn(scratch.path);
      expect(
        (await reopened.workspace()).notebooks.map((b) => b.title),
        unorderedEquals(['Source', 'Lecture', 'Second']),
      );
      reopened.dispose();
    },
  );

  testWidgets(
    'imports slides and PDF pages, annotates and restores selected pages',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final created = await library.create(title: 'Import sample');
      final book = await library.openNotebook(id: created.entry.id);
      await book.addPage();
      await book.setPaper(pageId: 1, paper: PagePaper.grid);
      await book.commitPageStroke(
        pageId: 1,
        input: const StrokeInput(
          width: 24,
          rgb: 0xff0000,
          opacity: 1,
          brush: InkBrush.pen,
          line: StrokeLine.fixed,
          samples: [
            PointerSample(x: 680, y: 975, pressure: 1, timeMs: 0),
            PointerSample(x: 750, y: 975, pressure: 1, timeMs: 10),
          ],
        ),
      );
      final pdf = await File('${scratch.path}/sample.pdf')
          .writeAsBytes(await book.exportPdf());
      final pptx = await File('${scratch.path}/sample.pptx').writeAsBytes(
        writePptx(
          ppt.Presentation(
            slides: [
              for (final i in [1, 2])
                ppt.Slide(
                  id: ppt.SlideId(255 + i),
                  background: ppt.FillBackground(
                    SolidFill(ppt.ColorRef.rgb(ppt.Rgba(100 * i, 50, 100))),
                  ),
                ),
            ],
          ),
        ),
      );
      // Exercise the renderer and archive together without a toolbar picker.
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      Future<void> append(File file, {bool damaged = false}) async {
        final context = tester.element(find.byType(Scaffold));
        var done = false;
        final render = renderDocument(context, XFile(file.path), 256, (
          paths,
        ) async {
          await book.importPages(paths: paths);
        });
        final checked = expectLater(
          render,
          damaged ? throwsA(anything) : completes,
        ).whenComplete(() => done = true);
        await _waitUntil(tester, () => done, attempts: 1000);
        await checked;
      }

      await append(
        await File('${scratch.path}/bad.pptx').writeAsString('broken'),
        damaged: true,
      );
      expect(await book.pageIds(), [1, 2]);
      await append(pdf);
      await append(pptx);
      book.dispose();
      library.dispose();
      await _launch(tester, _app(scratch));
      await _tap(tester, find.text('Import sample'));
      await _waitFor(tester, _canvas);
      final editor = tester.widget<EditorScreen>(_editor).controller;
      await editor.goToPage(3);
      await tester.pumpAndSettle();
      expect(editor.pageNumber, 3);
      expect(editor.page.size.aspectRatio, closeTo(.75, .01));
      expect(
        await editor.insertText(const Offset(100, 100), 'PDF ink', 20),
        isTrue,
      );
      final originalText = editor.committed.value.last.media!;
      expect(originalText.label, 'PDF ink');
      await editor.goToPage(5);
      await tester.pumpAndSettle();
      expect(editor.pageNumber, 5);
      expect(editor.page.size.aspectRatio, greaterThan(1));
      expect(
        await editor.insertText(const Offset(100, 100), 'Slide ink', 20),
        isTrue,
      );
      await _returnToLibrary(tester);
      await _unmount(tester);
      final check = await openLibraryIn(scratch.path);
      final reopened = await check.openNotebook(id: created.entry.id);
      expect(await reopened.pageIds(), [1, 2, 3, 4, 5, 6]);
      final savedText = (await reopened.loadPage(pageId: 3))
          .strokes
          .last
          .media!;
      expect(savedText.label, 'PDF ink');
      expect(savedText.width, originalText.width);
      expect(savedText.height, originalText.height);
      Future<List<int>> pixel(int id, double x, double y) async {
        final page = await reopened.loadPage(pageId: id);
        final media = page.strokes.first.media!;
        expect(media.width, page.width);
        expect(media.height, page.height);
        final image = await decodeImageFromList(media.png!);
        try {
          final data = (await image.toByteData())!;
          final offset =
              ((image.height * y).floor() * image.width +
                  (image.width * x).floor()) *
              4;
          return [for (var i = 0; i < 3; i++) data.getUint8(offset + i)];
        } finally {
          image.dispose();
        }
      }

      final bottom = await pixel(3, 715 / 768, 975 / 1024);
      expect(bottom.first, greaterThan(220));
      expect(bottom[1], lessThan(40));
      for (final i in [1, 2]) {
        final color = await pixel(4 + i, .5, .5);
        expect(color.first, closeTo(100 * i, 2));
      }
      final path = '${scratch.path}/selected.rustnote';
      await reopened.shareNote(destination: path, ids: [6, 3, 5]);
      final restored = await check.openNotebook(
        id: (await check.restoreBackup(source: path)).entry.id,
      );
      expect(await restored.pageIds(), [3, 5, 6]);
      for (final id in [3, 5, 6]) {
        expect(
          (await restored.loadPage(pageId: id)).strokes,
          hasLength(id == 6 ? 1 : 2),
        );
      }
      expect(
        await restored.exportPdf(),
        orderedEquals(await reopened.sharePdf(ids: [3, 5, 6])),
      );
      restored.dispose();
      reopened.dispose();
      check.dispose();

      final selector = FileSelectorPlatform.instance;
      final picker = _FilePicker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = selector);
      await _launch(tester, _app(scratch));
      for (final file in [pdf, pptx]) {
        picker.selection = file;
        await _pickImport(tester);
        await _waitUntil(
          tester,
          () => _editor.evaluate().isNotEmpty,
          attempts: 800,
        );
        await tester.pumpAndSettle();
        final imported = tester.widget<EditorScreen>(_editor).controller;
        expect(imported.page.title, 'sample');
        expect(imported.pageCount, 2);
        expect(imported.committed.value, hasLength(1));
        await _returnToLibrary(tester);
      }
      await _unmount(tester);
    },
  );

  testWidgets(
    'imported PDF pages stay fixed while lasso transforms their overlays',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final source = await library.create(title: 'Source pages');
      final book = await library.openNotebook(id: source.entry.id);
      await book.addPage();
      const colors = [0xff0000, 0x0000ff];
      for (final (index, color) in colors.indexed) {
        await book.commitPageStroke(
          pageId: index + 1,
          input: StrokeInput(
            width: 40,
            rgb: color,
            opacity: 1,
            brush: InkBrush.pen,
            line: StrokeLine.fixed,
            samples: const [
              PointerSample(x: 50, y: 128, pressure: 1, timeMs: 0),
              PointerSample(x: 180, y: 128, pressure: 1, timeMs: 10),
            ],
          ),
        );
      }
      final sourcePdf = await File('${scratch.path}/source.pdf')
          .writeAsBytes(await book.exportPdf());
      book.dispose();
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      late ImportedDocument imported;
      await renderDocument(context, XFile(sourcePdf.path), 2, (paths) async {
        imported = await library.importDocument(
          title: 'Fixed pages',
          paths: paths,
        );
      });
      final ids = await imported.session.pageIds();
      final original = [
        for (final id in ids)
          (await imported.session.loadPage(pageId: id)).strokes.single.media!,
      ];
      imported.session.dispose();
      library.dispose();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.padding = const FakeViewPadding();
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _app(scratch);
      final selection = find.byKey(lassoSelectionKey);
      Offset getCenter() => tester.getCenter(_canvas);
      Future<void> open() async {
        await _tap(tester, find.text('Fixed pages'));
        await _waitFor(tester, _canvas);
      }

      Future<void> trace(Rect rect, {required bool box}) async {
        final pen = await tester.startGesture(
          rect.topLeft,
          kind: PointerDeviceKind.stylus,
        );
        if (!box) {
          await pen.moveTo(rect.topRight);
          await pen.moveTo(rect.bottomRight);
        }
        await pen.moveTo(box ? rect.bottomRight : rect.bottomLeft);
        await pen.up();
        await tester.pump();
        await _waitUntil(
          tester,
          () =>
              find.byType(LassoOverlay).evaluate().isEmpty ||
              selection.evaluate().isNotEmpty,
        );
      }

      Future<void> checkFixedPage() async {
        await tester.tapAt(getCenter());
        await tester.pumpAndSettle();
        expect(selection, findsNothing);
        await _tap(tester, find.byTooltip('Lasso'));
        for (final mode in ['Free', 'Box']) {
          await _tap(tester, find.byTooltip('Lasso'));
          await _tap(tester, find.text(mode).hitTestable());
          final controller = tester.widget<EditorScreen>(_editor).controller;
          expect(controller.boxSelection, mode == 'Box');
          await trace(
            Rect.fromCenter(center: getCenter(), width: 120, height: 90),
            box: mode == 'Box',
          );
          expect(selection, findsNothing);
          expect(find.byIcon(Icons.rotate_right), findsNothing);
        }
      }

      await _launch(tester, app);
      await open();
      final editor = tester.widget<EditorScreen>(_editor).controller;
      await checkFixedPage();
      expect(editor.canUndo, isFalse);
      expect(editor.canRedo, isFalse);
      await editor.goToPage(2);
      await tester.pumpAndSettle();
      expect(editor.pageNumber, 2);
      await _tap(tester, find.byTooltip('Pen'));
      await checkFixedPage();
      await editor.goToPage(1);
      await tester.pumpAndSettle();
      expect(editor.pageNumber, 1);
      await _tap(tester, find.byTooltip('Pen'));

      final center = getCenter();
      await tester.dragFrom(
        center + const Offset(-170, -40),
        const Offset(35, 20),
        kind: PointerDeviceKind.stylus,
      );
      await _waitUntil(tester, () => editor.committed.value.length == 2);
      // History belongs to the notebook: undo the page-one overlay while
      // page two remains visible, then redo it without moving the viewport.
      await editor.goToPage(2);
      await tester.pumpAndSettle();
      expect(editor.canUndo, isTrue);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => editor.canReopen && editor.canRedo);
      expect(editor.canUndo, isFalse);
      expect(editor.pageNumber, 2);
      expect(editor.committed.value.single.media?.fixed, isTrue);
      expect(editor.canRedo, isTrue);
      await editor.goToPage(1);
      await tester.pumpAndSettle();
      expect(editor.committed.value, hasLength(1));
      await editor.goToPage(2);
      await tester.pumpAndSettle();
      expect(editor.canRedo, isTrue);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => editor.canReopen && !editor.canRedo);
      expect(editor.pageNumber, 2);
      expect(editor.committed.value.single.media?.fixed, isTrue);
      await editor.goToPage(1);
      await tester.pumpAndSettle();
      expect(editor.committed.value, hasLength(2));
      final placement = tester
          .state<WritingCanvasState>(find.byType(WritingCanvas))
          .photoPlacement!;
      await editor.insertImage(placement.center, original[1].png!);
      await _waitUntil(tester, () => editor.committed.value.length == 3);
      expect(editor.committed.value.last.media?.fixed, isFalse);
      await tester.pumpAndSettle();
      await tester.tapAt(center);
      await _waitFor(tester, selection);
      await tester.tapAt(center + const Offset(195, 90));
      await tester.pumpAndSettle();
      expect(selection, findsNothing);

      final rect = (center + const Offset(130, 35)) & const Size(54, 32);
      final pen = await tester.startGesture(
        rect.topLeft,
        kind: PointerDeviceKind.stylus,
      );
      for (final corner in [
        rect.topRight,
        rect.bottomRight,
        rect.bottomLeft,
        rect.topLeft,
      ]) {
        await pen.moveTo(corner);
      }
      await _waitUntil(
        tester,
        () => editor.preview.value.single.paint.style == PaintingStyle.stroke,
      );
      await pen.up();
      await _waitUntil(tester, () => editor.committed.value.length == 4);
      final overlays = editor.committed.value
          .skip(1)
          .map((mark) => mark.bounds)
          .toList();

      await _tap(tester, find.byTooltip('Lasso'));
      await trace(
        Rect.fromCenter(center: center, width: 410, height: 245),
        box: true,
      );
      await _waitFor(tester, selection);
      final resize = find.byKey(const ValueKey(SelectionHandle.bottomRight));
      final rotate = find.byKey(const ValueKey(SelectionHandle.rotate));
      await tester.dragFrom(tester.getCenter(resize), const Offset(25, 20));
      await _waitUntil(tester, () => editor.canReopen);
      final resized = editor.committed.value
          .skip(1)
          .map((mark) => mark.bounds)
          .toList();
      for (var i = 0; i < overlays.length; i++) {
        expect(resized[i].width, greaterThan(overlays[i].width));
      }
      final topLeft = find.byKey(const ValueKey(SelectionHandle.topLeft));
      final pivot = (tester.getCenter(topLeft) + tester.getCenter(resize)) / 2;
      final arm = tester.getCenter(rotate) - pivot;
      await tester.dragFrom(
        tester.getCenter(rotate),
        Offset(-arm.dy, arm.dx) - arm,
      );
      await _waitUntil(tester, () => editor.canReopen);
      final rotated = editor.committed.value
          .skip(1)
          .map((mark) => mark.bounds)
          .toList();
      for (var i = 0; i < overlays.length; i++) {
        expect(rotated[i].height, closeTo(resized[i].width, .05));
      }

      await _returnToLibrary(tester);
      await _restart(tester, app);
      await open();
      final reopened = tester.widget<EditorScreen>(_editor).controller;
      expect(
        reopened.committed.value.skip(1).map((mark) => mark.bounds),
        rotated,
      );
      await reopened.goToPage(2);
      await tester.pumpAndSettle();
      await checkFixedPage();
      // Reopened source images remain visible after exhausting all overlay edits.
      for (var count = 0; count < 5; count++) {
        expect(reopened.canUndo, isTrue);
        await _tap(tester, find.byTooltip('Undo'));
        await _waitUntil(tester, () => reopened.canReopen);
        expect(reopened.pageNumber, 2);
        expect(reopened.committed.value.single.media?.fixed, isTrue);
      }
      expect(reopened.canUndo, isFalse);
      expect(
        (await reopened.loadPagePreview!(ids.first))
            .strokes
            .single
            .media
            ?.fixed,
        isTrue,
      );
      for (var count = 0; count < 5; count++) {
        expect(reopened.canRedo, isTrue);
        await _tap(tester, find.byTooltip('Redo'));
        await _waitUntil(tester, () => reopened.canReopen);
      }
      expect(reopened.canRedo, isFalse);
      await _returnToLibrary(tester);
      await _unmount(tester);

      final check = await openLibraryIn(scratch.path);
      final saved = await check.openNotebook(id: imported.id);
      expect(await saved.pageIds(), ids);
      for (final (index, id) in ids.indexed) {
        final media = (await saved.loadPage(pageId: id)).strokes.first.media!;
        expect(media.transform, original[index].transform);
        expect(media.png, orderedEquals(original[index].png!));
      }
      final exported = await File('${scratch.path}/exported.pdf')
          .writeAsBytes(await saved.exportPdf());
      saved.dispose();
      check.dispose();
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await renderDocument(
        tester.element(find.byType(Scaffold)),
        XFile(exported.path),
        2,
        (paths) async {
          expect(paths, hasLength(2));
          for (final (index, path) in paths.indexed) {
            final image = await decodeImageFromList(
              await File(path.path).readAsBytes(),
            );
            try {
              final pixels = (await image.toByteData())!;
              final offset =
                  ((image.height ~/ 8) * image.width +
                      (image.width * 120 ~/ 768)) *
                  4;
              expect(pixels.getUint8(offset), closeTo(colors[index] >> 16, 5));
              expect(
                pixels.getUint8(offset + 2),
                closeTo(colors[index] & 255, 5),
              );
            } finally {
              image.dispose();
            }
          }
        },
      );
      await _unmount(tester);
    },
  );

  testWidgets('preserves mixed PDF sheets through annotation and restore', (
    tester,
  ) async {
    final scratch = await _scratch();
    // All three sheets contain the same square. The last also exercises /Rotate.
    const content = '0 0 1 rg 30 30 60 60 re f\n';
    final objects = [
      '<< /Type /Catalog /Pages 2 0 R >>',
      '<< /Type /Pages /Count 3 /Kids [3 0 R 4 0 R 5 0 R] >>',
      for (final box in [
        '/MediaBox [0 0 300 450]',
        '/MediaBox [0 0 612 920] /CropBox [5 10 605.5 910.25]',
        '/MediaBox [0 0 240 360] /Rotate 90',
      ])
        '<< /Type /Page /Parent 2 0 R $box /Resources << >> /Contents 6 0 R >>',
      '<< /Length ${content.length} >>\nstream\n${content}endstream',
    ];
    final pdf = StringBuffer('%PDF-1.4\n');
    final offsets = [0];
    for (final (index, object) in objects.indexed) {
      offsets.add(pdf.length);
      pdf.write('${index + 1} 0 obj\n$object\nendobj\n');
    }
    final start = pdf.length;
    pdf.write('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
    for (final offset in offsets.skip(1)) {
      pdf.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
    }
    pdf.write(
      'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n',
    );
    final file = await File('${scratch.path}/sizes.pdf')
        .writeAsString(pdf.toString());
    final library = await openLibraryIn(scratch.path);
    addTearDown(library.dispose);
    final staged = await renderPdfPages(file, scratch, 3);
    final imported = await library.importDocument(
      title: 'PDF sizes',
      paths: staged,
    );
    final ids = await imported.session.pageIds();
    const sizes = [Size(300, 450), Size(600.5, 900.25), Size(360, 240)];
    await imported.session.commitPageStroke(
      pageId: ids.last,
      input: StrokeInput(
        width: 2,
        rgb: 0x009900,
        opacity: 1,
        brush: InkBrush.pen,
        line: StrokeLine.fixed,
        samples: const [PointerSample(x: 140, y: 120, pressure: 1, timeMs: 0)],
      ),
    );
    final archive = '${scratch.path}/mixed.rustnote';
    await imported.session.shareNote(destination: archive, ids: ids);
    imported.session.dispose();
    final restored = await library.restoreBackup(source: archive);
    for (final id in [imported.id, restored.entry.id]) {
      final book = await library.openNotebook(id: id);
      for (final (index, pageId) in (await book.pageIds()).indexed) {
        final page = await book.loadPage(pageId: pageId);
        final preview = await book.previewPage(pageId: pageId);
        expect(Size(page.width, page.height), sizes[index]);
        expect(Size(preview.width, preview.height), sizes[index]);
        expect(preview.strokes.length, index == 2 ? 2 : 1);
        final image = page.strokes.first.media!;
        expect(image.fixed, isTrue);
        expect(Size(image.width, image.height), sizes[index]);
      }
      final exported = await File('${scratch.path}/roundtrip.pdf')
          .writeAsBytes(await book.exportPdf());
      final rendered = await renderPdfPages(exported, scratch, 3);
      for (final (index, raster) in rendered.indexed) {
        expect(Size(raster.points!.width, raster.points!.height), sizes[index]);
        final image = await decodeImageFromList(
          await File(raster.path).readAsBytes(),
        );
        try {
          final pixels = (await image.toByteData())!;
          var minX = image.width, maxX = -1, minY = image.height, maxY = -1;
          for (var y = 0; y < image.height; y += 3) {
            for (var x = 0; x < image.width; x += 3) {
              final offset = 4 * (image.width * y + x);
              if (pixels.getUint8(offset) < 30 &&
                  pixels.getUint8(offset + 2) > 225) {
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
              }
            }
          }
          expect(
            (maxX - minX) * sizes[index].width / image.width,
            closeTo(60, 3),
          );
          expect(
            (maxY - minY) * sizes[index].height / image.height,
            closeTo(60, 3),
          );
        } finally {
          image.dispose();
        }
      }
      book.dispose();
    }
  });

  testWidgets('matches committed ink in native PDF rendering', (tester) async {
    final scratch = await _scratch();
    final library = await openLibraryIn(scratch.path);
    addTearDown(library.dispose);
    final entry = await library.create(title: 'Ink comparison source');
    final source = await library.openNotebook(id: entry.entry.id);
    await source.addPage();
    await source.addPage();
    final ids = await source.pageIds();
    for (final (index, id) in ids.indexed) {
      await source.commitText(
        pageId: id,
        position: const EraserPoint(x: 32, y: 16),
        text: 'Source page ${index + 1}',
        size: 14,
        rgb: 0x141414,
      );
      await source.commitPageStroke(
        pageId: id,
        input: StrokeInput(
          width: 12,
          rgb: [0xec2340, 0x1ba438, 0x2016d6][index],
          opacity: 1,
          brush: InkBrush.pen,
          line: StrokeLine.fixed,
          samples: const [PointerSample(x: 200, y: 24, pressure: 1, timeMs: 0)],
        ),
      );
    }

    Future<List<DocumentPageInput>> rasterize(Uint8List pdf) async {
      final directory = await scratch.createTemp('rn219-');
      final file = await File('${directory.path}/sample.pdf').writeAsBytes(pdf);
      return renderPdfPages(file, directory, 3);
    }

    final imported = await library.importDocument(
      title: 'Ink comparison',
      paths: await rasterize(await source.exportPdf()),
    );
    source.dispose();
    final book = imported.session;
    addTearDown(book.dispose);
    final pages = await book.pageIds();
    final annotationPage = pages.last;
    final rows = [
      (InkBrush.pen, StrokeLine.fixed, .7, 0x1537ba, 1.0),
      (InkBrush.pen, StrokeLine.variable, 2.4, 0xa11932, 1.0),
      (InkBrush.fountain, StrokeLine.fixed, 4.5, 0x11623d, 1.0),
      (InkBrush.pencil, StrokeLine.fixed, 6.0, 0xe52b95, .65),
      (InkBrush.highlighter, StrokeLine.fixed, 10.0, 0xc335ac, .4),
      (InkBrush.pen, StrokeLine.dotted, 1.25, 0x1537ba, 1.0),
      (InkBrush.pencil, StrokeLine.variable, 5.0, 0x6235c7, .55),
      (InkBrush.pencil, StrokeLine.dotted, 4.0, 0x176a39, .65),
    ];
    for (final (index, (brush, line, width, rgb, opacity)) in rows.indexed) {
      await book.commitPageStroke(
        pageId: annotationPage,
        input: StrokeInput(
          width: width,
          rgb: rgb,
          opacity: opacity,
          brush: brush,
          line: line,
          samples: [
            for (var i = 0; i <= 192; i++)
              PointerSample(
                x: 24 + i * .96 + 6 * math.sin(i / 8),
                y: 47 + 27.0 * index + 8 * math.sin(i / 5),
                pressure: .5 + .5 * math.sin(i / 9),
                timeMs: 5 * i,
              ),
          ],
        ),
      );
    }
    final snapshot = await book.loadPage(pageId: annotationPage);
    final marks = snapshot.strokes.map(InkPath.committed).toList();
    final current = await book.exportPdf(pageId: annotationPage);
    final selected = await rasterize(
      await book.sharePdf(ids: [pages.last, pages.first]),
    );
    final all = await rasterize(await book.exportPdf());
    final single = await rasterize(current);
    expect(selected, hasLength(2));
    expect(all, hasLength(3));
    expect(single, hasLength(1));
    for (final (path, index) in [
      (selected.first, 0),
      (selected.last, 2),
      for (final (i, path) in all.indexed) (path, i),
    ]) {
      final image = await decodeImageFromList(
        await File(path.path).readAsBytes(),
      );
      final pixels = (await image.toByteData())!;
      final offset =
          ((24 * image.height ~/ 1024) * image.width +
              200 * image.width ~/ 768) *
          4;
      const colors = [0xec2340, 0x1ba438, 0x2016d6];
      for (var channel = 0; channel < 3; channel++) {
        expect(
          pixels.getUint8(offset + channel),
          closeTo(colors[index] >> (16 - 8 * channel) & 255, 4),
        );
      }
      image.dispose();
    }
    expect(
      await File(selected.last.path).readAsBytes(),
      await File(single.single.path).readAsBytes(),
    );
    expect(
      await File(all.last.path).readAsBytes(),
      await File(single.single.path).readAsBytes(),
    );

    // Keep PDF object offsets intact while asking both native PDF engines
    // to render the top-left 256 × 256 points at higher magnification.
    final box =
        '/MediaBox [0 0 ${snapshot.width.toStringAsFixed(3)} '
        '${snapshot.height.toStringAsFixed(3)}]';
    final enlarged = Uint8List.fromList(current);
    final boxStart = latin1.decode(current).indexOf(box);
    expect(boxStart, greaterThan(0));
    enlarged.setRange(
      boxStart,
      boxStart + box.length,
      ascii.encode(
        '/MediaBox [0 ${snapshot.height - 256} 256 ${snapshot.height}]'
            .padRight(box.length),
      ),
    );

    final backdrop = await decodeImageFromList(marks.first.png!);
    try {
      for (final (path, pageWidth, pageHeight) in [
        (single.single, snapshot.width, snapshot.height),
        ((await rasterize(enlarged)).single, 256.0, 256.0),
      ]) {
        final rendered = await decodeImageFromList(
          await File(path.path).readAsBytes(),
        );
        final recorder = PictureRecorder();
        final scale = rendered.height / pageHeight;
        final canvas = Canvas(recorder)
          ..scale(rendered.width / pageWidth, scale);
        marks.first.draw(canvas, {marks.first.id!: backdrop});
        for (final mark in marks.skip(1)) {
          mark.draw(canvas, const {});
        }
        final picture = recorder.endRecording();
        final reference = await picture.toImage(
          rendered.width,
          rendered.height,
        );
        final actual = (await rendered.toByteData())!;
        final expected = (await reference.toByteData())!;
        final isEnlarged = pageHeight == 256.0;
        for (final (index, (brush, line, _, rgb, _)) in rows.indexed) {
          final y = 47 + 27 * index;
          final channel = [
            rgb >> 16,
            (rgb >> 8) & 255,
            rgb & 255,
          ].indexed.reduce((a, b) => a.$2 < b.$2 ? a : b).$1;
          final actualInk = [0, 0, 0];
          final expectedInk = [0, 0, 0];
          var difference = 0;
          for (
            var py = ((y - 14) * scale).ceil();
            py < (y + 14) * scale;
            py++
          ) {
            for (var px = (14 * scale).ceil(); px < 224 * scale; px++) {
              final offset = (py * rendered.width + px) * 4;
              for (var c = 0; c < 3; c++) {
                final a = 255 - actual.getUint8(offset + c);
                final b = 255 - expected.getUint8(offset + c);
                actualInk[c] += a;
                expectedInk[c] += b;
                if (c == channel) difference += (a - b).abs();
              }
            }
          }
          final ratios = [
            for (var c = 0; c < 3; c++) actualInk[c] / expectedInk[c],
          ];
          final error = difference / expectedInk[channel];
          final description =
              '$brush $line at ${scale.toStringAsFixed(2)} px/pt';
          debugPrint('RN219 scale=$scale row=$index ink=$ratios error=$error');
          // Native rasterizers round and antialias subpixel edges differently.
          // Check all channels so a darkened or untinted pencil cannot pass.
          for (final ratio in ratios) {
            expect(
              ratio,
              closeTo(1, isEnlarged ? .16 : .23),
              reason: 'Channel coverage for $description',
            );
          }
          // At normal zoom, a pencil dot spans only a few pixels and the
          // grain is resampled differently by Flutter and native renderers.
          final pixelTolerance = switch ((isEnlarged, brush, line)) {
            (false, InkBrush.pencil, StrokeLine.dotted) => .39,
            (false, _, _) => .31,
            (true, InkBrush.pencil, _) => .18,
            (true, _, _) => .085,
          };
          expect(
            error,
            lessThan(pixelTolerance),
            reason: 'Pixel error for $description',
          );
        }
        picture.dispose();
        reference.dispose();
        rendered.dispose();
      }
    } finally {
      backdrop.dispose();
    }
  });

  testWidgets(
    'shares selected PDF pages, an editable note and multiple images',
    (tester) async {
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final created = await library.create(title: 'PDF sample');
      final book = await library.openNotebook(id: created.entry.id);
      final second = await book.addPage();
      await book.setPaper(pageId: 1, paper: PagePaper.grid);
      await book.setPaper(pageId: second.page.pageId, paper: PagePaper.lined);

      Future<void> draw(int page, int color, bool highlighter, double y) async {
        await book.commitPageStroke(
          pageId: page,
          input: StrokeInput(
            width: highlighter ? 38 : 13,
            rgb: color,
            opacity: highlighter ? .45 : 1,
            brush: highlighter ? InkBrush.highlighter : InkBrush.pen,
            line: highlighter ? StrokeLine.fixed : StrokeLine.dashed,
            samples: [
              PointerSample(x: 100, y: y, pressure: 1, timeMs: 0),
              PointerSample(x: 370, y: y + 60, pressure: 1, timeMs: 10),
              PointerSample(x: 650, y: y - 20, pressure: 1, timeMs: 20),
            ],
          ),
        );
      }

      await draw(1, 0x3364c2, false, 230);
      await draw(1, 0xd53ab1, true, 265);
      await draw(second.page.pageId, 0x298262, false, 420);
      book.dispose();
      library.dispose();

      final exports = <MethodCall>[];
      const channel = MethodChannel('org.rustnote/file_share');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        exports.add(call);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await _launch(tester, _app(scratch));
      await _tap(tester, find.text('PDF sample'));
      await _waitFor(tester, _canvas);
      final pages = find.byTooltip('Pages');
      final share = find.byTooltip('Share');
      expect(
        tester.getCenter(pages).dx,
        closeTo(tester.getCenter(share).dx, 1),
      );
      expect(tester.getCenter(pages).dy, lessThan(tester.getCenter(share).dy));
      await _tap(tester, pages);
      await _waitFor(tester, find.bySemanticsLabel('Open page 2'));
      await _tap(tester, find.bySemanticsLabel('Open page 2'));
      await _waitFor(tester, find.text('2 of 2'));

      await _tap(tester, share);
      expect(find.text('Share “PDF sample”'), findsOneWidget);
      expect(find.text('Link'), findsNothing);
      expect(find.text('Gallery'), findsNothing);
      await _tap(tester, find.text('Cancel'));
      expect(exports, isEmpty);

      Future<void> resumeAndReopen() async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await _returnToLibrary(tester);
        await _tap(tester, find.text('PDF sample'));
        await _waitFor(tester, find.text('2 of 2'));
        expect(
          tester.widget<EditorScreen>(_editor).controller.committed.value,
          hasLength(1),
        );
      }

      await resumeAndReopen();
      for (final (index, filename) in [
        'PDF sample - Page 2.pdf',
        'PDF sample.pdf',
      ].indexed) {
        await _tap(tester, share);
        expect(find.text('All'), findsOneWidget);
        if (index == 0) {
          await _tap(tester, find.text('Page range'));
          await _tap(tester, find.bySemanticsLabel('Select page 1'));
          await _tap(tester, find.byType(BackButton).last);
        }
        await _tap(tester, find.text('Share PDF'));
        await _waitUntil(tester, () => exports.length == index + 1);
        await tester.pumpAndSettle();
        final call = exports.last;
        expect(call.method, 'shareFile');
        expect(call.arguments['mimeType'], 'application/pdf');
        expect(call.arguments['width'], greaterThan(0));
        expect(call.arguments['height'], greaterThan(0));
        final file = File(call.arguments['path'] as String);
        expect(file.uri.pathSegments.last, filename);
        final pdf = latin1.decode(await file.readAsBytes());
        expect(pdf, startsWith('%PDF-1.7'));
        expect(RegExp(r'/Type /Page\b').allMatches(pdf), hasLength(index + 1));
        expect(pdf, contains('/MediaBox [0 0 768.000 1024.000]'));
      }
      await resumeAndReopen();
      for (final (format, mime) in [
        ('Notebook', 'application/octet-stream'),
        ('JPG', 'image/jpeg'),
        ('PNG', 'image/png'),
      ]) {
        final count = exports.length;
        await _tap(tester, share);
        await _tap(tester, find.widgetWithText(ChoiceChip, format));
        await _tap(tester, find.text('Share $format'));
        await _waitUntil(tester, () => exports.length > count, attempts: 600);
        await tester.pumpAndSettle();
        final call = exports.last;
        expect(call.method, 'shareFile');
        expect(call.arguments['mimeType'], mime);
        final file = File(call.arguments['path'] as String);
        if (format == 'Notebook') {
          expect(file.uri.pathSegments.last, 'PDF sample.note');
          final target = await openLibraryIn((await _scratch()).path);
          final copy = await target.restoreBackup(source: file.path);
          final restored = await target.openNotebook(id: copy.entry.id);
          expect((await restored.loadPage(pageId: 1)).strokes, hasLength(2));
          expect((await restored.loadPage(pageId: 2)).strokes, hasLength(1));
          restored.dispose();
          target.dispose();
        } else {
          expect(
            file.uri.pathSegments.last,
            'PDF sample - Page 1.${format.toLowerCase()}',
          );
          final paths = call.arguments['paths'] as List;
          expect(paths, hasLength(2));
          final bytes = await File(paths.last as String).readAsBytes();
          expect(bytes.take(2), format == 'PNG' ? [137, 80] : [255, 216]);
          final image = await decodeImageFromList(bytes);
          expect((image.width, image.height), (1536, 2048));
          final pixels = (await image.toByteData())!;
          final offset = (840 * image.width + 200) * 4;
          expect(
            pixels.getUint8(offset + 1),
            greaterThan(pixels.getUint8(offset)),
          );
          image.dispose();
        }
      }
      await _returnToLibrary(tester);
      await _unmount(tester);
    },
  );

  testWidgets(
    'inserts mixed media and scrolls a dense notebook in both orientations',
    (tester) async {
      const title = 'Mixed media';
      const mixed = 'שלום Rust 123 (מחברת)\nNotes 42 שלום';
      final scratch = await _scratch();
      final library = await openLibraryIn(scratch.path);
      final entry = await library.create(title: title);
      final book = await library.openNotebook(id: entry.entry.id);
      for (var page = 1; page <= 6; page++) {
        if (page > 1) await book.addPage();
        for (var stroke = 0; stroke < 100; stroke++) {
          await book.commitPageStroke(
            pageId: page,
            input: StrokeInput(
              width: 3.2,
              rgb: 0x292842,
              opacity: 1,
              brush: InkBrush.pen,
              line: StrokeLine.variable,
              samples: List.generate(
                24,
                (index) => PointerSample(
                  x: 20.0 + stroke % 4 * 120 + index * 2,
                  y: 70.0 + stroke ~/ 4 * 30 + index % 5,
                  pressure: 0.5,
                  timeMs: index * 8,
                ),
              ),
            ),
          );
        }
      }
      book.dispose();
      library.dispose();

      final picker = _PhotoPicker();
      final selector = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = selector);
      final photo = File('${scratch.path}/chart.png');
      await photo.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAoCAYAAABOzvzpAAAAa0lEQVR4nO3QMREAIBDAsNeC'
          'SlRiCWRkoEP2Xmftc382OkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqAD'
          'tAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAO0BQyIHaZ4qBT4AAAAASUVORK5CYII=',
        ),
      );
      picker.selection = XFile(photo.path);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.padding = const FakeViewPadding();
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _app(scratch);
      await _launch(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, _canvas);
      final controller = tester.widget<EditorScreen>(_editor).controller;
      expect(controller.artworkAt(6), isNull);
      await _tap(tester, find.byTooltip('Text'));
      await tester.tapAt(tester.getCenter(_canvas) - const Offset(100, 120));
      await _waitFor(tester, find.text('Add text'));
      await tester.enterText(find.byType(TextField), mixed);
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).textDirection,
        TextDirection.rtl,
      );
      await _tap(tester, find.text('Insert text'));
      await _waitUntil(tester, () => controller.committed.value.length == 101);
      expect(controller.committed.value.last.media?.label, mixed);
      expect(controller.committed.value.last.path.getBounds().isEmpty, isFalse);

      await _tap(tester, find.byTooltip('Pen'));
      await _tap(tester, find.byTooltip('Add photo'));
      await _tap(tester, find.text('From your photos'));
      expect(picker.sources, [ImageSource.gallery]);
      await _waitUntil(
        tester,
        () =>
            controller.committed.value.length == 102 ||
            controller.editError != null,
      );
      expect(controller.editError, isNull);
      final galleryPhoto = controller.committed.value.last;
      expect(galleryPhoto.media?.png, isNotEmpty);
      final canvasCenter = _writingCenter(tester);
      final scale = tester.getSize(_canvas).height / 1024;
      final pageCenter = Offset(
        384,
        (tester.getSize(_canvas).height - 68) / (2 * scale),
      );
      expect((galleryPhoto.bounds.center - pageCenter).distance, lessThan(.05));
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.committed.value.length == 101);
      await _tap(tester, find.byTooltip('Redo'));
      await _waitUntil(tester, () => controller.committed.value.length == 102);

      Offset onCanvas(Offset point) =>
          canvasCenter + (point - pageCenter) * scale;
      Future<void> dragSelection(Offset from, Offset delta) async {
        await tester.dragFrom(from, delta);
        await _waitUntil(tester, () => controller.canReopen);
        expect(controller.editError, isNull);
      }

      final beforeText = controller.committed.value[100].bounds;
      await _tap(tester, find.byTooltip('Highlighter'));
      await tester.tapAt(canvasCenter);
      await _waitFor(tester, find.byKey(lassoSelectionKey));
      expect(controller.tool, WritingTool.highlighter);
      await tester.tapAt(canvasCenter + const Offset(-240, 170));
      await tester.pumpAndSettle();
      expect(find.byKey(lassoSelectionKey), findsNothing);
      expect(controller.tool, WritingTool.highlighter);
      await tester.tapAt(canvasCenter);
      await _waitFor(tester, find.byKey(lassoSelectionKey));
      await dragSelection(canvasCenter, const Offset(55, 64));
      final moved = controller.committed.value.last.bounds;
      expect(moved.center.dx, greaterThan(galleryPhoto.bounds.center.dx));
      expect(moved.center.dy, greaterThan(galleryPhoto.bounds.center.dy));

      final resize = find.byKey(const ValueKey(SelectionHandle.bottomRight));
      await dragSelection(tester.getCenter(resize), const Offset(32, 25));
      final resized = controller.committed.value.last.bounds;
      expect(resized.width, greaterThan(moved.width));

      final rotate = find.byKey(const ValueKey(SelectionHandle.rotate));
      final pivot = onCanvas(resized.center);
      final arm = tester.getCenter(rotate) - pivot;
      await dragSelection(
        tester.getCenter(rotate),
        Offset(-arm.dy, arm.dx) - arm,
      );
      final rotated = controller.committed.value.last.bounds;
      expect(rotated.height, closeTo(resized.width, .05));
      expect(controller.committed.value[100].bounds, beforeText);

      Future<void> doubleTap(Offset at) async {
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 70));
        await tester.tapAt(at);
        await tester.pump();
      }

      await doubleTap(onCanvas(rotated.center));
      await _tap(tester, find.text('Copy'));
      expect(controller.tool, WritingTool.highlighter);
      expect(controller.hasSelectionClipboard, isTrue);
      await _tap(tester, find.byTooltip('Lasso'));
      final pastePoint = canvasCenter + const Offset(-200, 185);
      await doubleTap(pastePoint);
      await _tap(tester, find.text('Paste'));
      await _waitUntil(tester, () => controller.committed.value.length == 103);
      final pasted = controller.committed.value.last;
      expect(pasted.id, isNot(galleryPhoto.id));
      expect(pasted.media?.png, galleryPhoto.media?.png);
      expect(pasted.bounds.height, closeTo(rotated.height, .05));
      expect(pasted.bounds.width, closeTo(rotated.width, .05));
      expect(
        (onCanvas(pasted.bounds.center) - pastePoint).distance,
        lessThan(.05),
      );
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.committed.value.length == 102);
      await _tap(tester, find.byTooltip('Highlighter'));
      await doubleTap(onCanvas(rotated.center));
      await _waitFor(tester, find.byKey(lassoSelectionKey));
      await _tap(tester, find.text('Delete'));
      await _waitUntil(tester, () => controller.committed.value.length == 101);
      expect(controller.committed.value.last.media?.label, mixed);
      expect(controller.tool, WritingTool.highlighter);
      await _tap(tester, find.byTooltip('Undo'));
      await _waitUntil(tester, () => controller.committed.value.length == 102);
      expect(controller.committed.value.last.bounds, rotated);

      await _tap(tester, find.byTooltip('Text'));
      await tester.tapAt(onCanvas(beforeText.center));
      await _waitFor(tester, find.text('Save'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        mixed,
      );
      await _tap(tester, find.byTooltip('Cancel'));
      await _tap(tester, find.byTooltip('Pen'));
      await tester.tapAt(onCanvas(beforeText.center));
      await _waitFor(tester, find.byKey(lassoSelectionKey));
      expect(controller.tool, WritingTool.pen);
      expect(find.text('Add text'), findsNothing);
      await dragSelection(onCanvas(beforeText.center), const Offset(-24, -32));
      expect(
        controller.committed.value[100].bounds.center.dy,
        lessThan(beforeText.center.dy),
      );
      expect(controller.committed.value.last.bounds, rotated);
      final movedText = controller.committed.value[100].bounds;
      await doubleTap(onCanvas(movedText.center));
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Cut'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      final outside = canvasCenter + const Offset(-240, 170);
      await tester.tapAt(outside);
      await tester.pumpAndSettle();
      expect(find.byKey(lassoSelectionKey), findsNothing);
      expect(find.text('Add text'), findsNothing);
      expect(controller.tool, WritingTool.pen);
      await _tap(tester, find.byTooltip('Text'));
      await tester.tapAt(outside);
      await _waitFor(tester, find.text('Add text'));
      await _tap(tester, find.byTooltip('Cancel'));
      await _tap(tester, find.byTooltip('Pen'));

      final mixedBounds = controller.committed.value
          .skip(100)
          .map((mark) => mark.bounds)
          .toList();
      await _tap(tester, find.byTooltip('Add page'));
      await _waitFor(tester, find.text('1 of 7'));

      final touch = await tester.startGesture(onCanvas(rotated.center));
      await touch.moveBy(const Offset(0, -1100));
      await touch.up();
      await _waitFor(tester, find.text('2 of 7'));
      expect(find.byKey(lassoSelectionKey), findsNothing);
      expect(controller.committed.value, hasLength(100));

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      expect(controller.page.id, 2);
      await _tap(tester, find.byTooltip('Add photo'));
      await _tap(tester, find.text('Take a photo'));
      expect(picker.sources, [ImageSource.gallery, ImageSource.camera]);
      await _waitUntil(
        tester,
        () =>
            controller.committed.value.length == 101 ||
            controller.editError != null,
      );
      expect(controller.editError, isNull);
      final cameraPhoto = controller.committed.value.last;
      expect(cameraPhoto.media?.png, isNotEmpty);
      expect(cameraPhoto.bounds.center.dx, closeTo(384, .01));
      final visibleHeight = (tester.getSize(_canvas).height - 68) * 768 / 1200;
      expect(cameraPhoto.bounds.center.dy, closeTo(visibleHeight / 2, .01));

      picker.selection = null;
      await _tap(tester, find.byTooltip('Add photo'));
      await _tap(tester, find.text('From your photos'));
      expect(picker.sources.last, ImageSource.gallery);
      expect(controller.committed.value, hasLength(101));

      final originalFiles = FileSelectorPlatform.instance;
      final files = _FilePicker();
      FileSelectorPlatform.instance = files;
      addTearDown(() => FileSelectorPlatform.instance = originalFiles);
      await _tap(tester, find.byTooltip('Add photo'));
      expect(find.text('Import PDF or PowerPoint'), findsNothing);
      await _tap(tester, find.text('From your files'));
      expect(controller.committed.value, hasLength(101));
      files.selection = photo;
      await _tap(tester, find.byTooltip('Add photo'));
      await _tap(tester, find.text('From your files'));
      await _waitUntil(
        tester,
        () =>
            controller.committed.value.length == 102 ||
            controller.editError != null,
      );
      expect(controller.editError, isNull);
      expect(controller.committed.value.last.media?.png, isNotEmpty);

      for (var number = 3; number <= 6; number++) {
        await _scrollPages(tester, 1);
        await _waitFor(tester, find.text('$number of 7'));
        expect(controller.committed.value, hasLength(100));
      }
      expect(controller.artworkAt(1), isNull);
      await _scrollPages(tester, 1);
      await _waitFor(tester, find.text('7 of 7'));
      expect(controller.committed.value, isEmpty);

      await _returnToLibrary(tester);
      tester.view.physicalSize = const Size(800, 1200);
      await _restart(tester, app);
      await _tap(tester, find.text(title));
      await _waitFor(tester, find.text('7 of 7'));
      final reopen = tester.widget<EditorScreen>(_editor).controller;
      await reopen.goToPage(1);
      await tester.pumpAndSettle();
      expect(reopen.committed.value.skip(100).map((mark) => mark.id), [
        101,
        102,
      ]);
      expect(
        reopen.committed.value.skip(100).map((mark) => mark.bounds),
        mixedBounds,
      );
      expect(reopen.committed.value[100].media?.label, mixed);
      final pdf = latin1.decode(await reopen.exportPdf!(reopen.page.id));
      expect(pdf, contains('/Count 1'));
      expect(pdf, contains('/ToUnicode'));
      expect(pdf, contains('/Subtype /Image'));

      final eraser = find.byTooltip('Eraser');
      await _tap(tester, eraser);
      final from = onCanvas(mixedBounds.first.center);
      final to = onCanvas(mixedBounds.last.center);
      for (final mode in ['Whole stroke', 'Partial erase']) {
        await _tap(tester, eraser);
        await _tap(tester, find.byTooltip(mode));
        expect(reopen.partialEraser, mode == 'Partial erase');
        await tester.dragFrom(from, to - from, kind: PointerDeviceKind.stylus);
        await _waitUntil(tester, () => reopen.canReopen);
        expect(reopen.editError, isNull);
        final media = reopen.committed.value.where(
          (mark) => mark.media != null,
        );
        expect(media.map((mark) => mark.id), [101, 102]);
        expect(media.map((mark) => mark.bounds), mixedBounds);
      }
      await _returnToLibrary(tester);
      await _unmount(tester);
    },
  );

  testWidgets('create, draw, navigate pages, and reopen from disk', (
    tester,
  ) async {
    final scratch = await _scratch();
    final app = _app(scratch);
    await _launch(tester, app);
    expect(find.text('No notebooks here yet'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    // Only the persistent landscape sidebar shows the app name.
    final sidebar = find.byType(LibrarySidebar);
    final brand = find.text('Rust Note');
    if (sidebar.evaluate().isEmpty) {
      expect(brand, findsNothing);
    } else {
      expect(brand, findsOneWidget);
      expect(find.descendant(of: sidebar, matching: brand), findsOneWidget);
    }
    await _tap(tester, _enabledNewNotebook());
    await _tap(tester, find.text('Create notebook'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Create'));
    await _waitFor(tester, _canvas);
    final first = tester.widget<EditorScreen>(_editor).controller;
    expect(first.infiniteCanvas, isFalse);
    final title = first.page.title;
    expect(title, defaultEditor.noteTitle(tester.element(_editor)));

    final pen = await tester.startGesture(
      tester.getCenter(_canvas),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(35, 10));
    await tester.pump();
    expect(
      tester.widget<EditorScreen>(_editor).controller.preview.value,
      hasLength(1),
    );
    await pen.up();
    await _waitUntil(
      tester,
      () => tester.widget<EditorScreen>(_editor).controller.canReopen,
    );
    expect(
      tester.widget<EditorScreen>(_editor).controller.committed.value,
      hasLength(1),
    );

    await _tap(tester, find.byTooltip('Add page'));
    await _waitFor(tester, find.text('1 of 2'));
    expect(find.byTooltip('Previous page'), findsNothing);
    expect(find.byTooltip('Next page'), findsNothing);
    await _scrollPages(tester, 1);
    await _waitFor(tester, find.text('2 of 2'));
    expect(
      tester.widget<EditorScreen>(_editor).controller.committed.value,
      isEmpty,
    );
    await _scrollPages(tester, -1);
    await _waitFor(tester, find.text('1 of 2'));
    expect(
      tester.widget<EditorScreen>(_editor).controller.committed.value,
      hasLength(1),
    );
    expect(find.byTooltip('Reopen notebook'), findsNothing);
    await _returnToLibrary(tester);
    final paper = find.byKey(const ValueKey('notebook-paper-preview'));
    final card = find.ancestor(of: paper, matching: find.byType(Card));
    final paperSize = tester.getSize(paper);
    expect(paperSize.width, closeTo(paperSize.height, 0.01));
    expect(paperSize.width, tester.getSize(card).width);
    await _restart(tester, app);
    await _tap(tester, find.text(title));
    await _waitFor(tester, find.text('1 of 2'));
    expect(
      tester.widget<EditorScreen>(_editor).controller.committed.value,
      hasLength(1),
    );
    await _scrollPages(tester, 1);
    await _waitFor(tester, find.text('2 of 2'));
    expect(
      tester.widget<EditorScreen>(_editor).controller.committed.value,
      isEmpty,
    );
    await _returnToLibrary(tester);
    await _unmount(tester);
  });

  testWidgets(
    'migrates original v1 ink and retains notebook-by-ID operations',
    (tester) async {
      final scratch = await _scratch();
      final legacy = await _seedLegacy(scratch);
      await _launch(tester, _app(scratch));

      final library = await openLibraryIn(scratch.path);
      final workspace = await library.workspace();
      expect(workspace.notebooks.single.folderId, isNull);
      expect(workspace.notebooks.single.id, 'first-notebook');
      expect(await legacy.exists(), isFalse);

      final added = await library.create(title: 'Lab notes');
      expect(added.durable, isTrue);
      final id = added.entry.id;
      final renamed = await library.rename(id: id, title: 'Lab results');
      expect(renamed.entry.id, id);
      final second = await library.openNotebook(id: id);
      expect((await second.loadSnapshot()).title, 'Lab results');
      expect((await second.loadSnapshot()).strokes, isEmpty);
      second.dispose();
      expect(await library.delete(id: id), isTrue);
      expect((await library.list()).map((entry) => entry.id), [
        'first-notebook',
      ]);
      library.dispose();

      await _tap(tester, find.text('Physics'));
      await _waitFor(tester, _canvas);
      expect(
        tester.widget<EditorScreen>(_editor).controller.committed.value,
        hasLength(1),
      );
      await _returnToLibrary(tester);
      await _unmount(tester);
      expect(
        await File(
          '${scratch.path}/notebooks-v1/first-notebook/stroke-00000001.json',
        ).readAsString(),
        _legacyStroke,
      );
    },
  );

  testWidgets('settings recover and permanently remove deleted notebooks', (
    tester,
  ) async {
    final scratch = await _scratch();
    await _seedLegacy(scratch);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _app(scratch);
    await _launch(tester, app);
    Future<void> remove() async {
      await _tap(tester, find.byTooltip('Notebook options'));
      await _tap(tester, _menuItem('Delete notebook'));
      await _tap(tester, find.text('Delete'));
      await _waitFor(tester, _enabledNewNotebook());
    }

    await _tap(tester, find.byTooltip('Notebook options'));
    await _tap(tester, _menuItem('Delete notebook'));
    expect(find.text('Delete “Physics”?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(find.text('Physics'), findsOneWidget);
    await remove();
    await _restart(tester, app);
    expect(find.byTooltip('Notebook options'), findsNothing);
    await _tap(tester, find.text('Settings'));
    await _tap(tester, find.text('Light'));
    await _tap(tester, find.text('About'));
    final updates = Platform.isAndroid && !const bool.fromEnvironment('RN_PLAY')
        ? findsOneWidget
        : findsNothing;
    expect(find.text('Check for update'), updates);
    expect(find.text('Check for new version automatically'), updates);
    expect(find.text('Open-source licenses'), findsOneWidget);
    expect(find.text('GitHub repository').hitTestable(), findsOneWidget);
    await _tap(tester, find.text('Recently deleted'));
    await _tap(tester, find.byTooltip('Recover'));
    await _waitFor(tester, find.text('No recently deleted notebooks'));
    expect(find.byType(SnackBar), findsNothing);
    await _tap(tester, find.byType(BackButton));
    await _waitFor(tester, find.byTooltip('Notebook options'));
    await remove();
    await _tap(tester, find.text('Settings'));
    tester.view.physicalSize = const Size(800, 1200);
    binding.platformDispatcher.localesTestValue = const [Locale('he')];
    addTearDown(binding.platformDispatcher.clearLocalesTestValue);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('עורך המחברות'));
    expect(find.text('מחוות'), findsOneWidget);
    await _tap(tester, find.text('אודות'));
    expect(find.text('רישיונות קוד פתוח'), findsOneWidget);
    await _tap(tester, find.text('מראה'));
    expect(
      tester.getCenter(find.text('אודות')).dx,
      greaterThan(tester.getCenter(find.text('בהיר')).dx),
    );
    await _tap(tester, find.text('נמחקו לאחרונה'));
    await _tap(tester, find.byTooltip('מחיקה לצמיתות'));
    await _tap(tester, find.text('ביטול'));
    await _tap(tester, find.byTooltip('מחיקה לצמיתות'));
    await _tap(tester, find.text('מחיקה לצמיתות'));
    await _waitFor(tester, find.text('אין מחברות שנמחקו לאחרונה'));
    expect(find.byType(SnackBar), findsNothing);
    final check = await openLibraryIn(scratch.path);
    expect(await check.recentlyDeleted(), isEmpty);
    expect((await check.workspace()).notebooks, isEmpty);
    check.dispose();
  });

  testWidgets(
    'library deletes folders, moves contents and retains deleted notebooks',
    (tester) async {
      final scratch = await _scratch();
      await _seedLegacy(scratch);
      final library = await openLibraryIn(scratch.path);
      Future<String> folder(String name, [String? parentId]) async {
        await library.createFolder(name: name, parentId: parentId);
        return (await library.workspace()).folders
            .singleWhere((item) => item.name == name)
            .id;
      }

      final parent = await folder('School');
      final move = await folder('Move me', parent);
      final remove = await folder('Remove me', parent);
      await folder('Keep child', move);
      final descendant = await folder('Remove child', remove);
      await folder('Empty');
      await library.moveNotebook(id: 'first-notebook', folderId: move);
      final trash = await library.createInFolder(
        title: 'Discarded notes',
        folderId: descendant,
      );
      for (final id in ['first-notebook', trash.entry.id]) {
        await library.setFavorite(id: id, favorite: true);
        await library.markOpened(id: id);
      }
      library.dispose();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _app(scratch);
      await _launch(tester, app);

      Finder row(String name) => find.widgetWithText(ListTile, name);
      Future<void> openDelete(String name, {bool hebrew = false}) async {
        await tester.longPress(row(name));
        await tester.pumpAndSettle();
        await _tap(tester, _menuItem(hebrew ? 'מחיקה' : 'Delete'));
        expect(
          find.text(hebrew ? 'למחוק את ״$name״?' : 'Delete “$name”?'),
          findsOneWidget,
        );
      }

      await _tap(tester, find.byTooltip('Expand folder'));
      await _tap(tester, row('Move me'));
      await tester.longPress(row('Move me'));
      await tester.pumpAndSettle();
      await _tap(tester, _menuItem('Move folder'));
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Move me'),
        ),
        findsNothing,
      );
      await _tap(tester, find.byType(CloseButton));
      expect(_folderTile(tester, 'Move me').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);
      await openDelete('Move me');
      expect(find.textContaining('“School”'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(_folderTile(tester, 'Move me').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);
      await openDelete('Move me');
      await _tap(tester, find.text('Move contents and delete folder'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(row('Move me'), findsNothing);
      expect(row('Keep child'), findsOneWidget);
      expect(_folderTile(tester, 'School').selected, isTrue);
      expect(
        find.descendant(of: row('School'), matching: find.text('1')),
        findsOneWidget,
      );

      await openDelete('Remove me');
      await _tap(tester, find.text('Delete folder and contents'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(row('Remove me'), findsNothing);
      for (final filter in ['Recent', 'Favorites']) {
        await _tap(tester, row(filter));
        expect(find.text('Discarded notes'), findsNothing);
        expect(find.text('Physics'), findsOneWidget);
      }
      await _tap(tester, row('All notebooks'));
      final search = find.widgetWithText(
        TextField,
        'Search notebooks, folders, and PDFs',
      );
      await tester.enterText(search, 'Discarded');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Notebook options'), findsNothing);
      await _tap(tester, find.byTooltip('Clear search'));
      await openDelete('School');
      expect(find.textContaining('Unfiled'), findsOneWidget);
      await _tap(tester, find.text('Move contents and delete folder'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(row('School'), findsNothing);
      expect(row('Keep child'), findsOneWidget);
      expect(find.byKey(const ValueKey('notebook-folder-label')), findsNothing);

      tester.view.physicalSize = const Size(800, 1200);
      binding.platformDispatcher.localesTestValue = const [Locale('he')];
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('ניווט בספרייה'));
      await openDelete('Empty', hebrew: true);
      await _tap(tester, find.text('מחיקת תיקייה'));
      await _waitUntil(tester, () => row('Empty').evaluate().isEmpty);
      await _restart(tester, app);
      expect(find.text('Discarded notes'), findsNothing);
      await _tap(tester, find.text('Physics'));
      await _waitFor(tester, _canvas);
      expect(
        tester.widget<EditorScreen>(_editor).controller.committed.value,
        hasLength(1),
      );
      await _returnToLibrary(tester, newNotebook: 'יצירת מחברת');
      final reopened = await openLibraryIn(scratch.path);
      expect((await reopened.recentlyDeleted()).single.id, trash.entry.id);
      expect((await reopened.workspace()).folders.map((item) => item.name), [
        'Keep child',
      ]);
      reopened.dispose();
      await _unmount(tester);
    },
  );

  testWidgets(
    'organizes ink, searches, sorts and restores settings in Hebrew RTL',
    (tester) async {
      final scratch = await _scratch();
      await _seedLegacy(scratch);
      final library = await openLibraryIn(scratch.path);
      // Created and modified order deliberately differ from alphabetical order.
      final alpha = await library.create(title: 'Algebra');
      final beta = await library.create(title: 'Botany');
      await _setDates(scratch, alpha.entry.id, 2024, 2024);
      await _setDates(scratch, beta.entry.id, 2023, 2025);
      library.dispose();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.padding = const FakeViewPadding();
      tester.view.viewInsets = const FakeViewPadding();
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _app(scratch);
      await _launch(tester, app);

      final search = find.widgetWithText(
        TextField,
        'Search notebooks, folders, and PDFs',
      );
      expect(search, findsOneWidget);
      expect(
        tester.getCenter(search).dx,
        greaterThan(tester.getCenter(find.text('Settings')).dx),
      );
      await _tap(tester, find.byTooltip('Sort by'));
      await _tap(tester, _menuItem('Date created'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(
        tester.getTopLeft(find.text('Algebra')).dx,
        lessThan(tester.getTopLeft(find.text('Botany')).dx),
      );

      await _tap(tester, find.byTooltip('Descending order'));
      await _waitFor(tester, find.byTooltip('Ascending order'));
      expect(
        tester.getTopLeft(find.text('Botany')).dx,
        lessThan(tester.getTopLeft(find.text('Algebra')).dx),
      );
      await _tap(tester, find.byTooltip('Sort by'));
      await _tap(tester, _menuItem('Last modified'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(
        tester.getTopLeft(find.text('Algebra')).dx,
        lessThan(tester.getTopLeft(find.text('Botany')).dx),
      );
      await _tap(tester, find.byTooltip('Sort by'));
      await _tap(tester, _menuItem('Name'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(
        tester.getTopLeft(find.text('Algebra')).dx,
        lessThan(tester.getTopLeft(find.text('Botany')).dx),
      );

      await _tap(tester, find.byTooltip('Create folder'));
      await _name(tester, 'Folder name', 'School', 'Create', color: 'Purple');
      await _waitFor(tester, find.text('School'));
      await tester.longPress(find.widgetWithText(ListTile, 'School'));
      await tester.pumpAndSettle();
      await _tap(tester, _menuItem('Create folder'));
      await _name(tester, 'Folder name', 'Science', 'Create');
      await _waitFor(tester, find.widgetWithText(ListTile, 'Science'));
      expect(_folderTile(tester, 'School').selected, isFalse);
      expect(_folderTile(tester, 'Science').selected, isFalse);
      expect(tester.widget<Text>(_libraryLocation).data, 'All notebooks');

      await tester.enterText(search, 'phys');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('Algebra'), findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey('first-notebook')).hitTestable(),
      );
      await _waitFor(tester, _canvas);
      final editor = tester.widget<EditorScreen>(_editor).controller;
      expect(editor.committed.value, hasLength(1));
      final firstInkBounds = editor.committed.value.single.path.getBounds();
      expect(editor.leftHanded, isFalse);
      final rightToolbarX = tester.getCenter(find.byTooltip('Add page')).dx;
      await _tap(tester, find.byTooltip('Add page'));
      await _waitFor(tester, find.text('1 of 2'));
      await _scrollPages(tester, 1);
      await _waitFor(tester, find.text('2 of 2'));
      final secondPen = await tester.startGesture(
        tester.getCenter(_canvas),
        kind: PointerDeviceKind.stylus,
      );
      await secondPen.moveBy(const Offset(-25, 14));
      await secondPen.up();
      await _waitUntil(tester, () => editor.canReopen);
      final secondInkBounds = editor.committed.value.single.path.getBounds();
      expect(secondInkBounds, isNot(firstInkBounds));
      await _returnToLibrary(tester);
      expect(tester.widget<TextField>(search).controller!.text, 'phys');
      expect(find.byKey(const ValueKey('notebook-folder-label')), findsNothing);

      await _tap(tester, find.byTooltip('Notebook options'));
      await _tap(tester, _menuItem('Add to favorites'));
      await _waitFor(tester, _enabledNewNotebook());
      await _tap(tester, find.byTooltip('Notebook options'));
      await _tap(tester, _menuItem('Move notebook'));
      expect(find.text('Unfiled'), findsOneWidget);
      final picker = find.byType(Dialog);
      await _tap(
        tester,
        find.descendant(of: picker, matching: find.byTooltip('Expand folder')),
      );
      await _tap(
        tester,
        find.descendant(of: picker, matching: find.text('Science')),
      );
      await _waitFor(tester, _enabledNewNotebook());
      final physics = find.byKey(const ValueKey('first-notebook'));
      final folderLabel = find.descendant(
        of: physics,
        matching: find.byKey(const ValueKey('notebook-folder-label')),
      );
      final paper = find.descendant(
        of: physics,
        matching: find.byKey(const ValueKey('notebook-paper-preview')),
      );
      expect(tester.widget<FolderBadge>(folderLabel).folder.name, 'Science');
      expect(
        find.descendant(of: folderLabel, matching: find.text('S')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Science'),
          matching: find.byType(FolderBadge),
        ),
        findsOneWidget,
      );
      final previewBounds = tester.getRect(paper);
      final badgeBounds = tester.getRect(folderLabel);
      expect(badgeBounds.top, greaterThanOrEqualTo(previewBounds.bottom));
      expect(badgeBounds.center.dx, greaterThan(previewBounds.center.dx));
      expect(
        tester.getRect(find.text('Physics')).bottom,
        lessThan(previewBounds.top),
      );
      expect(find.text('Unfiled'), findsNothing);
      expect(find.text('Physics'), findsOneWidget);
      await _tap(tester, find.text('Favorites'));
      expect(find.text('Physics'), findsOneWidget);
      await _tap(tester, find.text('Recent'));
      expect(find.text('Physics'), findsOneWidget);
      await _tap(tester, find.byTooltip('Collapse folder'));
      expect(find.widgetWithText(ListTile, 'Science'), findsNothing);
      await _tap(tester, find.byTooltip('Expand folder'));
      expect(_folderTile(tester, 'School').selected, isFalse);
      expect(_folderTile(tester, 'Science').selected, isFalse);
      await _tap(tester, find.text('School'));
      expect(_folderTile(tester, 'School').selected, isTrue);
      expect(_folderTile(tester, 'Science').selected, isFalse);
      expect(find.text('Physics'), findsNothing);
      await _tap(tester, find.widgetWithText(ListTile, 'Science'));
      expect(_folderTile(tester, 'School').selected, isFalse);
      expect(_folderTile(tester, 'Science').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Search notebooks, folders, and PDFs'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Science'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Favorites'));
      expect(_folderTile(tester, 'Science').selected, isFalse);
      await _tap(tester, find.widgetWithText(ListTile, 'Science'));
      await _tap(tester, _enabledNewNotebook());
      await _tap(tester, find.text('Create notebook'));
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Fluid dynamics',
      );
      await _tap(tester, find.byTooltip('Waves'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Create'));
      await _waitFor(tester, _canvas);
      final folderTitle = tester
          .widget<EditorScreen>(_editor)
          .controller
          .page
          .title;
      await _returnToLibrary(tester);
      expect(folderTitle, 'Fluid dynamics');
      await _waitFor(tester, find.text(folderTitle));
      expect(_folderTile(tester, 'Science').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);

      await tester.longPress(find.widgetWithText(ListTile, 'Science'));
      await tester.pumpAndSettle();
      await _tap(tester, _menuItem('Move folder'));
      await _tap(tester, find.text('Top level'));
      await _waitFor(tester, _enabledNewNotebook());
      expect(find.byTooltip('Collapse folder'), findsNothing);
      expect(_folderTile(tester, 'Science').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);
      await tester.longPress(find.widgetWithText(ListTile, 'Science'));
      await tester.pumpAndSettle();
      await _tap(tester, _menuItem('Move folder'));
      await _tap(
        tester,
        find.descendant(of: picker, matching: find.text('School')),
      );
      await _waitFor(tester, _enabledNewNotebook());
      expect(find.byTooltip('Collapse folder'), findsOneWidget);
      expect(_folderTile(tester, 'Science').selected, isTrue);
      expect(find.text('Physics'), findsOneWidget);

      await _tap(tester, find.text('List'));
      await _waitFor(tester, _enabledNewNotebook());
      await _tap(tester, find.byTooltip('Sort by'));
      await _tap(tester, _menuItem('Date created'));
      await _waitFor(tester, _enabledNewNotebook());
      await _tap(tester, find.text('Settings'));
      await _tap(tester, find.text('Dark'));
      await _tap(tester, find.text('Notebook editor'));
      expect(find.text('Save settings'), findsNothing);
      await _tap(tester, find.text('Template'));
      await _tap(tester, find.byTooltip('Custom color'));
      await tester.enterText(find.byType(TextField).hitTestable(), '#E1F5FB');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Use color'));
      await _tap(tester, find.byTooltip('#ffffff'));
      await _tap(tester, find.byTooltip('#e1f5fb'));
      await _tap(tester, find.text('Ruled'));
      await _tap(tester, find.byType(BackButton));
      await _tap(tester, find.text('Notebook title'));
      await tester.enterText(find.byType(TextField), 'Journal');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _selectSetting(tester, 'Include date', 'None');
      await _tap(tester, find.byType(BackButton));
      await _tap(tester, find.text('Typing'));
      await _tap(tester, find.byTooltip('Bold'));
      await _selectSetting(tester, 'Size', 'Extra Large');
      await tester.ensureVisible(find.byTooltip('Custom color'));
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Custom color'));
      await tester.enterText(find.byType(TextField).hitTestable(), '#123456');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Use color'));
      await _tap(tester, find.byTooltip('#000000'));
      expect(find.byTooltip('#123456'), findsOneWidget);
      await _tap(tester, find.byType(BackButton));
      await _tap(tester, find.text('Handwriting & drawing'));
      expect(find.text('Writing hand'), findsNothing);
      await _tap(tester, find.text('Shape detection'));
      await _tap(tester, find.text('Square root detection'));
      await tester.ensureVisible(find.text('Scribble to erase'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Scribble to erase'));
      await _tap(tester, find.byType(BackButton));
      await _tap(tester, find.text('Gestures'));
      await _tap(tester, find.text('2 finger double tap'));
      await tester.ensureVisible(find.text('Switch to previous tool'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Switch to previous tool'));
      await tester.ensureVisible(find.text('Draw with fingers'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Draw with fingers'));
      await _tap(tester, find.byType(BackButton));
      await _tap(tester, find.byType(BackButton));
      await _waitFor(
        tester,
        find.byWidgetPredicate(
          (w) =>
              w is InlineChoice<NotebookView> && w.value == NotebookView.list,
        ),
      );

      await _restart(tester, app);
      expect(folderLabel, findsOneWidget);
      expect(
        Theme.of(tester.element(_libraryLocation)).brightness,
        Brightness.dark,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is InlineChoice<NotebookView> && w.value == NotebookView.list,
        ),
        findsOneWidget,
      );
      final check = await openLibraryIn(scratch.path);
      final restored = await check.workspace();
      expect(restored.preferences.ascending, isTrue);
      expect(restored.preferences.sortBy.name, 'created');
      expect(restored.preferences.fingerDrawing, isTrue);
      final defaults = restored.preferences.editor!;
      expect(defaults.historyGesture, 1);
      expect(defaults.stylusAction, 1);
      expect(defaults.shapeHold, isFalse);
      expect(defaults.squareRoots, isFalse);
      expect(defaults.scribbleToErase, isFalse);
      expect(defaults.bold, isTrue);
      expect(defaults.fontSize, 48);
      expect(defaults.title, 'Journal');
      expect(defaults.paperRgb, 0xe1f5fb);
      expect(defaults.paperColors, [0xe1f5fb]);
      expect(defaults.fontRgb, 0);
      expect(defaults.fontColors, [0x123456]);
      await _tap(tester, _enabledNewNotebook());
      await _tap(tester, find.text('Create notebook'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Create'));
      await _waitFor(tester, _canvas);
      final journal = tester.widget<EditorScreen>(_editor).controller;
      expect(journal.page.title, defaults.title);
      expect(journal.paper, PagePaper.lined);
      await _returnToLibrary(tester);
      await _waitFor(tester, find.text(defaults.title));
      final created = (await check.workspace()).notebooks.singleWhere(
        (book) => book.title == 'Journal',
      );
      final session = await check.openNotebook(id: created.id);
      expect((await session.loadSnapshot()).paper, PagePaper.lined);
      session.dispose();
      expect(
        restored.folders.singleWhere((folder) => folder.name == 'School').color,
        0x7155a6,
      );
      expect(
        restored.notebooks
            .singleWhere((book) => book.title == folderTitle)
            .folderId,
        restored.folders.singleWhere((folder) => folder.name == 'Science').id,
      );
      check.dispose();

      await _tap(tester, find.byTooltip('Expand folder'));
      await _tap(tester, find.widgetWithText(ListTile, 'Science'));
      await _tap(
        tester,
        find.byKey(const ValueKey('first-notebook')).hitTestable(),
      );
      await _waitFor(tester, find.text('2 of 2'));
      expect(
        tester.widget<EditorScreen>(_editor).controller.leftHanded,
        isFalse,
      );
      expect(
        tester.widget<EditorScreen>(_editor).controller.fingerDrawing,
        isTrue,
      );
      expect(
        tester.getCenter(find.byTooltip('Add page')).dx,
        equals(rightToolbarX),
      );
      expect(find.byTooltip('Eraser').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Paper template').hitTestable(), findsOneWidget);
      final reopened = tester.widget<EditorScreen>(_editor).controller;
      expect(reopened.committed.value.single.path.getBounds(), secondInkBounds);

      await _scrollPages(tester, -1);
      await _waitFor(tester, find.text('1 of 2'));
      expect(reopened.committed.value.single.path.getBounds(), firstInkBounds);
      await _returnToLibrary(tester);
      expect(tester.widget<Text>(_libraryLocation).data, 'Science');

      binding.platformDispatcher.localesTestValue = const [Locale('he')];
      await tester.pumpAndSettle();
      final rtlSearch = find.widgetWithText(
        TextField,
        'חיפוש מחברות, תיקיות וקובצי PDF',
      );
      expect(
        Directionality.of(tester.element(_libraryLocation)),
        TextDirection.rtl,
      );
      expect(
        tester.getCenter(rtlSearch).dx,
        lessThan(tester.getCenter(find.text('הגדרות')).dx),
      );
      tester.view.physicalSize = const Size(800, 1200);
      await tester.pumpAndSettle();
      expect(rtlSearch, findsOneWidget);
      final addPosition = tester.getCenter(_enabledNewNotebook('יצירת מחברת'));
      expect(addPosition.dx, greaterThan(600));
      expect(addPosition.dy, greaterThan(900));
      await _tap(tester, _enabledNewNotebook('יצירת מחברת'));
      final note = find.text('יצירת מחברת');
      final canvasAction = find.text('קנבס אינסופי');
      expect(
        tester.getTopRight(note).dx,
        closeTo(tester.getTopRight(canvasAction).dx, 0.01),
      );
      expect(tester.getCenter(note).dy, lessThan(addPosition.dy));
      expect(
        tester.getCenter(canvasAction).dy,
        lessThan(tester.getCenter(note).dy),
      );
      await tester.tapAt(addPosition);
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      await _tap(tester, _enabledNewNotebook('יצירת מחברת'));
      await _tap(tester, canvasAction);
      await _tap(tester, find.widgetWithText(FilledButton, 'יצירה'));
      await _waitFor(tester, _canvas);
      final board = tester.widget<EditorScreen>(_editor).controller;
      expect(board.infiniteCanvas, isTrue);
      expect(board.page.title, defaults.title);
      expect(board.paper, PagePaper.lined);
      expect(board.page.paperRgb, defaults.paperRgb);
      await _returnToLibrary(tester, newNotebook: 'יצירת מחברת');
      await _tap(tester, find.byTooltip('ניווט בספרייה'));
      expect(
        find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      await _tap(tester, find.byTooltip('סגירת ניווט בספרייה'));
      await _tap(
        tester,
        find.byKey(const ValueKey('first-notebook')).hitTestable(),
      );
      await _waitFor(tester, find.text('1 מתוך 2'));
      expect(tester.getSize(_canvas), const Size(800, 1200));
      expect(find.byTooltip('מחק').hitTestable(), findsOneWidget);
      await _tap(tester, find.byTooltip('תבנית נייר'));
      await tester.ensureVisible(find.text('משבצות צפופות'));
      await _tap(tester, find.text('משבצות צפופות'));
      await _tap(tester, find.text('שמירה'));
      final rtlController = tester.widget<EditorScreen>(_editor).controller;
      await _waitUntil(tester, () => rtlController.canReopen);
      expect(rtlController.paper, PagePaper.denseGrid);
      expect(tester.takeException(), isNull);
      await _returnToLibrary(tester, newNotebook: 'יצירת מחברת');
      await _unmount(tester);
    },
  );
}

int? _p95(Iterable<int> values) {
  final sorted = values.toList()..sort();
  return sorted.isEmpty ? null : sorted[(sorted.length * 0.95).ceil() - 1];
}

Future<Directory> _scratch() async {
  final directory = await Directory.systemTemp.createTemp('rust_note_test_');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

RustNoteApp _app(Directory directory) =>
    RustNoteApp(open: () => openLibraryIn(directory.path));

Future<Directory> _seedLegacy(Directory directory) async {
  final legacy = await Directory('${directory.path}/notebook-v1').create();
  await File('${legacy.path}/manifest.json').writeAsString(_legacyManifest);
  await File('${legacy.path}/stroke-00000001.json')
      .writeAsString(_legacyStroke);
  return legacy;
}

Future<void> _setDates(
  Directory directory,
  String id,
  int created,
  int modified,
) async {
  final file = File('${directory.path}/notebooks-v1/$id/manifest.json');
  final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  data['created_ms'] = DateTime.utc(created).millisecondsSinceEpoch;
  await file.writeAsString(jsonEncode(data));
  await file.setLastModified(DateTime.utc(modified));
}

Future<void> _launch(WidgetTester tester, RustNoteApp app) async {
  await tester.pumpWidget(app);
  await _waitFor(tester, _libraryLocation);
  await tester.pumpAndSettle();
}

Future<void> _restart(WidgetTester tester, RustNoteApp app) async {
  await _unmount(tester);
  await _launch(tester, app);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

Future<void> _name(
  WidgetTester tester,
  String field,
  String value,
  String action, {
  String? color,
}) async {
  await tester.enterText(find.widgetWithText(TextField, field), value);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  if (color != null) {
    await _tap(
      tester,
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == color,
      ),
    );
  }
  await _tap(
    tester,
    field == 'Folder name' ? find.byTooltip(action) : find.text(action),
  );
}

Future<void> _selectSetting(
  WidgetTester tester,
  String title,
  String value,
) async {
  final row = find.widgetWithText(ListTile, title);
  await _tap(
    tester,
    find.descendant(
      of: row,
      matching: find.byWidgetPredicate((widget) => widget is AppMenuButton),
    ),
  );
  await _tap(tester, _menuItem(value));
}

Finder _menuItem(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
);

ListTile _folderTile(WidgetTester tester, String name) =>
    tester.widget<ListTile>(find.widgetWithText(ListTile, name));

Finder _enabledNewNotebook([String title = 'Create notebook']) => find
    .byWidgetPredicate(
      (widget) =>
          widget is FloatingActionButton &&
          widget.tooltip == title &&
          widget.onPressed != null,
    )
    .hitTestable();

Future<void> _pickImport(WidgetTester tester) async {
  await _tap(tester, _enabledNewNotebook());
  await _tap(tester, find.widgetWithText(ElevatedButton, 'Import'));
}

Future<void> _returnToLibrary(
  WidgetTester tester, {
  String newNotebook = 'Create notebook',
}) async {
  final back = MaterialLocalizations.of(tester.element(_editor))
      .backButtonTooltip;
  await _tap(tester, find.byTooltip(back));
  await _waitFor(tester, _enabledNewNotebook(newNotebook));
}

Offset _writingCenter(WidgetTester tester) {
  final inset = tester
      .widget<WritingCanvas>(find.byType(WritingCanvas))
      .topInset;
  return tester.getCenter(_canvas) + Offset(0, inset / 2);
}

Future<void> _scrollPages(WidgetTester tester, int direction) async {
  final size = tester.getSize(_canvas);
  final offset = (size.width / 768 * 1040).clamp(size.height, double.infinity);
  await tester.sendEventToBinding(
    PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: tester.getCenter(_canvas),
      scrollDelta: Offset(0, direction * offset),
    ),
  );
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (finder.evaluate().isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pump();
  }
  final labels = find
      .byType(Text)
      .evaluate()
      .map((element) {
        return (element.widget as Text).data;
      })
      .nonNulls
      .toList();
  fail('Timed out waiting for $finder. Visible labels: $labels');
}

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 100,
}) async {
  for (var attempt = 0; attempt < attempts && !condition(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}
