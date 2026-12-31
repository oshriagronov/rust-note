import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, StandardMethodCodec, SystemChannels;
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart'
    show AnyhowException;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/rendering/page_thumbnail.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/popup_menu.dart';
import 'package:rust_note/features/editor/editor_screen.dart';
import 'package:rust_note/features/editor/editor_toolbar.dart'
    show EditorPalette;
import 'package:rust_note/features/library/editor_settings.dart';
import 'package:rust_note/features/editor/eraser_preview.dart';
import 'package:rust_note/features/editor/laser.dart';
import 'package:rust_note/features/editor/share_sheet.dart';
import 'package:rust_note/features/editor/page_browser.dart';
import 'package:rust_note/features/editor/selection_overlay.dart'
    show LassoOverlay;
import 'package:rust_note/features/editor/stroke_capture.dart'
    show HighlighterOpacity, WritingTool;
import 'package:rust_note/features/editor/writing_canvas.dart';
import 'package:rust_note/features/text_size.dart';
import 'package:rust_note/rendering/artwork_images.dart';
import 'package:rust_note/rendering/ink_path.dart';
import 'package:rust_note/rendering/page_image.dart';

// The default 800 × 600 editor shows one row above the first sheet.
const _pageOrigin = Offset(0, 68);

const _blankPage = PageSnapshot(
  infiniteCanvas: false,
  paper: PagePaper.blank,
  canUndo: false,
  canRedo: false,
  notebookId: 'test-notebook',
  title: 'Test notebook',
  pageId: 1,
  width: 768,
  height: 1024,
  maxStrokeSamples: 16_384,
  strokes: [],
);

class _CountedMark extends InkPath {
  _CountedMark(int id) : super(id: id, rgb: 0, opacity: 1) {
    add(const Offset(100, 100), 2);
  }

  int draws = 0;

  @override
  void draw(Canvas canvas, Map<int, ui.Image> images) {
    draws++;
    super.draw(canvas, images);
  }
}

void registerTextSizeTests() {
  for (final (language, names) in [
    ('en', ['Small', 'Medium', 'Large', 'Extra Large']),
    ('he', ['קטן', 'בינוני', 'גדול', 'גדול מאוד']),
  ]) {
    testWidgets('typing and insertion share four named sizes in $language', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1024, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Widget app(Widget home) => MaterialApp(
        supportedLocales: const [Locale('en'), Locale('he')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        locale: Locale(language),
        home: home,
      );
      Future<void> choose(int index) async {
        await tester.tap(find.byType(TextSizeChoice));
        await tester.pumpAndSettle();
        final rows = find.byType(PopupMenuItem<NoteTextSize>);
        expect(rows, findsNWidgets(4));
        for (final (i, name) in names.indexed) {
          expect(
            find.descendant(of: rows.at(i), matching: find.text(name)),
            findsOneWidget,
          );
        }
        await tester.tap(rows.at(index));
        await tester.pumpAndSettle();
      }

      var defaults = defaultEditor.copyWith(fontSize: 14);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: SingleChildScrollView(
              child: EditorSettings(
                section: EditorSection.typing,
                defaults: defaults,
                fingerDrawing: false,
                onChanged: (value) => defaults = value,
                onFinger: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text(names.first), findsOneWidget);
      expect(defaults.fontSize, 14);
      await choose(3);
      expect(defaults.fontSize, 48);

      double? insertedSize;
      final controller = EditorController(
        page: _blankPage,
        editorDefaults: defaults,
        commitStroke: (_) => fail('Unexpected stroke'),
        reopenPage: () async => _blankPage,
        commitText: (_, _, size, _, _, _) async {
          insertedSize = size;
          return EditorUpdate(
            pageId: 1,
            removed: Uint32List(0),
            restored: [],
            paper: PagePaper.blank,
            canUndo: true,
            canRedo: false,
            durable: true,
          );
        },
      )..selectTool(WritingTool.text);
      addTearDown(controller.dispose);
      await tester.pumpWidget(app(EditorScreen(controller: controller)));
      await tester.pumpAndSettle();
      for (final (index, points) in [16, 24, 36, 48].indexed) {
        await tester.tap(find.byKey(writingSurfaceKey));
        await tester.pumpAndSettle();
        expect(find.text(names.last), findsOneWidget);
        await choose(index);
        expect(find.text(names[index]), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Hello שלום');
        await tester.pump();
        await tester.tap(
          find.text(language == 'he' ? 'הכנסת טקסט' : 'Insert text'),
        );
        await tester.pumpAndSettle();
        expect(insertedSize, points.toDouble());
      }
    });
  }
}

void registerPaletteTests() {
  for (final brightness in Brightness.values) {
    for (final hebrew in [false, true]) {
      testWidgets('neutral pen palette $brightness Hebrew: $hebrew', (
        tester,
      ) async {
        final controller = EditorController(
          page: _blankPage,
          commitStroke: (_) => fail('ink'),
          reopenPage: () async => _blankPage,
        );
        addTearDown(controller.dispose);
        final size = hebrew ? const Size(800, 1200) : const Size(1200, 800);
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(appColors(brightness)),
            locale: Locale(hebrew ? 'he' : 'en'),
            supportedLocales: const [Locale('en'), Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: FittedBox(
              child: SizedBox.fromSize(
                size: size,
                child: EditorScreen(controller: controller),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(hebrew ? 'עט' : 'Pen'));
        await tester.pumpAndSettle();
        for (final rgb in [0x000000, 0xffffff, 0x794fa2]) {
          controller.addColor(rgb);
          await tester.pumpAndSettle();
          final swatch = find.byKey(ValueKey(rgb));
          final button = tester.widget<IconButton>(
            find.descendant(of: swatch, matching: find.byType(IconButton)),
          );
          expect(button.isSelected, isTrue);
          final disc = button.icon as Container;
          final ring = (disc.decoration as BoxDecoration).border! as Border;
          final colors = Theme.of(tester.element(swatch)).colorScheme;
          expect(ring.top.color, colors.primary);
          expect(
            ((disc.child as DecoratedBox).decoration as BoxDecoration).color,
            Color(0xff000000 | rgb),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

void main() {
  testWidgets('Each text edge resizes independently without scaling type', (
    tester,
  ) async {
    FontFormat? saved;
    double? savedSize;
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('stroke'),
      reopenPage: () async => _blankPage,
      commitText: (_, _, size, _, format, _) async {
        saved = format;
        savedSize = size;
        return EditorUpdate(
          pageId: 1,
          removed: Uint32List(0),
          restored: [],
          paper: PagePaper.blank,
          canUndo: true,
          canRedo: false,
          durable: true,
        );
      },
    )..selectTool(WritingTool.text);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(170, 240));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(
      field,
      'One two three four five six seven eight nine ten',
    );
    await tester.pumpAndSettle();
    final font = tester.widget<TextField>(field).style!.fontSize;
    Finder grip(String name) => find.byKey(ValueKey('text-resize-$name'));
    Offset center(String name) => tester.getCenter(grip(name));
    for (final (name, opposite, drag) in [
      ('right', 'left', const Offset(-110, 0)),
      ('left', 'right', const Offset(-40, 0)),
      ('bottom', 'top', const Offset(0, 65)),
      ('top', 'bottom', const Offset(0, -40)),
    ]) {
      // A narrower field can wrap onto more lines, moving both side grips down.
      double axis(Offset point) => drag.dx == 0 ? point.dy : point.dx;
      final before = axis(center(name));
      final fixed = axis(center(opposite));
      await tester.drag(grip(name), drag);
      await tester.pumpAndSettle();
      expect(
        (axis(center(name)) - before - axis(drag)).abs(),
        lessThan(2),
        reason: name,
      );
      expect(
        (axis(center(opposite)) - fixed).abs(),
        lessThan(2),
        reason: opposite,
      );
      expect(tester.widget<TextField>(field).style!.fontSize, font);
    }
    await tester.tap(find.text('Insert text'));
    await tester.pumpAndSettle();
    expect(savedSize, NoteTextSize.small.points.toDouble());
    expect(saved!.frame!.width, lessThan(420));
    expect(saved!.frame!.height, greaterThan(100));
  });

  testWidgets(
    'Edit text in place, cancel, then save format and Auto Ink above keyboard',
    (tester) async {
      int? savedId;
      int? savedRgb;
      FontFormat? savedStyle;
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (_) => fail('stroke'),
        reopenPage: () async => _blankPage,
        hitTestLasso: (_) async => Uint32List(0),
        transformSelection: (_, _) => fail('unexpected transform'),
        commitText: (_, text, size, rgb, format, id) async {
          savedId = id;
          savedRgb = rgb;
          savedStyle = format;
          expect(size, 19);
          expect(text, 'שלום Test');
          return EditorUpdate(
            pageId: 1,
            removed: Uint32List.fromList([7]),
            restored: [],
            paper: PagePaper.blank,
            canUndo: true,
            canRedo: false,
            durable: true,
          );
        },
      )..selectTool(WritingTool.text);
      addTearDown(controller.dispose);
      controller.committed.value = [
        InkPath(
          id: 7,
          rgb: 0x3364c2,
          opacity: 1,
          media: const RenderedMedia(
            x: 200,
            y: 140,
            width: 200,
            height: 82,
            label: 'Old',
            fontSize: 19,
            format: FontFormat(
              bold: false,
              italic: true,
              underline: false,
              spacing: 12,
            ),
            transform: SelectionTransform(a: 1, b: 0, tx: 0, ty: 0),
          ),
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> edit() async {
        await tester.tapAt(_pageOrigin + const Offset(300, 180));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.controller!.text, 'Old');
        expect(field.decoration!.filled, isFalse);
      }

      await edit();
      await tester.enterText(find.byType(TextField), 'Discard');
      await tap(find.byIcon(AppIcons.x).last);
      expect(savedId, isNull);
      await edit();
      tester.view.viewInsets = FakeViewPadding(
        bottom: 210 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('Save')).dy, lessThan(390));
      await tester.enterText(find.byType(TextField), 'שלום Test');
      await tester.pump();
      await tap(find.byTooltip('Bold'));
      await tap(find.byTooltip('Underline'));
      await tap(find.byTooltip('Center'));
      await tap(find.byTooltip('Text color'));
      await tap(find.byTooltip('#A15BC5').first);
      expect(
        tester.widget<TextField>(find.byType(TextField)).style!.color,
        const Color(0xffa15bc5),
      );
      expect(controller.textColor, autoInk);
      await tap(find.byTooltip('Text color'));
      await tap(find.byTooltip('Auto Ink'));
      await tap(find.text('Save'));
      expect(savedId, 7);
      expect(savedRgb, autoInk);
      expect(
        savedStyle,
        const FontFormat(
          bold: true,
          italic: true,
          underline: true,
          spacing: 12,
          alignment: 2,
        ),
      );
    },
  );
  registerPaletteTests();

  for (final tool in [
    WritingTool.pen,
    WritingTool.fountain,
    WritingTool.pencil,
  ]) {
    test(
      'connected cursive with $tool never requests erasure over ink',
      () async {
        final saved = <StrokeInput>[];
        final controller = EditorController(
          page: _blankPage,
          reopenPage: () async => _blankPage,
          commitStroke: (input) async {
            saved.add(input);
            return _update(input, saved.length);
          },
          eraseScribble: (_) => fail('Cursive sent to eraser'),
        )..selectTool(tool);
        addTearDown(controller.dispose);
        const kind = PointerDeviceKind.stylus;
        Future<void> write(List<Offset> path) async {
          final count = saved.length;
          controller.start(const PointerDownEvent(kind: kind), path.first);
          for (final p in path.skip(1)) {
            controller.move(PointerMoveEvent(kind: kind, position: p), p);
          }
          controller.end(const PointerUpEvent(kind: kind), path.last);
          await Future<void>.delayed(Duration.zero);
          expect(saved, hasLength(count + 1), reason: path.toString());
          expect(controller.saveError, isNull);
        }

        for (final scale in [.6, 1.0, 2.0]) {
          for (final path in const [
            // Looped e with a rising connector.
            [
              Offset(0, 16),
              Offset(10, 10),
              Offset(8, 6),
              Offset(3, 7),
              Offset(1, 13),
              Offset(5, 18),
              Offset(12, 17),
              Offset(19, 11),
            ],
            // Tall loop flowing into a second letter.
            [
              Offset(0, 24),
              Offset(11, 3),
              Offset(14, 1),
              Offset(15, 6),
              Offset(6, 24),
              Offset(10, 28),
              Offset(22, 17),
              Offset(24, 26),
              Offset(34, 20),
            ],
            // Uneven joined m and n humps.
            [
              Offset(0, 20),
              Offset(6, 5),
              Offset(8, 20),
              Offset(16, 6),
              Offset(19, 18),
              Offset(26, 8),
              Offset(28, 21),
              Offset(39, 10),
              Offset(42, 19),
              Offset(49, 14),
            ],
          ]) {
            Offset map(Offset p) => const Offset(50, 50) + p * scale;
            await write([map(const Offset(0, 12)), map(const Offset(50, 12))]);
            await write(path.map(map).toList());
          }
        }
      },
    );

    test(
      'scribble with $tool resolves after queued ink and keeps misses',
      () async {
        final first = Completer<StrokeUpdate>();
        final saved = <StrokeInput>[];
        var attempts = 0;
        final controller = EditorController(
          page: _blankPage,
          reopenPage: () async => _blankPage,
          commitStroke: (input) async {
            saved.add(input);
            return saved.length == 1
                ? first.future
                : _update(input, saved.length);
          },
          eraseScribble: (points) async {
            attempts++;
            return EditorUpdate(
              pageId: 1,
              removed: Uint32List.fromList(attempts == 1 ? [1] : []),
              restored: [],
              paper: PagePaper.blank,
              canUndo: true,
              canRedo: false,
              durable: true,
            );
          },
        )..selectTool(tool);
        addTearDown(controller.dispose);
        void draw(List<Offset> path) {
          const kind = PointerDeviceKind.stylus;
          controller.start(const PointerDownEvent(kind: kind), path.first);
          for (final p in path.skip(1)) {
            controller.move(PointerMoveEvent(kind: kind, position: p), p);
          }
          controller.end(const PointerUpEvent(kind: kind), path.last);
        }

        const sweep = [
          Offset(20, 20),
          Offset(90, 24),
          Offset(20, 28),
          Offset(90, 32),
          Offset(20, 36),
        ];
        draw(const [Offset(55, 10), Offset(55, 50)]);
        draw(sweep);
        expect(attempts, 0);
        first.complete(_update(saved.first, 1));
        await Future<void>.delayed(Duration.zero);
        expect(attempts, 1);
        expect(saved, hasLength(1));
        expect(controller.committed.value, isEmpty);
        expect(controller.preview.value, isEmpty);
        expect(controller.tool, tool);
        expect(controller.canUndo, isTrue);

        draw(sweep);
        await Future<void>.delayed(Duration.zero);
        expect(attempts, 1);
        draw(sweep.map((p) => p + const Offset(0, 100)).toList());
        await Future<void>.delayed(Duration.zero);
        expect(attempts, 2);
        expect(saved, hasLength(3));
        draw([
          for (var i = 0; i < 9; i++) Offset(10.0 + 10 * i, i.isEven ? 20 : 60),
        ]);
        controller.selectTool(WritingTool.highlighter);
        draw(sweep);
        await Future<void>.delayed(Duration.zero);
        expect(attempts, 2);
        expect(saved, hasLength(5));
      },
    );
  }

  testWidgets(
    'a brief stylus scrawl through the writing surface clears ink on lift',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitStroke: (input) async => _update(input, 1),
        eraseScribble: (points) async {
          expect(points.length, greaterThanOrEqualTo(4));
          return EditorUpdate(
            pageId: 1,
            removed: Uint32List.fromList([1]),
            restored: [],
            paper: PagePaper.blank,
            canUndo: true,
            canRedo: false,
            durable: true,
          );
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.byKey(writingSurfaceKey));
      const stylus = PointerDeviceKind.stylus;
      await tester.dragFrom(
        center - const Offset(24, 0),
        const Offset(48, 0),
        kind: stylus,
      );
      await tester.pumpAndSettle();
      expect(controller.committed.value, hasLength(1));
      final pen = await tester.startGesture(
        center + const Offset(-6, -6),
        kind: stylus,
      );
      for (final point in const [Offset(7, 6), Offset(-5, 5), Offset(5, -4)]) {
        await pen.moveTo(center + point);
        await tester.pump(const Duration(milliseconds: 12));
      }
      await pen.up();
      await tester.pumpAndSettle();
      expect(controller.saveError, isNull);
      expect(controller.committed.value, isEmpty);
      expect(controller.preview.value, isEmpty);
    },
  );

  test('disabled scribble to erase keeps the gesture as handwriting', () async {
    var saves = 0;
    final controller = EditorController(
      page: _blankPage,
      editorDefaults: defaultEditor.copyWith(scribbleToErase: false),
      reopenPage: () async => _blankPage,
      commitStroke: (input) async => _update(input, ++saves),
      eraseScribble: (_) => fail('disabled'),
    );
    addTearDown(controller.dispose);
    for (var i = 0; i < 2; i++) {
      const kind = PointerDeviceKind.stylus;
      controller.start(
        const PointerDownEvent(kind: kind),
        const Offset(20, 20),
      );
      for (final x in [90.0, 20.0, 90.0, 20.0]) {
        controller.move(const PointerMoveEvent(kind: kind), Offset(x, 20));
      }
      controller.end(const PointerUpEvent(kind: kind), const Offset(20, 20));
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.committed.value, hasLength(2));
  });
  for (final brightness in Brightness.values) {
    test('neutral surfaces and readable controls in $brightness', () {
      final colors = appColors(brightness);
      for (final (foreground, background) in [
        (colors.onSurface, colors.surface),
        (colors.onSurfaceVariant, colors.surfaceContainerHigh),
        (colors.primary, colors.surface),
        (colors.onPrimary, colors.primary),
        (colors.onSecondaryContainer, colors.secondaryContainer),
      ]) {
        for (final color in [foreground, background]) {
          expect(color.r, closeTo(color.g, .005));
          expect(color.g, closeTo(color.b, .005));
        }
        final a = foreground.computeLuminance() + .05;
        final b = background.computeLuminance() + .05;
        expect(math.max(a, b) / math.min(a, b), greaterThanOrEqualTo(4.5));
      }
    });
  }
  test('older typing defaults use the nearest named size for new text', () {
    for (final (saved, expected) in [
      (8, 16),
      (14, 16),
      (20, 16),
      (23, 24),
      (37, 36),
      (72, 48),
    ]) {
      expect(NoteTextSize.nearest(saved).points, expected);
    }
  });

  registerTextSizeTests();

  testWidgets('note view applies and releases system preferences', (
    tester,
  ) async {
    const channel = MethodChannel('org.rustnote/note_view');
    final calls = <Map<Object?, Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'configure');
      calls.add(call.arguments as Map<Object?, Object?>);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) async => throw StateError('Unexpected stroke'),
      reopenPage: () async => _blankPage,
      editorDefaults: defaultEditor.copyWith(
        contentMatchesTheme: true,
        keepDeviceAwake: true,
        hideStatusBar: true,
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: EditorScreen(controller: controller),
      ),
    );
    expect(
      find.ancestor(
        of: find.byKey(writingSurfaceKey),
        matching: find.byType(ColorFiltered),
      ),
      findsNothing,
    );
    expect(calls.single, {'awake': true, 'status': true, 'navigation': false});
    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls.last, {'awake': false, 'status': false, 'navigation': false});
  });

  test(
    'Auto Ink follows displayed paper contrast, including colored paper',
    () {
      expect(useWhiteInk(0x757575, []), isTrue);
      expect(useWhiteInk(0x767676, []), isFalse);
      expect(useWhiteInk(0x0000ff, []), isTrue);
      expect(useWhiteInk(0xffff00, []), isFalse);
      expect(useWhiteInk(0, [], inverted: true), isFalse);
      expect(useWhiteInk(0xffffff, [], inverted: true), isTrue);
    },
  );

  test(
    'Auto Ink stays pinned and out of recents across tools and reopening',
    () {
      final saved = <String, ToolSelection>{};
      EditorController open() => EditorController(
        page: _blankPage,
        commitStroke: (_) => fail('ink'),
        reopenPage: () async => _blankPage,
        toolSelections: saved.values.toList(),
        onToolPreferencesChanged: (s, _) {
          saved[s.tool] = s;
        },
      );
      final controller = open();
      addTearDown(controller.dispose);
      for (final tool in [
        WritingTool.pen,
        WritingTool.fountain,
        WritingTool.pencil,
        WritingTool.text,
      ]) {
        controller.selectTool(tool);
        expect(controller.color, autoInk);
        final palette = controller.swatches.toList();
        expect(palette, hasLength(2));
        controller.selectColor(0);
        controller.selectColor(0xffffff);
        controller.selectColor(autoInk);
        controller.removeColor(autoInk);
        controller.replaceColor(autoInk, 1);
        controller.replaceColor(palette.first, autoInk);
        expect(controller.swatches, palette);
        expect(controller.recentColors, [0xffffff, 0]);
      }
      for (final tool in [WritingTool.laser, WritingTool.highlighter]) {
        controller.selectTool(tool);
        controller.selectColor(autoInk);
        expect(controller.color, tool.rgb);
      }
      expect(saved.values.map((s) => s.color), everyElement(autoInk));
      final again = open();
      addTearDown(again.dispose);
      expect(again.textColor, autoInk);
      expect(again.recentColors, isEmpty);
    },
  );

  for (final fixed in [false, true]) {
    testWidgets(
      'theme preserves full-page PNG and respects fixed=$fixed for ink',
      (tester) async {
        final png = (await tester.runAsync(
          () => renderPageImage(
            size: const Size(16, 16),
            paper: PagePaper.blank,
            marks: [
              InkPath(id: 1, rgb: 0x006677, opacity: 1)
                ..add(const Offset(8, 8), 16),
            ],
            infiniteCanvas: false,
            jpeg: false,
          ),
        ))!;
        final controller = EditorController(
          page: _blankPage,
          editorDefaults: defaultEditor.copyWith(contentMatchesTheme: true),
          commitStroke: (_) => fail('unexpected stroke'),
          reopenPage: () async => _blankPage,
        );
        addTearDown(controller.dispose);
        controller.committed.value = [
          InkPath(
            id: 1,
            rgb: 0,
            opacity: 1,
            media: RenderedMedia(
              x: 0,
              y: 0,
              width: 768,
              height: 1024,
              fixed: fixed,
              png: png,
              transform: const SelectionTransform(a: 1, b: 0, tx: 0, ty: 0),
            ),
          ),
          InkPath(id: 3, rgb: 0, opacity: 1)
            ..add(const Offset(580, 288), 8)
            ..add(const Offset(660, 288), 8),
          InkPath(id: 2, rgb: autoInk, opacity: 1)
            ..add(const Offset(340, 288), 8)
            ..add(const Offset(440, 288), 8),
        ];
        controller.preview.value = [
          InkPath(rgb: autoInk, opacity: 1)
            ..add(const Offset(470, 288), 8)
            ..add(const Offset(550, 288), 8),
        ];
        final key = GlobalKey();
        await tester.runAsync(() async {
          for (final dark in [true, false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: dark ? ThemeData.dark() : ThemeData.light(),
                home: RepaintBoundary(
                  key: key,
                  child: EditorScreen(controller: controller),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            for (var attempt = 0; attempt < 30; attempt++) {
              await tester.pump();
              final image = boundary.toImageSync();
              final bytes = (await image.toByteData())!;
              image.dispose();
              int pixel(int x) => bytes.getUint32(
                ((300 + _pageOrigin.dy.toInt()) * 800 + x) * 4,
              );
              if (pixel(300) != 0x006677ff && attempt < 29) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
                continue;
              }
              expect(pixel(300), 0x006677ff);
              final ink = dark && !fixed ? 0xffffffff : 0x000000ff;
              expect(pixel(400), ink, reason: 'saved ink');
              expect(pixel(520), ink, reason: 'live ink');
              expect(pixel(620), 0x000000ff, reason: 'manual black');
              break;
            }
          }
        });
      },
    );
  }

  testWidgets('crossing pages leaves the Pages warmup alone after 400 ms', (
    tester,
  ) async {
    final pending = Completer<PagePreview>();
    final requests = <int>[];
    final controller = EditorController(
      page: _blankPage,
      pages: const [
        PageSize(id: 1, width: 768, height: 1024),
        PageSize(id: 2, width: 768, height: 1024),
      ],
      commitStroke: (_) => fail('unexpected ink'),
      reopenPage: () async => _blankPage,
      loadPage: (id) async => PageSnapshot(
        infiniteCanvas: false,
        paper: PagePaper.blank,
        canUndo: false,
        canRedo: false,
        notebookId: 'test-notebook',
        title: 'Test notebook',
        pageId: id,
        width: 768,
        height: 1024,
        maxStrokeSamples: 16384,
        strokes: [],
      ),
      loadPagePreview: (id) {
        requests.add(id);
        return pending.future;
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    Future<void> scroll(double dy) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(writingSurfaceKey)),
          scrollDelta: Offset(0, dy),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    await tester.pump(const Duration(milliseconds: 350));
    await scroll(30);
    await tester.pump(const Duration(milliseconds: 70));
    expect(requests, isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    // Rasterizing the open page finishes outside the fake clock.
    for (var i = 0; i < 100 && requests.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(requests, [2]);
    for (final dy in [900.0, -900.0]) {
      await scroll(dy);
      expect(controller.pageNumber, dy > 0 ? 2 : 1);
      await tester.pump(const Duration(milliseconds: 420));
    }
    expect(requests, [2]);
  });

  for (final rtl in [false, true]) {
    for (final top in [false, true]) {
      testWidgets('compact toolbars adapt to rotation (top: $top, RTL: $rtl)', (
        tester,
      ) async {
        final saved = <StrokeInput>[];
        final controller = EditorController(
          page: _blankPage,
          editorDefaults: defaultEditor.copyWith(toolbarAtTop: top),
          commitText: (_, _, _, _, _, _) => fail('unexpected text'),
          commitImage: (_, _) => fail('unexpected image'),
          commitStroke: (stroke) async {
            saved.add(stroke);
            return _update(stroke, saved.length);
          },
          reopenPage: () async => _blankPage,
          loadPagePreview: (_) => fail('unexpected preview'),
          exportPdf: (_) => fail('unexpected export'),
          addPage: () => fail('unexpected page'),
        );
        addTearDown(controller.dispose);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(1194, 834));
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(rtl ? 'he' : 'en'),
            supportedLocales: const [Locale('en'), Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: EditorScreen(controller: controller, showLibrary: true),
          ),
        );
        await tester.pumpAndSettle();
        final pen = find.byTooltip(rtl ? 'עט' : 'Pen');
        final pages = find.byTooltip(rtl ? 'עמודים' : 'Pages');
        final share = find.byTooltip(rtl ? 'שיתוף' : 'Share');
        for (final width in [1194.0, 834.0, 800.0, 768.0, 360.0]) {
          await tester.binding.setSurfaceSize(
            Size(width, width == 1194 ? 834 : 1194),
          );
          await tester.pumpAndSettle();
          final first = tester.getCenter(pages);
          final last = tester.getCenter(share);
          final writing = tester.getRect(
            find.ancestor(of: pen, matching: find.byType(EditorPalette)),
          );
          final actions = tester.getRect(
            find.ancestor(of: pages, matching: find.byType(EditorPalette)),
          );
          // Write four screen pixels into the sheet without moving it.
          final before = saved.length;
          final start = Offset(width / 2, writing.bottom + 14);
          await tester.dragFrom(
            start,
            const Offset(32, 0),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(saved, hasLength(before + 1));
          final size = tester.getSize(find.byKey(writingSurfaceKey));
          final scale = math.max(size.width / 768, size.height / 1024);
          expect(saved.last.samples.first.y * scale, closeTo(4, .01));
          expect(writing.size, const Size(432, 48));
          expect(actions.size, top ? const Size(288, 48) : const Size(48, 288));
          final visible = width == 360
              ? tester.getRect(
                  find.ancestor(
                    of: pen,
                    matching: find.byType(SingleChildScrollView),
                  ),
                )
              : writing;
          expect(visible.overlaps(actions), isFalse);
          if (top) {
            expect(first.dy, last.dy);
            expect(first.dx > last.dx, rtl);
            expect(writing.top, actions.top + (width < 800 ? 54 : 0));
          } else {
            expect(first.dx, last.dx);
            expect(first.dy, lessThan(last.dy));
          }
          for (final control in [pen, pages, share]) {
            final button = find.ancestor(
              of: control,
              matching: find.byType(IconButton),
            );
            expect(tester.getSize(button), const Size.square(48));
            expect(
              tester.getSemantics(button).getSemanticsData().tooltip,
              isNotEmpty,
            );
          }
          expect(pages.hitTestable(), findsOneWidget);
          expect(share.hitTestable(), findsOneWidget);
          expect(pen.hitTestable(), findsOneWidget);
          final photo = find.byTooltip(rtl ? 'הוספת תמונה' : 'Add photo');
          if (width == 360) {
            await tester.ensureVisible(photo);
            await tester.pumpAndSettle();
          }
          expect(photo.hitTestable(), findsOneWidget);
        }
      });
    }
  }

  testWidgets('left toolbar packs canvas actions without page controls', (
    tester,
  ) async {
    final controller = EditorController(
      page: const PageSnapshot(
        infiniteCanvas: true,
        paper: PagePaper.blank,
        canUndo: false,
        canRedo: false,
        notebookId: 'canvas',
        title: 'Canvas',
        pageId: 1,
        width: 32768,
        height: 32768,
        maxStrokeSamples: 16_384,
        strokes: [],
      ),
      leftHanded: true,
      commitStroke: (_) => fail('unexpected stroke'),
      reopenPage: () => fail('unexpected reopen'),
      loadPagePreview: (_) => fail('unexpected preview'),
      addPage: () => fail('unexpected page'),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pages'), findsNothing);
    expect(find.byTooltip('Add page'), findsNothing);
    expect(find.byTooltip('Fit drawing'), findsNothing);
    final paper = tester.getCenter(find.byTooltip('Paper template'));
    final undo = tester.getCenter(find.byTooltip('Undo'));
    final redo = tester.getCenter(find.byTooltip('Redo'));
    expect(undo.dx, lessThan(tester.getCenter(find.byType(EditorScreen)).dx));
    expect(undo, Offset.lerp(paper, redo, 0.5));
  });

  testWidgets('Pages reveals ready thumbnails together and reuses them', (
    tester,
  ) async {
    final preview = Completer<PagePreview>();
    final requests = <int>[];
    final controller = EditorController(
      page: _blankPage,
      pages: const [
        PageSize(id: 1, width: 768, height: 1024),
        PageSize(id: 2, width: 768, height: 1024),
      ],
      commitStroke: (input) async => _update(input, 1),
      reopenPage: () async => _blankPage,
      managePage: ({required pageId, required action, destination, paper}) =>
          fail('unexpected page edit'),
      setPaper: (_) => fail('unexpected paper change'),
      loadPagePreview: (id) {
        requests.add(id);
        return preview.future;
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pump(const Duration(milliseconds: 450));
    // Rasterizing the open page finishes outside the fake clock.
    for (var i = 0; i < 100 && requests.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(requests, [2]);
    await tester.tap(find.byTooltip('Paper template'));
    await tester.pumpAndSettle();
    expect(
      (DialogTheme.of(tester.element(find.text('Templates'))).shape!
              as RoundedRectangleBorder)
          .borderRadius,
      BorderRadius.circular(22),
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Pages'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(PageBrowser), findsNothing);
    preview.complete(
      const PagePreview(
        width: 768,
        height: 1024,
        paper: PagePaper.blank,
        strokes: [],
      ),
    );
    final browser = find.byType(PageBrowser);
    for (var i = 0; i < 30 && browser.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    void expectReady() {
      expect(browser, findsOneWidget);
      expect(
        (DialogTheme.of(tester.element(browser)).shape!
                as RoundedRectangleBorder)
            .borderRadius,
        BorderRadius.circular(22),
      );
      final tiles = tester.widgetList<RawImage>(
        find.descendant(of: browser, matching: find.byType(RawImage)),
      );
      expect(tiles, hasLength(2));
      expect(tiles.map((tile) => tile.image), everyElement(isNotNull));
      expect(
        find.descendant(
          of: browser,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
    }

    expectReady();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Page 1 options'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuActionIcon), findsNWidgets(6));
    expect(tester.getSize(find.byType(PopupSurface)).width, compactMenuWidth);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close pages'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Pages'));
    await tester.pumpAndSettle();
    expectReady();
    expect(requests, [2]);

    await tester.tap(find.byTooltip('Close pages'));
    await tester.pumpAndSettle();
    final pen = await tester.startGesture(
      tester.getCenter(find.byKey(writingSurfaceKey)),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(50, 50));
    await pen.up();
    await tester.pump();
    expect(controller.committed.value, hasLength(1));
    await tester.pump(const Duration(milliseconds: 450));
    // The open page draws from the canvas without another transfer.
    expect(requests, [2]);
    await tester.tap(find.byTooltip('Pages'));
    await tester.pump();
    for (var i = 0; i < 30 && browser.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
    expectReady();
    final sheet = tester
        .widgetList<PageThumbnail>(
          find.descendant(of: browser, matching: find.byType(PageThumbnail)),
        )
        .first;
    expect(sheet.marks, same(controller.committed.value));
    expect(requests, [2]);
  });

  testWidgets('page range survives format switches and blocks empty exports', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('stroke'),
      reopenPage: () async => _blankPage,
      pages: [
        for (final id in [1, 7, 4]) PageSize(id: id, width: 768, height: 1024),
      ],
      loadPagePreview: (_) async => const PagePreview(
        width: 1024,
        height: 768,
        paper: PagePaper.blank,
        strokes: [],
      ),
    );
    addTearDown(controller.dispose);
    ShareChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(const ColorScheme.dark()),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showAppDialog<ShareChoice>(
                  context: context,
                  builder: (_) => Dialog(
                    child: ShareSheet(
                      controller: controller,
                      title: 'Test',
                      canvas: false,
                      allowNote: true,
                      label: (en, _) => en,
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Open'));
    final theme = DialogTheme.of(tester.element(find.byType(ShareSheet)));
    expect(
      theme.shape,
      roundedPopupTheme(appTheme(const ColorScheme.dark()))
          .popupMenuTheme
          .shape,
    );
    expect(theme.backgroundColor, const Color(0xff151515));
    expect(find.text('All'), findsOneWidget);
    await tap(find.text('Page range'));
    expect(
      DialogTheme.of(tester.element(find.text('Deselect All'))).shape,
      theme.shape,
    );
    await tap(find.text('Deselect All'));
    expect(find.text('0 of 3 selected'), findsOneWidget);
    await tap(find.byType(BackButton));
    await tap(find.text('Share PDF'));
    expect(find.text('Page range'), findsOneWidget);
    await tap(find.text('Page range'));
    await tap(find.text('Select All'));
    await tap(find.bySemanticsLabel('Select page 2'));
    await tap(find.byType(BackButton));
    for (final type in ['JPG', 'PNG', 'Notebook']) {
      await tap(find.widgetWithText(ChoiceChip, type));
      expect(find.text('2 of 3 selected'), findsOneWidget);
    }
    await tap(find.text('Share Notebook'));
    expect(result?.numbers, [1, 3]);
  });

  testWidgets(
    'holding and dragging a thumbnail reorders it without opening it',
    (tester) async {
      final pages = [
        for (var id = 1; id <= 15; id++)
          PageSize(id: id, width: 768, height: 1024),
      ];
      final controller = EditorController(
        page: _blankPage,
        pages: pages,
        commitStroke: (_) => fail('unexpected stroke'),
        reopenPage: () async => _blankPage,
        loadPage: (_) async => _blankPage,
        loadSizes: () async => pages,
        movePages: (ids, destination) async {
          expect(ids, [1]);
          final from = pages.indexWhere((page) => page.id == 1);
          pages.insert(destination, pages.removeAt(from));
          return true;
        },
        deletePages: (_) => fail('unexpected deletion'),
        loadPagePreview: (_) async => const PagePreview(
          width: 768,
          height: 1024,
          paper: PagePaper.blank,
          strokes: [],
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => PageBrowser(
                controller: controller,
                label: (en, he) => en,
                onSelect: (_) => fail('opened instead of selecting'),
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final start = tester.getCenter(find.bySemanticsLabel('Open page 1'));
      final target = tester.getCenter(find.bySemanticsLabel('Open page 2'));
      final drag = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 650));
      await drag.moveTo(target + const Offset(25, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final neighbor = find.byWidgetPredicate(
        (widget) => widget is PageTile && widget.name == 'Open page 2',
      );
      final movingNeighbor = tester.getCenter(neighbor);
      expect(movingNeighbor.dx, inExclusiveRange(start.dx, target.dx));
      expect(controller.pageIdAt(0), 1);
      await tester.pumpAndSettle();
      expect(tester.getCenter(neighbor), start);
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.pageNumber, 2);
      expect(controller.pageIdAt(0), 2);

      final grid = find.byType(GridView);
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      final acrossRows = await tester.startGesture(target);
      await tester.pump(const Duration(milliseconds: 650));
      await acrossRows.moveTo(
        Offset(target.dx, tester.getBottomLeft(grid).dy - 8),
      );
      for (var frame = 0; frame < 80; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(scrollable.position.extentAfter, 0);
      final last = tester.getCenter(find.bySemanticsLabel('Open page 15'));
      await acrossRows.moveTo(last + const Offset(25, 0));
      await tester.pump();
      await acrossRows.up();
      await tester.pumpAndSettle();
      expect(controller.pageNumber, 15);
    },
  );

  test('late page loads preserve the notebook template and undo restores mixed paper', () async {
    final pending = Completer<PageSnapshot>();
    EditorUpdate papers(PagePaper first, PagePaper second) => EditorUpdate(
      pageId: 1,
      removed: Uint32List(0),
      restored: [],
      paper: first,
      pagePapers: [first, second],
      canUndo: true,
      canRedo: false,
      durable: true,
    );
    final controller = EditorController(
      page: _blankPage,
      pages: const [
        PageSize(id: 1, width: 768, height: 1024),
        PageSize(id: 2, width: 768, height: 1024),
      ],
      commitStroke: (_) => fail('unexpected ink'),
      reopenPage: () async => _blankPage,
      loadPage: (_) => pending.future,
      setPaper: (paper) async => papers(paper, paper),
      stepHistory: (_) async => papers(PagePaper.blank, PagePaper.lined),
    );
    addTearDown(controller.dispose);
    controller.syncViewport({1, 2}, 1);
    await controller.changePaper(PagePaper.grid);
    pending.complete(
      const PageSnapshot(
        infiniteCanvas: false,
        paper: PagePaper.lined,
        canUndo: true,
        canRedo: false,
        notebookId: 'test-notebook',
        title: 'Test notebook',
        pageId: 2,
        width: 768,
        height: 1024,
        maxStrokeSamples: 16384,
        strokes: [],
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.artworkAt(2)?.paper, PagePaper.grid);
    expect(controller.activatePage(2), isTrue);
    expect(controller.paper, PagePaper.grid);
    expect(controller.activatePage(1), isTrue);
    await controller.editHistory(PageEdit.undo);
    expect(controller.paper, PagePaper.blank);
    expect(controller.artworkAt(2)?.paper, PagePaper.lined);
  });

  testWidgets(
    'toolbar outlines, tinted selection and ink follow the active tool',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        commitText: (_, _, _, _, _, _) => fail('unexpected text'),
        commitImage: (_, _) => fail('unexpected image'),
        commitStroke: (_) => fail('unexpected ink'),
        reopenPage: () async => _blankPage,
        erase: (_, _, _) => fail('unexpected erase'),
        hitTestLasso: (_) => fail('unexpected lasso'),
        transformSelection: (_, _) => fail('unexpected transform'),
      )..selectColor(0x3364c2);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(appColors(Brightness.light)),
          home: EditorScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      Future<ByteData> renderIcon(String name) async {
        final icon = tester.widget<CustomPaint>(
          find
              .descendant(
                of: find.byTooltip(name),
                matching: find.byType(CustomPaint),
              )
              .last,
        );
        final recorder = ui.PictureRecorder();
        // Sample the same artwork coordinates at any displayed icon size.
        icon.painter!.paint(
          Canvas(recorder)..scale(160 / icon.size.width),
          icon.size,
        );
        final picture = recorder.endRecording();
        final image = picture.toImageSync(160, 160);
        final bytes = await tester.runAsync(() => image.toByteData());
        image.dispose();
        picture.dispose();
        return bytes!;
      }

      int pixel(ByteData data, int x, int y) =>
          data.getUint32((y * 160 + x) * 4);
      for (final (tool, name) in [
        (WritingTool.pen, 'Pen'),
        (WritingTool.fountain, 'Fountain pen'),
        (WritingTool.pencil, 'Pencil'),
        (WritingTool.highlighter, 'Highlighter'),
        (WritingTool.eraser, 'Eraser'),
        (WritingTool.laser, 'Laser pointer'),
        (WritingTool.lasso, 'Lasso'),
        (WritingTool.text, 'Text'),
      ]) {
        controller.selectTool(
          tool == WritingTool.pen ? WritingTool.pencil : WritingTool.pen,
        );
        await tester.pumpAndSettle();
        final before = await renderIcon(name);
        expect(pixel(before, 80, 154), 0, reason: name);
        expect(pixel(before, 24, 28), 0, reason: name);
        controller.selectTool(tool);
        final writing = tool.width > 0 && tool != WritingTool.eraser;
        if (writing) controller.selectColor(0x3364c2);
        await tester.pumpAndSettle();
        final after = await renderIcon(name);
        expect(
          pixel(after, 24, 28) & 255,
          inInclusiveRange(30, 45),
          reason: name,
        );
        expect(pixel(after, 80, 154) & 255, 255, reason: name);
        if (tool == WritingTool.lasso) {
          expect(pixel(after, 80, 154), 0x191919ff);
        }
        if (writing || tool == WritingTool.eraser) {
          final expected = writing ? 0x3364c2ff : 0x3884dfff;
          expect(pixel(after, 80, 154), expected, reason: name);
          final x = tool == WritingTool.laser ? 54 : 91;
          final y = 156 - x;
          expect(pixel(before, x, y), 0, reason: name);
          expect(pixel(after, x, y), expected, reason: name);
          if (writing) {
            controller.selectColor(0x9944cc);
            await tester.pumpAndSettle();
            expect(
              pixel(await renderIcon(name), x, y),
              0x9944ccff,
              reason: name,
            );
          }
        }
      }
      final idle = await renderIcon('Add photo');
      expect(pixel(idle, 100, 96), 0);
      await tester.tap(find.byTooltip('Add photo'));
      await tester.pumpAndSettle();
      final orange = pixel(await renderIcon('Add photo'), 100, 96);
      expect(orange >> 24, greaterThan(230));
      expect((orange >> 8) & 255, lessThan(20));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(pixel(await renderIcon('Add photo'), 100, 96), 0);

      controller.selectTool(WritingTool.pen);
      controller.selectColor(0x000000);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: EditorScreen(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dark = await renderIcon('Pen');
      expect(pixel(dark, 91, 65), 0x000000ff);
      expect(pixel(dark, 80, 154) >> 24, greaterThan(60));
      expect(
        tester.getCenter(find.byTooltip('Pen')).dx,
        greaterThan(tester.getCenter(find.byTooltip('Add photo')).dx),
      );
    },
  );

  testWidgets('lasso modes share the toolbar and switch without closing', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
      hitTestLasso: (_) async => Uint32List(0),
      transformSelection: (_, _) => fail('unexpected transform'),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: EditorScreen(controller: controller),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Lasso'));
      await tester.pumpAndSettle();
    }
    final box = find.text('Box'), free = find.text('Free');
    expect(tester.getCenter(box).dx, lessThan(tester.getCenter(free).dx));
    expect(
      tester.getCenter(box).dy,
      greaterThan(tester.getCenter(find.byTooltip('Lasso')).dy),
    );
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(controller.boxSelection, isTrue);
    await tester.tap(free);
    await tester.pumpAndSettle();
    expect(controller.boxSelection, isFalse);
  });

  test(
    'prefetch updates the canvas alone until a page becomes active',
    () async {
      final controller = EditorController(
        page: _blankPage,
        pages: const [
          PageSize(id: 1, width: 768, height: 1024),
          PageSize(id: 2, width: 768, height: 1024),
        ],
        commitStroke: (_) => fail('unexpected ink'),
        reopenPage: () async => _blankPage,
        loadPage: (id) async => PageSnapshot(
          infiniteCanvas: false,
          paper: PagePaper.blank,
          canUndo: false,
          canRedo: false,
          notebookId: 'test-notebook',
          title: 'Test notebook',
          pageId: id,
          width: 768,
          height: 1024,
          maxStrokeSamples: 16384,
          strokes: const [],
        ),
      );
      addTearDown(controller.dispose);
      var editorUpdates = 0, canvasUpdates = 0;
      controller.addListener(() => editorUpdates++);
      controller.nearbyArtwork.addListener(() => canvasUpdates++);
      controller.syncViewport({1, 2}, 1);
      await Future<void>.delayed(Duration.zero);
      expect(canvasUpdates, 1);
      expect(editorUpdates, 0);
      controller.syncViewport({1, 2}, 2);
      expect(controller.pageNumber, 2);
      expect(editorUpdates, 1);
    },
  );

  for (final count in [3, 256]) {
    testWidgets(
      'handwriting stays warm across crossings and reversals in $count pages',
      (tester) async {
        // Keep the whole sheet within the scroll image's pixel budget.
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 600);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final pages = [
          for (var id = 1; id <= count; id++)
            PageSize(id: id, width: 768, height: 1024),
        ];
        final loads = <int>[];
        final start = count == 3 ? 1 : 128;
        PageSnapshot sheet(int id) => PageSnapshot(
          infiniteCanvas: false,
          paper: PagePaper.blank,
          canUndo: false,
          canRedo: false,
          notebookId: 'test-notebook',
          title: 'Test notebook',
          pageId: id,
          width: 768,
          height: 1024,
          maxStrokeSamples: 16384,
          strokes: [
            for (var i = 1; i <= 200; i++)
              RenderedStroke(
                brush: InkBrush.pen,
                id: i,
                rgb: 0,
                opacity: 1,
                points: [
                  RenderPoint(
                    x: 100,
                    y: i * 3.0,
                    radius: 2,
                    breakBefore: false,
                  ),
                ],
              ),
          ],
        );
        final controller = EditorController(
          page: sheet(start),
          pages: pages,
          commitStroke: (_) => fail('unexpected stroke'),
          reopenPage: () async => _blankPage,
          loadSizes: () async => pages,
          loadPage: (id) async {
            loads.add(id);
            return sheet(id);
          },
        );
        controller.committed.value = List.generate(
          200,
          (i) => _CountedMark(i + 1),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(home: EditorScreen(controller: controller)),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));
        final surface = find.byKey(writingSurfaceKey);
        final raster = find.descendant(
          of: surface,
          matching: find.byType(RawImage),
        );
        Future<void> scroll(double dy) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(surface),
              scrollDelta: Offset(0, dy),
            ),
          );
          await tester.pump();
          await tester.pump();
        }

        // The preceding sheet is visible in the gap above a reopened page.
        expect(loads, count == 3 ? [2, 3] : [127, 129, 130, 126]);
        List<ui.Image> images() => tester
            .widgetList<RawImage>(raster)
            .map((widget) => widget.image!)
            .toList();
        await scroll(600);
        final firstPair = images();
        expect(firstPair, hasLength(2));
        await scroll(320);
        expect(controller.pageNumber, start + 1);
        expect(images(), firstPair);
        await scroll(800);
        final secondPair = images();
        expect(secondPair, hasLength(2));
        expect(secondPair.first, same(firstPair.last));
        await scroll(600);
        expect(controller.pageNumber, start + 2);
        expect(images(), [secondPair.last]);
        await scroll(-600);
        expect(images(), secondPair);
        await scroll(-800);
        expect(images(), firstPair);
        await scroll(-320);
        expect(controller.pageNumber, start);
        expect(images(), firstPair);
        for (var id = start; id <= start + 2; id++) {
          expect(
            loads.where((value) => value == id).length,
            id == start ? 0 : 1,
          );
        }
        await tester.pump(const Duration(milliseconds: 200));
        expect(raster, findsNothing);
        await scroll(320);
        expect(images(), firstPair);
        controller.committed.value = [];
        await tester.pump();
        expect(images(), [firstPair.first]);
      },
    );
  }
  for (final ratio in [1.0, 2.0]) {
    testWidgets('dense ink stays sharp during zoom and pan at ${ratio}x', (
      tester,
    ) async {
      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = const Size(800, 600) * ratio;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (_) => fail('unexpected stroke'),
        reopenPage: () async => _blankPage,
      );
      addTearDown(controller.dispose);
      controller.committed.value = List.generate(200, _CountedMark.new);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      final surface = find.byKey(writingSurfaceKey);
      final center = tester.getCenter(surface);
      final raster = find.descendant(
        of: surface,
        matching: find.byType(RawImage),
      );
      final vectors = find.descendant(
        of: surface,
        matching: find.byType(ArtworkImages),
      );
      final a = await tester.startGesture(center - const Offset(100, 0));
      await a.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(raster, ratio == 1 ? findsOneWidget : findsNothing);
      final b = await tester.startGesture(center + const Offset(100, -40));
      await b.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(raster, findsNothing);
      expect(vectors, findsOneWidget);
      await b.up();
      await a.moveBy(const Offset(0, -30));
      await tester.pump();
      expect(raster, findsNothing);
      expect(vectors, findsOneWidget);
      await a.up();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('dense pages reuse older ink until its geometry changes', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) async => throw StateError('Unexpected ink'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    final marks = List.generate(200, (i) => _CountedMark(i + 1));
    controller.committed.value = [...marks];
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    final firstDraws = marks.first.draws;
    expect(firstDraws, greaterThan(0));
    final layers = find.descendant(
      of: find.byType(ArtworkImages),
      matching: find.byType(RepaintBoundary),
    );
    expect(layers, findsNWidgets(2));
    var origin = tester.getTopLeft(layers.first);
    for (final delta in [40.0, 30.0, -70.0]) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(writingSurfaceKey)),
          scrollDelta: Offset(0, delta),
        ),
      );
      await tester.pump();
      expect(marks.first.draws, firstDraws);
      expect(marks.last.draws, firstDraws);
      origin -= Offset(0, delta);
      expect(tester.getTopLeft(layers.first), origin);
      expect(tester.getTopLeft(layers.last), origin);
    }
    final next = _CountedMark(201);
    controller.committed.value = [...marks, next];
    await tester.pump();
    expect(next.draws, greaterThan(0));
    expect(marks.first.draws, firstDraws);
    final replacement = _CountedMark(1);
    controller.committed.value = [replacement, ...marks.skip(1), next];
    await tester.pump();
    expect(replacement.draws, greaterThan(0));
    controller.committed.value = [...marks.take(127)];
    await tester.pump();
    expect(marks.first.draws, greaterThan(firstDraws));
  });

  for (final action in [1, 2, 3, 4]) {
    testWidgets('S Pen action $action on hover and after tip down', (
      tester,
    ) async {
      final history = <PageEdit>[];
      final controller = EditorController(
        page: _blankPage,
        editorDefaults: defaultEditor.copyWith(stylusAction: action),
        commitStroke: (_) => fail('Shortcut left an ink dot'),
        reopenPage: () async => _blankPage,
        stepHistory: (command) async {
          history.add(command);
          return EditorUpdate(
            pageId: 1,
            removed: Uint32List(0),
            restored: [],
            paper: PagePaper.blank,
            canUndo: true,
            canRedo: true,
            durable: true,
          );
        },
      )..canUndo = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      controller.selectTool(WritingTool.pencil);
      final center = tester.getCenter(find.byKey(writingSurfaceKey));
      const stylus = PointerDeviceKind.stylus;
      const side = kPrimaryStylusButton;
      Future<void> hover(int buttons) => tester.sendEventToBinding(
        PointerHoverEvent(kind: stylus, position: center, buttons: buttons),
      );
      Future<void> barrel(bool held) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'org.rustnote/stylus',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('barrel', held),
          ),
          (_) {},
        );
      }

      // Hover alone must work even if no standalone press was delivered.
      await hover(side);
      await hover(side);
      await tester.pumpAndSettle();
      expect(
        controller.tool,
        action == 1 ? WritingTool.pen : WritingTool.pencil,
      );
      expect(history, action == 2 ? [PageEdit.undo] : isEmpty);
      final options = find.byTooltip('Fine width');
      expect(options, action == 3 ? findsOneWidget : findsNothing);

      // One physical press can be reported again through the platform
      // channel and the contact mask before the tip lifts.
      await barrel(true);
      final tip = await tester.startGesture(
        center,
        kind: stylus,
        buttons: kPrimaryButton | side,
      );
      await tip.cancel();
      await barrel(false);
      await hover(0);
      await tester.pumpAndSettle();
      expect(history, action == 2 ? [PageEdit.undo] : isEmpty);
      expect(
        controller.tool,
        action == 1 ? WritingTool.pen : WritingTool.pencil,
      );
      expect(options, action == 3 ? findsOneWidget : findsNothing);

      if (action == 3) {
        await barrel(true);
        await barrel(true);
        await barrel(false);
        await tester.pumpAndSettle();
        expect(options, findsNothing);
        await hover(side);
        await hover(0);
        await tester.pumpAndSettle();
        expect(options, findsOneWidget);
      }

      final stroke = await tester.startGesture(center, kind: stylus);
      expect(controller.canReopen, isFalse);
      await barrel(true);
      await tester.pumpAndSettle();
      expect(controller.tool, WritingTool.pencil);
      expect(history, action == 2 ? [PageEdit.undo, PageEdit.undo] : isEmpty);
      expect(options, action == 3 ? findsOneWidget : findsNothing);
      expect(controller.canReopen, action != 4);
      await barrel(false);
      await stroke.cancel();
      await tester.pumpAndSettle();
      expect(controller.canReopen, isTrue);
    });
  }

  testWidgets('S Pen undo during movement removes only the unfinished stroke', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      editorDefaults: defaultEditor.copyWith(stylusAction: 2),
      commitStroke: (_) => fail('Undo should discard the preview'),
      stepHistory: (_) => fail('Previous ink must survive'),
      reopenPage: () async => _blankPage,
    )..canUndo = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final center = tester.getCenter(find.byKey(writingSurfaceKey));
    final pen = await tester.startGesture(
      center,
      pointer: 91,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(42, 0));
    expect(controller.preview.value, isNotEmpty);
    await tester.sendEventToBinding(
      PointerMoveEvent(
        pointer: 91,
        kind: PointerDeviceKind.stylus,
        position: center + const Offset(44, 0),
        delta: const Offset(2, 0),
        buttons: kPrimaryButton | kPrimaryStylusButton,
      ),
    );
    expect(controller.preview.value, isEmpty);
    await pen.up();
    await tester.pumpAndSettle();
    expect(controller.canUndo, isTrue);
    expect(controller.canReopen, isTrue);
  });

  testWidgets('contact shortcuts reset on lift and cancel without drawing', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      editorDefaults: defaultEditor.copyWith(stylusAction: 1),
      commitStroke: (_) => fail('A shortcut must not draw'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    controller.selectTool(WritingTool.pencil);
    final center = tester.getCenter(find.byKey(writingSurfaceKey));
    for (final tool in [WritingTool.pen, WritingTool.pencil, WritingTool.pen]) {
      final contact = await tester.startGesture(
        center,
        kind: PointerDeviceKind.stylus,
        buttons: kPrimaryButton | kPrimaryStylusButton,
      );
      await contact.moveBy(const Offset(20, 0));
      expect(controller.tool, tool);
      if (tool == WritingTool.pencil) {
        await contact.cancel();
      } else {
        await contact.up();
      }
      await tester.pumpAndSettle();
      expect(controller.canReopen, isTrue);
    }
  });

  testWidgets(
    'Redmi taps finish ink and restore the previous tool and preset',
    (tester) async {
      final saved = <StrokeInput>[];
      final erased = <List<EraserPoint>>[];
      final controller =
          EditorController(
              page: _blankPage,
              reopenPage: () async => _blankPage,
              commitStroke: (stroke) async {
                saved.add(stroke);
                return _update(stroke, saved.length);
              },
              erase: (points, width, partial) async {
                erased.add(points);
                return EditorUpdate(
                  pageId: 1,
                  removed: Uint32List(0),
                  restored: [],
                  paper: PagePaper.blank,
                  canUndo: false,
                  canRedo: false,
                  durable: true,
                );
              },
            )
            ..selectTool(WritingTool.pencil)
            ..selectWidth(7)
            ..selectColor(0x345678);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      Future<void> click() async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'org.rustnote/stylus',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('penButtonTap'),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      final center = tester.getCenter(find.byKey(writingSurfaceKey));
      const kind = PointerDeviceKind.stylus;
      final pen = await tester.startGesture(center, kind: kind);
      await pen.moveBy(const Offset(30, 0));
      await click();
      expect(controller.tool, WritingTool.eraser);
      expect(saved, hasLength(1));
      await pen.moveBy(const Offset(40, 0));
      await pen.up();
      expect(erased, isEmpty);
      final sweep = await tester.startGesture(center, kind: kind);
      await sweep.moveBy(const Offset(20, 0));
      await sweep.up();
      await tester.pumpAndSettle();
      expect(erased, hasLength(1));
      expect(controller.tool, WritingTool.eraser);
      await click();
      expect(controller.tool, WritingTool.pencil);
      expect(controller.color, 0x345678);
      expect(controller.width, 7);
      await click();
      expect(controller.tool, WritingTool.eraser);
      await click();
      expect(controller.tool, WritingTool.pencil);
    },
  );

  testWidgets('stylus holds end at release and preserve the selected preset', (
    tester,
  ) async {
    final erased = <List<EraserPoint>>[];
    final controller = EditorController(
      page: _blankPage,
      fingerDrawing: true,
      commitStroke: (_) async => throw StateError('Unexpected ink'),
      reopenPage: () async => _blankPage,
      erase: (points, width, partial) async {
        erased.add(points);
        return EditorUpdate(
          pageId: 1,
          removed: Uint32List(0),
          restored: [],
          paper: PagePaper.blank,
          canUndo: false,
          canRedo: false,
          durable: true,
        );
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final center = tester.getCenter(find.byKey(writingSurfaceKey));
    Future<void> send(String method, [bool? held]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'org.rustnote/stylus',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, held)),
        (_) {},
      );
      await tester.pump();
    }

    controller.selectTool(WritingTool.pencil);
    controller.selectWidth(7);
    await send('squeeze', true);
    expect(controller.tool, WritingTool.eraser);
    await tester.tapAt(center);
    expect(erased, isEmpty);
    final pencil = await tester.startGesture(
      center,
      kind: PointerDeviceKind.stylus,
    );
    await pencil.moveBy(const Offset(25, 0));
    await send('squeeze', false);
    expect(controller.tool, WritingTool.pencil);
    expect(controller.width, 7);
    expect(erased.single, hasLength(2));
    await pencil.moveBy(const Offset(55, 0));
    await pencil.up();
    await tester.pumpAndSettle();
    expect(erased, hasLength(1));

    await send('toggleEraser');
    expect(controller.tool, WritingTool.eraser);
    await send('toggleEraser');
    expect(controller.tool, WritingTool.pencil);
    await send('barrel', true);
    expect(controller.tool, WritingTool.eraser);
    await send('penButtonTap');
    expect(controller.selectedTool, WritingTool.pencil);
    final held = await tester.startGesture(
      center,
      kind: PointerDeviceKind.stylus,
      buttons: kPrimaryStylusButton,
    );
    await held.up();
    await tester.pumpAndSettle();
    expect(controller.tool, WritingTool.eraser);
    expect(erased, hasLength(2));
    await send('barrel', false);
    expect(controller.tool, WritingTool.pencil);
    final pen = await tester.startGesture(
      center,
      kind: PointerDeviceKind.stylus,
      buttons: kPrimaryButton | kPrimaryStylusButton,
    );
    expect(controller.tool, WritingTool.eraser);
    await pen.cancel();
    expect(controller.tool, WritingTool.pencil);
    expect(erased, hasLength(2));

    controller.selectTool(WritingTool.eraser);
    await send('squeeze', true);
    await send('squeeze', false);
    expect(controller.tool, WritingTool.eraser);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'swipe, stylus interruption and presets with reduced motion $reduced',
      (tester) async {
        final controller = EditorController(
          page: _blankPage,
          reopenPage: () async => _blankPage,
          commitStroke: (input) async => _update(input, 1),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                disableAnimations: reduced,
                size: const Size(800, 600),
              ),
              child: EditorScreen(controller: controller),
            ),
          ),
        );
        final surface = find.byKey(writingSurfaceKey);
        final state = tester.state<WritingCanvasState>(
          find.byType(WritingCanvas),
        );
        double y() => state.photoPlacement!.center.dy;
        final start = y();
        await tester.fling(surface, const Offset(0, -90), 900);
        await tester.pump();
        final released = y();
        expect(released, greaterThan(start));
        await tester.pump(const Duration(milliseconds: 60));
        expect(y(), reduced ? equals(released) : greaterThan(released));
        final interrupted = y();
        final pen = await tester.startGesture(
          tester.getCenter(surface),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pump(const Duration(milliseconds: 300));
        await pen.moveBy(const Offset(10, 0));
        expect(controller.preview.value, hasLength(1));
        await pen.cancel();
        await tester.pumpAndSettle();
        expect(y(), interrupted);

        final tool = find.byTooltip('Pen');
        final preset = find.byTooltip('Blue ink');
        await tester.tap(tool);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final fade = tester.widget<FadeTransition>(
          find
              .ancestor(of: preset, matching: find.byType(FadeTransition))
              .first,
        );
        expect(
          fade.opacity.value,
          reduced ? equals(1.0) : inExclusiveRange(0.0, 1.0),
        );
        await tester.pumpAndSettle();
        await tester.tap(tool);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(preset.hitTestable(), findsNothing);
        expect(preset, reduced ? findsNothing : findsOneWidget);
        await tester.pumpAndSettle();
        expect(preset, findsNothing);
      },
    );
  }

  test('flick distance grows with release speed', () {
    const screen = 600.0;
    var previous = 0.0;
    for (var speed = 300.0; speed <= 12000; speed += 100) {
      final distance = flickDistance(speed, screen);
      expect(distance, greaterThanOrEqualTo(previous));
      previous = distance;
    }
    expect(flickDistance(700, screen), lessThan(120));
    expect(flickDistance(3000, screen), greaterThan(screen * 3));
    expect(flickDistance(6000, screen), greaterThan(screen * 8));
    expect(flickDistance(20000, screen), screen * 10);
  });

  for (final rtl in [false, true]) {
    testWidgets('page flicks carry momentum across several pages (RTL $rtl)', (
      tester,
    ) async {
      final pages = [
        for (var id = 1; id <= 12; id++)
          PageSize(id: id, width: 768, height: 1024),
      ];
      final controller = EditorController(
        page: _blankPage,
        pages: pages,
        commitStroke: (_) => fail('unexpected stroke'),
        reopenPage: () async => _blankPage,
        loadPage: (id) async => PageSnapshot(
          infiniteCanvas: false,
          paper: PagePaper.blank,
          canUndo: false,
          canRedo: false,
          notebookId: 'test-notebook',
          title: 'Test notebook',
          pageId: id,
          width: 768,
          height: 1024,
          maxStrokeSamples: 16_384,
          strokes: const [],
        ),
        loadSizes: () async => pages,
      );
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = rtl
          ? const Size(600, 800)
          : const Size(800, 600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(rtl ? 'he' : 'en'),
          supportedLocales: const [Locale('en'), Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: EditorScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      final surface = find.byKey(writingSurfaceKey);
      final state = tester.state<WritingCanvasState>(
        find.byType(WritingCanvas),
      );
      int page() => state.photoPlacement!.pageId;
      Future<int> flick(double dy, double speed) async {
        await tester.fling(surface, Offset(0, dy), speed);
        await tester.pumpAndSettle();
        return page();
      }

      expect(page(), 1);
      // A gentle flick at full scale stays on the page.
      expect(await flick(-90, 800), 1);
      // A fast flick at full scale passes several pages and keeps moving
      // after release, then a reverse flick returns to the first page.
      await tester.fling(surface, const Offset(0, -160), 5000);
      await tester.pump();
      final released = page();
      await tester.pumpAndSettle();
      expect(page(), greaterThanOrEqualTo(released + 3));
      expect(await flick(160, 9000), 1);
      expect(await flick(160, 9000), 1);

      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
        await tester.fling(surface, const Offset(0, -160), 5000);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final stopped = state.photoPlacement!;
        final contact = await tester.startGesture(
          tester.getCenter(surface),
          kind: kind,
        );
        await tester.pump(const Duration(milliseconds: 500));
        await contact.cancel();
        await tester.pumpAndSettle();
        expect(state.photoPlacement, stopped);
        expect(await flick(160, 9000), 1);
      }

      // The end of the notebook stops the glide on the last page.
      for (var i = 0; i < 4; i++) {
        await flick(-160, 9000);
      }
      expect(page(), 12);
      expect(await flick(160, 9000), lessThan(12));

      // A second flick during the glide adds to the remaining momentum.
      Future<int> travel({required bool chained}) async {
        await flick(200, 9000);
        await flick(200, 9000);
        expect(page(), 1);
        await tester.fling(surface, const Offset(0, -160), 2400);
        await tester.pump(const Duration(milliseconds: 80));
        if (chained) {
          await tester.fling(surface, const Offset(0, -160), 2400);
        } else {
          await tester.pumpAndSettle();
          await tester.fling(surface, const Offset(0, -160), 2400);
        }
        await tester.pumpAndSettle();
        return page();
      }

      expect(
        await travel(chained: true),
        greaterThan(await travel(chained: false)),
      );
    });
  }

  for (final (rtl, reduced) in [(false, false), (true, false), (false, true)]) {
    testWidgets('page counter appears only during scrolling '
        '(RTL $rtl, reduced motion $reduced)', (tester) async {
      final pull = await _pullEditor(tester, rtl: rtl, reduced: reduced);
      final counterText = rtl ? '2 מתוך 2' : '2 of 2';
      final counter = find.text(counterText);
      AnimatedOpacity opacity() => tester.widget<AnimatedOpacity>(
        find
            .ancestor(of: counter, matching: find.byType(AnimatedOpacity))
            .first,
      );

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(opacity().opacity, 0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(pull.surface),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();
      expect(opacity().opacity, 1);
      expect(
        tester.widget<Text>(counter).semanticsLabel,
        rtl ? 'עמוד 2 מתוך 2' : 'Page 2 of 2',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(opacity().opacity, 0);
    });

    testWidgets('pulling past the last page adds one page '
        '(RTL $rtl, reduced motion $reduced)', (tester) async {
      final pull = await _pullEditor(tester, rtl: rtl, reduced: reduced);
      final (:controller, :state, :surface, :added) = pull;
      final idle = rtl ? 'משכו להוספת עמוד' : 'Pull to add a page';
      final armed = rtl ? 'שחררו להוספת עמוד' : 'Release to add a page';
      expect(state.photoPlacement!.pageId, 2);
      final end = state.photoPlacement!;

      final counter = tester.widget<Text>(
        find.text(rtl ? '2 מתוך 2' : '2 of 2'),
      );
      expect(counter.semanticsLabel, rtl ? 'עמוד 2 מתוך 2' : 'Page 2 of 2');

      // A short pull stretches the page, then springs back.
      var finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(idle), findsOneWidget);
      expect(find.text(armed), findsNothing);
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text(idle), findsNothing);
      expect(state.photoPlacement, end);

      // Pulling far enough and then backing off cancels too.
      finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(const Offset(0, -200));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(armed), findsOneWidget);
      await finger.moveBy(const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(armed), findsNothing);
      await finger.up();
      await tester.pumpAndSettle();
      expect(added, isEmpty);
      expect(state.photoPlacement, end);

      // The cue sits inside the space that the stretch opens.
      finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(const Offset(0, -200));
      await tester.pump(const Duration(milliseconds: 100));
      final screen = tester.getRect(surface);
      final cue = tester.getRect(find.text(armed));
      expect(cue.bottom, lessThan(screen.bottom));
      expect(cue.top, greaterThan(screen.bottom - pullStretch(200)));
      expect(cue.center.dx, closeTo(screen.center.dx, 30));
      await finger.up();
      await tester.pumpAndSettle();
      expect(added, [3]);
      expect(controller.pageCount, 3);
      expect(controller.pageNumber, 3);
      expect(find.text(rtl ? '3 מתוך 3' : '3 of 3'), findsOneWidget);
      expect(state.photoPlacement!.pageId, 3);
      expect(find.text(armed), findsNothing);
      expect(find.text(idle), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('flicks, stylus, pinches and cancels never add a page', (
    tester,
  ) async {
    final pull = await _pullEditor(tester);
    final (:controller, :state, :surface, :added) = pull;
    final center = tester.getCenter(surface);
    final end = state.photoPlacement!;

    for (final speed in [900.0, 3000.0, 9000.0]) {
      await tester.fling(surface, const Offset(0, -280), speed);
      await tester.pumpAndSettle();
      expect(state.photoPlacement, end);
    }

    // Momentum that carries the view into the end stops there.
    await tester.fling(surface, const Offset(0, 160), 9000);
    await tester.pumpAndSettle();
    expect(state.photoPlacement!.pageId, 1);
    await tester.fling(surface, const Offset(0, -160), 9000);
    await tester.pumpAndSettle();
    expect(state.photoPlacement, end);

    controller.selectTool(WritingTool.lasso);
    final pen = await tester.startGesture(
      center,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(0, -250));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Release to add a page'), findsNothing);
    await pen.cancel();
    controller.selectTool(WritingTool.pen);
    await tester.pumpAndSettle();

    // A second finger turns the pull into navigation for good.
    final first = await tester.startGesture(center);
    await first.moveBy(const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Release to add a page'), findsOneWidget);
    final second = await tester.startGesture(center + const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Release to add a page'), findsNothing);
    await second.moveBy(const Offset(0, -200));
    await second.up();
    await first.moveBy(const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 100));
    await first.up();
    await tester.pumpAndSettle();

    final cancelled = await tester.startGesture(center);
    await cancelled.moveBy(const Offset(0, -250));
    await tester.pump(const Duration(milliseconds: 100));
    await cancelled.cancel();
    await tester.pumpAndSettle();

    expect(added, isEmpty);
    expect(controller.pageCount, 2);
    expect(state.photoPlacement!.pageId, 2);
  });

  for (final (rtl, text) in [
    (false, 'A notebook can hold up to 256 pages.'),
    (true, 'מחברת יכולה להכיל עד 256 עמודים.'),
  ]) {
    testWidgets('a full notebook explains its page limit, rtl: $rtl', (
      tester,
    ) async {
      final pull = await _pullEditor(
        tester,
        rtl: rtl,
        failAdd: () => AnyhowException('A notebook can hold up to 256 pages.'),
      );
      await pull.controller.createPage();
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('AnyhowException'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: PageBrowser(
            controller: pull.controller,
            label: (en, he) => rtl ? he : en,
            onSelect: (_) {},
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('AnyhowException'), findsNothing);
    });
  }

  testWidgets('a pull that fails to save springs back and can be retried', (
    tester,
  ) async {
    var fail = true;
    final pull = await _pullEditor(
      tester,
      failAdd: () => fail ? StateError('disk full') : null,
    );
    final (:controller, :state, :surface, :added) = pull;
    Future<void> drag() async {
      final finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(const Offset(0, -220));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pumpAndSettle();
    }

    await drag();
    expect(controller.pageCount, 2);
    expect(controller.pageError, isNotNull);
    expect(find.text('Pull to add a page'), findsNothing);
    fail = false;
    await drag();
    expect(added, [3]);
    expect(state.photoPlacement!.pageId, 3);
  });

  testWidgets('a single page can be pulled to add the second', (tester) async {
    final pull = await _pullEditor(tester, count: 1);
    final (:controller, :state, :surface, :added) = pull;
    Future<void> drag(double distance) async {
      final finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(Offset(0, -distance));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pumpAndSettle();
    }

    await drag(100);
    await tester.fling(surface, const Offset(0, -280), 3000);
    await tester.pumpAndSettle();
    expect(added, isEmpty);
    await drag(200);
    expect(added, [2]);
    expect(controller.pageCount, 2);
    expect(state.photoPlacement!.pageId, 2);
  });

  testWidgets('an infinite canvas does not stretch', (tester) async {
    final pull = await _pullEditor(tester, count: 1, canvas: true);
    final finger = await tester.startGesture(tester.getCenter(pull.surface));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(0, -250));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Pull to add a page'), findsNothing);
    expect(find.text('Release to add a page'), findsNothing);
    await finger.up();
    await tester.pumpAndSettle();
    expect(pull.added, isEmpty);
  });

  for (final canvas in [false, true]) {
    testWidgets(
      '100% pinch stop and single haptic in ${canvas ? "canvas" : "pages"}',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        final pulses = <Object?>[];
        const haptics = MethodChannel('org.rustnote/haptics');
        messenger.setMockMethodCallHandler(haptics, (call) async {
          pulses.add(call.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(haptics, null));
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') {
            pulses.add(call.arguments);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final saved = <StrokeInput>[];
        final controller = EditorController(
          page: canvas
              ? const PageSnapshot(
                  infiniteCanvas: true,
                  paper: PagePaper.blank,
                  canUndo: false,
                  canRedo: false,
                  notebookId: 'canvas',
                  title: 'Map',
                  pageId: 1,
                  width: 32768,
                  height: 32768,
                  maxStrokeSamples: 16384,
                  strokes: [],
                )
              : _blankPage,
          reopenPage: () async => _blankPage,
          commitStroke: (input) async {
            saved.add(input);
            return _update(input, saved.length);
          },
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(home: EditorScreen(controller: controller)),
        );
        final center = tester.getCenter(find.byKey(writingSurfaceKey));
        Future<void> pinch(
          List<double> spans, {
          bool pushThrough = false,
        }) async {
          final a = await tester.startGesture(center - const Offset(100, 0));
          final b = await tester.startGesture(center + const Offset(100, 0));
          for (final span in spans) {
            await b.moveTo(center + Offset(span - 100, 0));
            await tester.pump();
          }
          if (pushThrough) {
            expect(find.text('100%'), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 160));
            await b.moveTo(center + const Offset(310, 0));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 210));
            expect(find.text('100%'), findsNothing);
          }
          await a.up();
          await b.up();
          await tester.pump();
        }

        Future<double> measure() async {
          await tester.dragFrom(
            center,
            const Offset(60, 0),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          final points = saved.last.samples;
          return 60 / (points.last.x - points.first.x);
        }

        final full = canvas ? 1.0 : 800 / 768;
        await pinch([202, 200, 198, 200]);
        expect(pulses, isEmpty);
        expect(find.text('100%'), findsNothing);
        await pinch([300, 180, 178, 140]);
        expect(find.text('100%'), findsOneWidget);
        double opacity() => tester
            .widget<FadeTransition>(
              find
                  .ancestor(
                    of: find.text('100%'),
                    matching: find.byType(FadeTransition),
                  )
                  .first,
            )
            .opacity
            .value;
        await tester.pump(const Duration(milliseconds: 65));
        expect(opacity(), inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 110));
        expect(opacity(), 1);
        await tester.pump(const Duration(milliseconds: 635));
        await tester.pump(const Duration(milliseconds: 95));
        expect(opacity(), inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 110));
        expect(find.text('100%'), findsNothing);
        expect(await measure(), closeTo(full, .0001));
        final pulse = defaultTargetPlatform == TargetPlatform.android
            ? 'zoomStop'
            : 'HapticFeedbackType.mediumImpact';
        expect(pulses, [pulse]);
        await pinch([140]);
        expect(await measure(), closeTo(full * .7, .0001));
        expect(pulses, hasLength(1));
        await pinch([300, 305, 350], pushThrough: true);
        expect(await measure(), greaterThan(full));
        expect(pulses, [pulse, pulse]);
      },
      variant: TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'correction follows painted thickness, ignoring pressure during the hold',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitShape: (_) => fail('unexpected save'),
        commitStroke: (_) => fail('unexpected ink'),
      )..selectWidth(6);
      addTearDown(controller.dispose);
      const kind = PointerDeviceKind.stylus;
      Future<double> snap(double startPressure, double endPressure) async {
        controller.start(
          PointerDownEvent(kind: kind, pressureMin: 0, pressure: startPressure),
          Offset.zero,
        );
        void move(double x, double pressure) {
          final p = Offset(x, 0);
          controller.move(
            PointerMoveEvent(
              kind: kind,
              position: p,
              pressureMin: 0,
              pressure: pressure,
            ),
            p,
          );
        }

        move(80, startPressure);
        move(100, endPressure);
        final freehand = controller.preview.value.single.bounds.height;
        for (var i = 0; i < 30; i++) {
          move(100 + i % 2, 1);
        }
        await tester.pump(const Duration(milliseconds: 510));
        final corrected = controller.preview.value.single.paint.strokeWidth;
        controller.cancel(0);
        if (startPressure == endPressure) {
          expect(corrected, closeTo(freehand, .001));
        }
        return corrected;
      }

      expect(await snap(.2, .2), closeTo(2.88, .001));
      // The last fifth ramps from zero to full pressure, averaging 10% overall.
      expect(await snap(0, 1), closeTo(2.49, .001));
      controller.selectLine(StrokeLine.fixed);
      expect(await snap(.2, .2), 6);
    },
  );

  testWidgets(
    'line styles share one slider and retain the previous highlighter setting',
    (tester) async {
      ToolSelection? saved;
      ToolPresets? presets;
      EditorController makeController() => EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitStroke: (_) => fail('Unexpected stroke'),
        presets: [?presets],
        toolSelections: [?saved],
        onToolPreferencesChanged: (selection, preset) {
          saved = selection;
          presets = preset;
        },
      )..selectTool(WritingTool.highlighter);
      final controller = makeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      Future<void> tap(String name) async {
        await tester.tap(find.byTooltip(name));
        await tester.pumpAndSettle();
      }

      await tap('Highlighter');
      expect(find.byTooltip('Light opacity'), findsNothing);
      controller.customizeOpacity(HighlighterOpacity.strong, 67);
      await tester.pumpAndSettle();
      await tap('Line style');
      final slider = find.byType(Slider);
      expect(find.text('67%'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Variable')).dy,
        tester.getTopLeft(find.text('Fixed')).dy,
      );
      expect(
        tester.getTopLeft(find.text('Dotted')).dy,
        lessThan(tester.getTopLeft(slider).dy),
      );
      await tester.tap(slider);
      await tester.pumpAndSettle();
      final value = controller.markerOpacity;
      expect(value, inInclusiveRange(49, 52));
      expect(find.text('$value%'), findsOneWidget);
      await tester.tap(find.text('Dashed'));
      await tester.pumpAndSettle();
      expect(controller.line, StrokeLine.dashed);
      await tap('Line style');
      expect(tester.widget<Slider>(slider).value, value.toDouble());
      await tester.tapAt(const Offset(20, 550));
      await tester.pumpAndSettle();
      controller
        ..customizeWidth(1, 22)
        ..addColor(0x123456);
      final restored = makeController();
      addTearDown(restored.dispose);
      expect(restored.highlighterOpacity, HighlighterOpacity.strong);
      expect(HighlighterOpacity.values.map(restored.opacityFor), [
        30,
        45,
        value,
      ]);
      expect(restored.width, 12);
      expect(restored.color, 0x123456);
      restored.start(
        const PointerDownEvent(kind: PointerDeviceKind.stylus),
        const Offset(100, 100),
      );
      expect(
        restored.preview.value.single.paint.color.a,
        closeTo(value / 100, .001),
      );
      restored.cancel(0);
    },
  );

  test('every width tool caps legacy presets and new selections at 12', () {
    for (final tool in WritingTool.values.where(
      (t) => t.usesStrokeCapture || t == WritingTool.laser,
    )) {
      ToolPresets? saved;
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitStroke: (_) => fail('unexpected save'),
        presets: [
          ToolPresets(
            tool: tool.name,
            widthsTenths: Uint32List.fromList([32, 180, 1280]),
            colors: Uint32List.fromList([tool.rgb]),
          ),
        ],
        onToolPreferencesChanged: (_, preset) => saved = preset,
      )..selectTool(tool);
      addTearDown(controller.dispose);
      expect(controller.widths, [3.2, 12, 12]);
      controller.selectWidth(128);
      expect(controller.width, 12);
      controller.customizeWidth(0, 13);
      expect(saved!.widthsTenths, [120, 120, 120]);
    }
  });

  testWidgets(
    'highlighter opacity follows the stroke and survives tool changes',
    (tester) async {
      final drawn = <StrokeInput>[];
      ToolSelection? saved;
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitStroke: (input) async {
          drawn.add(input);
          return _update(input, drawn.length);
        },
        onToolPreferencesChanged: (selection, _) => saved = selection,
      )..selectTool(WritingTool.highlighter);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.tap(find.byTooltip('Highlighter'));
      await tester.pumpAndSettle();
      expect(controller.highlighterOpacity, HighlighterOpacity.medium);
      for (final percent in [30, 45, 60]) {
        await tester.tap(find.byTooltip('Line style'));
        await tester.pumpAndSettle();
        final rail = tester.getRect(find.byType(Slider));
        await tester.tapAt(
          Offset(
            rail.left + 10 + (rail.width - 20) * (percent - 1) / 99,
            rail.center.dy,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(20, 550));
        await tester.pumpAndSettle();
        expect(controller.markerOpacity, percent);
        expect(controller.width, 9);
        expect(controller.color, WritingTool.highlighter.rgb);
        const kind = PointerDeviceKind.stylus;
        controller.start(
          const PointerDownEvent(kind: kind),
          const Offset(100, 100),
        );
        controller.move(
          const PointerMoveEvent(kind: kind),
          const Offset(180, 100),
        );
        expect(
          controller.preview.value.single.paint.color.a,
          closeTo(percent / 100, .001),
        );
        controller.end(
          const PointerUpEvent(kind: kind),
          const Offset(180, 100),
        );
        await tester.pumpAndSettle();
      }
      expect(drawn.map((stroke) => stroke.opacity), [.30, .45, .60]);
      controller
        ..selectSlot(2)
        ..selectColor(0x3364c2)
        ..selectLine(StrokeLine.dotted);
      expect(saved!.opacityPercent, 45);
      controller.selectTool(WritingTool.pen);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Line style'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
      await tester.tapAt(const Offset(20, 550));
      await tester.pumpAndSettle();
      controller.selectTool(WritingTool.highlighter);
      expect(controller.markerOpacity, 60);
      expect(controller.width, 12);
      expect(controller.color, 0x3364c2);
    },
  );

  for (final style in [StrokeLine.dashed, StrokeLine.dotted]) {
    testWidgets('held $style lines adjust and other outlines stay fixed', (
      tester,
    ) async {
      final saved = <StrokeInput>[];
      final controller =
          EditorController(
              page: _blankPage,
              reopenPage: () async => _blankPage,
              commitShape: (_) =>
                  fail('pattern would be lost on a solid record'),
              commitStroke: (stroke) async {
                saved.add(stroke);
                return StrokeUpdate(
                  durable: true,
                  stroke: RenderedStroke(
                    id: saved.length,
                    brush: stroke.brush,
                    rgb: stroke.rgb,
                    opacity: stroke.opacity,
                    points: const [],
                  ),
                );
              },
            )
            ..selectLine(style)
            ..selectWidth(4)
            ..selectColor(0x3467ab);
      addTearDown(controller.dispose);
      const kind = PointerDeviceKind.stylus;
      for (final path in [
        const [Offset(0, 0), Offset(60, 3), Offset(120, 0)],
        const [
          Offset(0, 0),
          Offset(120, 0),
          Offset(120, 80),
          Offset(0, 80),
          Offset(0, 0),
        ],
        const [Offset(0, 0), Offset(60, 100), Offset(120, 0), Offset.zero],
        [
          for (int i = 0; i <= 24; i++)
            const Offset(60, 60) + Offset.fromDirection(math.pi * i / 12, 60),
        ],
        const [
          Offset(0, 0),
          Offset(120, 0),
          Offset(90, 20),
          Offset(120, 0),
          Offset(90, -20),
        ],
        const [
          Offset(0, 28),
          Offset(8, 22),
          Offset(20, 60),
          Offset(31, 32),
          Offset(40, 0),
          Offset(80, 3),
          Offset(118, 0),
        ],
      ]) {
        const origin = Offset(100, 100);
        controller.start(
          const PointerDownEvent(kind: kind),
          origin + path.first,
        );
        for (final p in path.skip(1)) {
          controller.move(
            PointerMoveEvent(kind: kind, position: origin + p),
            origin + p,
          );
        }
        final free = controller.preview.value.single;
        await tester.pump(const Duration(milliseconds: 550));
        final fitted = controller.preview.value.single;
        expect(fitted, isNot(same(free)), reason: '$path');
        if (path.length == 3) {
          expect(
            fitted.path.contains(origin + const Offset(4, 0)),
            style == StrokeLine.dashed,
          );
          expect(fitted.path.contains(origin + const Offset(13, 0)), isFalse);
        }
        final count = saved.length;
        controller.move(
          const PointerMoveEvent(kind: kind, position: Offset(400, 400)),
          const Offset(400, 400),
        );
        if (path.length == 3) {
          expect(controller.preview.value.single, isNot(same(fitted)));
          controller.move(
            const PointerMoveEvent(kind: kind, position: Offset(103, 220)),
            const Offset(103, 220),
          );
        } else {
          expect(controller.preview.value.single, same(fitted));
        }
        controller.end(
          const PointerUpEvent(kind: kind),
          const Offset(400, 400),
        );
        await tester.pump();
        expect(saved, hasLength(count + 1));
        expect(saved.last.line, style);
        expect(saved.last.rgb, 0x3467ab);
        expect(saved.last.width, 4);
        if (path.length == 3) {
          expect(saved.last.samples.last.x, 100);
          expect(saved.last.samples.last.y, 220);
        } else {
          expect(saved.last.samples.last.x, lessThan(300));
        }
      }
    });
  }

  testWidgets(
    'highlighter locks only lines with shape detection off and ignores lift drift',
    (tester) async {
      final shapes = <ShapeInput>[];
      final controller =
          EditorController(
              page: _blankPage,
              editorDefaults: defaultEditor.copyWith(
                shapeHold: false,
                straightLines: true,
                canvasHaptics: false,
              ),
              reopenPage: () async => _blankPage,
              commitShape: (shape) async {
                shapes.add(shape);
                throw StateError('keep preview pending');
              },
              commitStroke: (_) => fail('unexpected freehand save'),
            )
            ..selectTool(WritingTool.highlighter)
            ..selectHighlighterOpacity(HighlighterOpacity.light)
            ..selectWidth(28)
            ..selectColor(0x123456);
      addTearDown(controller.dispose);
      const kind = PointerDeviceKind.stylus;
      void start() =>
          controller.start(const PointerDownEvent(kind: kind), Offset.zero);
      void move(Offset p) =>
          controller.move(PointerMoveEvent(kind: kind, position: p), p);
      start();
      for (final point in const [
        Offset(100, 0),
        Offset(100, 60),
        Offset(0, 60),
        Offset.zero,
      ]) {
        move(point);
      }
      await tester.pump(const Duration(milliseconds: 550));
      expect(controller.preview.value.single.paint.style, PaintingStyle.fill);
      controller.cancel(0);
      start();
      move(const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 550));
      final fixed = controller.preview.value.single;
      expect(fixed.paint.strokeWidth, 12);
      expect(fixed.paint.color.a, closeTo(.30, .001));
      controller.end(
        const PointerUpEvent(kind: kind, position: Offset(130, 40)),
        const Offset(130, 40),
      );
      await tester.pump();
      expect(controller.preview.value.single, same(fixed));
      final line = shapes.single;
      expect(line.kind, ShapeKind.line);
      expect(line.brush, InkBrush.highlighter);
      expect(line.opacity, .30);
      expect(line.width, 12);
      expect(line.rgb, 0x123456);
      expect(line.end, const EraserPoint(x: 100, y: 0));
    },
  );

  testWidgets('a held pen fits uneven edges and ignores tip jitter', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      reopenPage: () async => _blankPage,
      commitShape: (_) => fail('shape saved before lift'),
      commitStroke: (_) => fail('ink saved before lift'),
    );
    addTearDown(controller.dispose);
    const kind = PointerDeviceKind.stylus;
    Future<Path> hold(List<Offset> points) async {
      controller.start(
        PointerDownEvent(kind: kind, position: points.first),
        points.first,
      );
      void move(Offset p) =>
          controller.move(PointerMoveEvent(kind: kind, position: p), p);
      for (final p in points.skip(1)) {
        move(p);
      }
      for (var i = 0; i < 40; i++) {
        move(points.last + Offset(i.isEven ? 1 : -1, 0));
        await tester.pump(const Duration(milliseconds: 13));
      }
      final preview = controller.preview.value.single;
      expect(preview.paint.style, PaintingStyle.stroke);
      controller.cancel(0);
      return preview.path;
    }

    final line = await hold(const [
      Offset(20, 20),
      Offset(55, 24),
      Offset(80, 17),
      Offset(120, 20),
    ]);
    expect(line.getBounds().height, 0);
    final rectangle = await hold(const [
      Offset(30, 25),
      Offset(100, 20),
      Offset(180, 22),
      Offset(176, 109),
      Offset(98, 105),
      Offset(28, 111),
      Offset(30, 33),
    ]);
    expect(rectangle.getBounds().size, const Size(152, 91));
    final triangle = await hold(const [
      Offset(100, 150),
      Offset(160, 150),
      Offset(132, 105),
      Offset(105, 55),
      Offset(78, 105),
      Offset(40, 150),
      Offset(97, 148),
    ]);
    expect(triangle.computeMetrics().single.isClosed, isTrue);
  });

  testWidgets(
    'a failed ellipse save keeps its preview and retries the same shape',
    (tester) async {
      final attempts = <ShapeInput>[];
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitStroke: (_) => fail('unexpected ink'),
        commitShape: (shape) async {
          attempts.add(shape);
          throw StateError('disk full');
        },
      );
      addTearDown(controller.dispose);
      const kind = PointerDeviceKind.stylus;
      const start = Offset(180, 100);
      controller.start(
        const PointerDownEvent(kind: kind, position: start),
        start,
      );
      for (var i = 1; i <= 24; i++) {
        final angle = i * math.pi / 12;
        final point = Offset(
          100 + 80 * math.cos(angle),
          100 + 36 * math.sin(angle),
        );
        controller.move(PointerMoveEvent(kind: kind, position: point), point);
      }
      await tester.pump(const Duration(milliseconds: 510));
      final preview = controller.preview.value.single;
      controller.end(const PointerUpEvent(kind: kind, position: start), start);
      await tester.pump();
      expect(controller.saveError, isA<StateError>());
      expect(controller.preview.value.single, same(preview));
      final shape = attempts.single;
      expect(shape.kind, ShapeKind.ellipse);
      expect(shape.end.x - shape.start.x, 160);
      expect(shape.end.y - shape.start.y, 72);
      expect(shape.rgb, controller.color);
      expect(shape.width, controller.width);
      controller.retrySave();
      await tester.pump();
      expect(attempts, [shape, shape]);
      controller.discardFailedStroke();
      expect(controller.preview.value, isEmpty);
    },
  );

  testWidgets(
    'pen holds respect movement, jitter, early lift and cancellation',
    (tester) async {
      final saved = <StrokeInput>[];
      final controller = EditorController(
        page: _blankPage,
        reopenPage: () async => _blankPage,
        commitShape: (_) => fail('unexpected shape'),
        commitStroke: (ink) async {
          saved.add(ink);
          return _update(ink, saved.length);
        },
      );
      addTearDown(controller.dispose);
      const kind = PointerDeviceKind.stylus;
      void move(double x, double y) {
        final p = Offset(x, y);
        controller.move(PointerMoveEvent(kind: kind, position: p), p);
      }

      void line() {
        expect(
          controller.start(const PointerDownEvent(kind: kind), Offset.zero),
          isTrue,
        );
        move(40, 1);
        move(80, 0);
      }

      void lift() => controller.end(
        const PointerUpEvent(kind: kind, position: Offset(80, 0)),
        const Offset(80, 0),
      );
      PaintingStyle style() => controller.preview.value.single.paint.style;
      line();
      await tester.pump(const Duration(milliseconds: 499));
      lift();
      await tester.pump(const Duration(seconds: 1));
      expect(saved.single.samples, hasLength(3));
      line();
      await tester.pump(const Duration(milliseconds: 400));
      move(100, 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(style(), PaintingStyle.fill);
      move(101, 1);
      await tester.pump(const Duration(milliseconds: 310));
      expect(style(), PaintingStyle.stroke);
      final fixed = controller.preview.value.single;
      move(110, 50);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.preview.value.single, isNot(same(fixed)));
      expect(controller.preview.value.single.path.getBounds().height, 50);
      move(100, 13);
      expect(controller.preview.value.single.path.getBounds().height, 13);
      move(100, 12);
      expect(controller.preview.value.single.path.getBounds().height, 0);
      move(100, 95);
      expect(controller.preview.value.single.path.getBounds().height, 97.5);
      move(4, 110);
      expect(controller.preview.value.single.path.getBounds().width, 0);
      controller.cancel(0);
      line();
      move(110, 50);
      move(130, 5);
      await tester.pump(const Duration(seconds: 1));
      expect(style(), PaintingStyle.fill);
      controller.cancel(0);
      line();
      controller.cancel(0);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.preview.value, isEmpty);
      expect(saved, hasLength(1));
    },
  );

  testWidgets(
    'toolbar colors stay steady through drawing, saving and erasing',
    (tester) async {
      final save = Completer<StrokeUpdate>();
      final erase = Completer<EditorUpdate>();
      late StrokeInput input;
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (stroke) {
          input = stroke;
          return save.future;
        },
        reopenPage: () async => _blankPage,
        erase: (_, _, _) => erase.future,
        commitShape: (_) => fail('unexpected shape'),
        commitImage: (_, _) => fail('unexpected photo'),
        stepHistory: (_) => fail('history ran during input'),
        exportPdf: (_) => fail('unexpected export'),
        addPage: () => fail('page added during input'),
        loadPagePreview: (_) => fail('unexpected preview'),
        setPaper: (_) => fail('unexpected paper change'),
      )..canUndo = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: EditorScreen(controller: controller, showLibrary: true),
        ),
      );
      Map<String, Color?> tints() => {
        for (final label in [
          'Back',
          'Add photo',
          'Pages',
          'Add page',
          'Undo',
          'Redo',
          'Share',
          'Paper template',
        ])
          label: IconTheme.of(
            tester.element(
              find
                  .descendant(
                    of: find.byTooltip(label),
                    matching: label == 'Add photo'
                        ? find.byType(CustomPaint)
                        : find.byType(RichText),
                  )
                  .last,
            ),
          ).color,
      };
      final before = tints();
      expect(before['Undo'], isNotNull);
      expect(before['Redo'], isNot(before['Undo']));
      final origin = tester.getCenter(find.byKey(writingSurfaceKey));
      for (final erasing in [false, true]) {
        if (erasing) {
          await tester.tap(find.byTooltip('Eraser'));
          await tester.pumpAndSettle();
        }
        final pen = await tester.startGesture(
          origin,
          kind: PointerDeviceKind.stylus,
        );
        await pen.moveBy(const Offset(40, 15));
        await tester.pumpAndSettle();
        expect(tints(), before);
        await pen.up();
        await tester.pumpAndSettle();
        expect(tints(), before);
        expect(controller.canReopen, isFalse);
        for (final icon in [AppIcons.undo2, AppIcons.filePlus]) {
          final button = tester.widget<IconButton>(
            find.widgetWithIcon(IconButton, icon),
          );
          expect(button.onPressed, isNull);
        }
        if (erasing) {
          erase.complete(
            EditorUpdate(
              pageId: 1,
              removed: Uint32List(0),
              restored: [],
              paper: PagePaper.blank,
              canUndo: true,
              canRedo: false,
              durable: true,
            ),
          );
        } else {
          save.complete(_update(input, 1));
        }
        await tester.pumpAndSettle();
        expect(controller.canReopen, isTrue);
        expect(tints(), before);
      }
    },
  );

  testWidgets(
    'laser presets control dot size and color without leaving a tail',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (_) => fail('Laser entered the stroke queue'),
        reopenPage: () async => _blankPage,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final laser = find.byTooltip('Laser pointer');
      await tap(laser);
      expect(find.text('Tail'), findsNothing);
      await tap(laser);
      await tap(find.byTooltip('Blue'));
      await tap(find.byTooltip('Wide width'));
      for (final title in ['Tail', 'No Tail']) {
        final chip = find.widgetWithText(ChoiceChip, title);
        expect(
          chip.hitTestable(),
          findsOneWidget,
          reason: tester.getRect(chip).toString(),
        );
      }
      await tap(find.widgetWithText(ChoiceChip, 'No Tail'));
      final layer = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is LaserPainter,
      );
      final pen = await tester.startGesture(
        tester.getCenter(find.byKey(writingSurfaceKey)),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(80, 20));
      await tester.pumpAndSettle();
      expect(find.text('No Tail'), findsNothing);
      expect(
        layer,
        paints
          ..circle()
          ..circle(
            color: const Color(0xff2089df),
            radius:
                10 /
                (tester.getSize(find.byKey(writingSurfaceKey)).width / 768),
          ),
      );
      expect(layer, isNot(paints..path()));
      await pen.up();
      await tester.pump();
      expect(layer, isNot(paints..circle()));
      expect(layer, isNot(paints..path()));
      await tap(find.byTooltip('Pen'));
      expect(controller.color, autoInk);
      expect(controller.width, WritingTool.pen.width);
      await tap(laser);
      expect(controller.laserTail, isFalse);
      expect(controller.width, 5);
      expect(controller.color, 0x2089df);
    },
  );

  testWidgets('custom slots capture the chosen width and color per brush', (
    tester,
  ) async {
    final saved = <StrokeInput>[];
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (input) async {
        saved.add(input);
        return _update(input, saved.length);
      },
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    for (final tool in [
      WritingTool.pen,
      WritingTool.fountain,
      WritingTool.pencil,
      WritingTool.highlighter,
    ]) {
      controller.selectTool(tool);
      final rgb = 0x123450 + tool.index;
      controller.addColor(rgb);
      controller.addColor(rgb);
      expect(controller.swatches, hasLength(tool.supportsAutoInk ? 3 : 4));
      for (var i = 0; i < 3; i++) {
        controller.customizeWidth(i, 2.5 + i + tool.index);
      }
      for (var i = 0; i < 3; i++) {
        controller.selectSlot(i);
        await tester.drag(
          find.byKey(writingSurfaceKey),
          const Offset(55, 18),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(saved.last.width, 2.5 + i + tool.index);
        expect(saved.last.rgb, rgb);
        expect(saved.last.brush, tool.brush);
      }
      controller.removeColor(rgb);
      expect(controller.color, tool.rgb);
    }
    expect(saved, hasLength(12));
  });

  test('eraser respects breaks, fast crossings and long canvas strokes', () {
    final eraser = EraserPreview();
    addTearDown(eraser.dispose);
    final fragmented = InkPath(id: 1, rgb: 0, opacity: 1)
      ..add(const Offset(20, 100), 2)
      ..add(const Offset(50, 100), 2)
      ..startSegment()
      ..add(const Offset(150, 100), 2)
      ..add(const Offset(180, 100), 2);
    final long = InkPath(id: 2, rgb: 0, opacity: 1)
      ..add(const Offset(0, 100), 1)
      ..add(const Offset(30000, 100), 1);
    final marks = [fragmented, long];
    eraser.extend(marks, const Offset(100, 20), 8, false);
    eraser.extend(marks, const Offset(100, 180), 8, false);
    expect(eraser.hidden(fragmented), isFalse);
    expect(eraser.hidden(long), isTrue);
    eraser.extend(marks, const Offset(0, 20), 8, false);
    expect(eraser.hidden(fragmented), isTrue);
    eraser.clear();
    eraser.extend(marks, const Offset(30, 100), 8, true);
    eraser.extend(marks, const Offset(30, 50), 8, true);
    eraser.extend(marks, const Offset(160, 50), 8, true);
    eraser.extend(marks, const Offset(160, 100), 8, true);
    final mask = eraser.cut(fragmented)!;
    expect(mask.contains(const Offset(30, 100)), isTrue);
    expect(mask.contains(const Offset(160, 100)), isTrue);
    expect(mask.contains(const Offset(100, 50)), isFalse);
  });

  testWidgets('dense erasing repaints only touched groups', (tester) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
      erase: (_, _, _) async => fail('cancelled'),
    )..selectTool(WritingTool.eraser);
    addTearDown(controller.dispose);
    final marks = List.generate(200, (i) => _CountedMark(i + 1));
    final target = InkPath(id: 1, rgb: 0, opacity: 1)
      ..add(const Offset(200, 200), 2);
    controller.committed.value = [target, ...marks.skip(1)];
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    controller.start(
      const PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus),
      const Offset(200, 180),
    );
    await tester.pumpAndSettle();
    final before = marks.last.draws;
    final adjacent = marks[1].draws;
    controller.move(
      const PointerMoveEvent(pointer: 1, kind: PointerDeviceKind.stylus),
      const Offset(200, 210),
    );
    await tester.pump();
    expect(controller.eraserPreview.hidden(target), isTrue);
    expect(marks[1].draws, greaterThan(adjacent));
    expect(marks.last.draws, before);
    controller.cancel(1);
  });

  testWidgets(
    'partial mask clears only the swept ink pixels until cancellation',
    (tester) async {
      final controller =
          EditorController(
              page: _blankPage,
              commitStroke: (_) => fail('ink'),
              reopenPage: () async => _blankPage,
              erase: (_, _, _) async => fail('cancelled'),
            )
            ..selectTool(WritingTool.eraser)
            ..selectEraserMode(partial: true);
      addTearDown(controller.dispose);
      controller.committed.value = [
        InkPath(id: 1, rgb: 0x112233, opacity: 1)
          ..add(const Offset(280, 288), 6)
          ..add(const Offset(480, 288), 6),
      ];
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: EditorScreen(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<int> center() async {
        final surface =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = surface.toImageSync();
        final bytes = await tester.runAsync(() => image.toByteData());
        image.dispose();
        int pixel(int x) =>
            bytes!.getUint32(((300 + _pageOrigin.dy.toInt()) * 800 + x) * 4);
        expect(pixel(360), 0x112233ff);
        return pixel(400);
      }

      expect(await center(), 0x112233ff);
      controller.start(
        const PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus),
        const Offset(384, 288),
      );
      await tester.pump();
      expect(await center(), 0xfffefaff);
      controller.cancel(1);
      await tester.pump();
      expect(await center(), 0x112233ff);
    },
  );

  testWidgets('whole erase stops painting touched ink before lift', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
      erase: (_, _, _) async => fail('cancelled'),
    )..selectTool(WritingTool.eraser);
    addTearDown(controller.dispose);
    final first = _CountedMark(1);
    final other = _CountedMark(2);
    other.path.reset();
    other.startSegment();
    other.add(const Offset(200, 100), 2);
    controller.committed.value = [first, other];
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    final before = first.draws;
    final neighbor = other.draws;
    expect(before, greaterThan(0));
    controller.start(
      const PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus),
      const Offset(100, 100),
    );
    await tester.pump();
    expect(first.draws, before);
    expect(other.draws, greaterThan(neighbor));
    controller.move(
      const PointerMoveEvent(pointer: 1, kind: PointerDeviceKind.stylus),
      const Offset(250, 100),
    );
    final after = other.draws;
    await tester.pump();
    expect(other.draws, after);
    controller.cancel(1);
    await tester.pump();
    expect(first.draws, greaterThan(before));
    expect(other.draws, greaterThan(after));
  });

  testWidgets('live erase rolls back on cancel and a failed write', (
    tester,
  ) async {
    final result = Completer<EditorUpdate>();
    var calls = 0;
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
      erase: (_, _, _) {
        calls++;
        return result.future;
      },
    )..selectTool(WritingTool.eraser);
    addTearDown(controller.dispose);
    final mark = InkPath(rgb: 0, opacity: 1, id: 1)
      ..add(const Offset(100, 100), 2)
      ..add(const Offset(300, 100), 2);
    controller.committed.value = [mark];
    const down = PointerDownEvent(pointer: 1, kind: PointerDeviceKind.stylus);
    const hit = Offset(170, 100);
    controller.start(down, hit);
    expect(controller.eraserPreview.hidden(mark), isTrue);
    controller.cancel(1);
    expect(controller.eraserPreview.hidden(mark), isFalse);
    expect(calls, 0);
    controller.selectEraserMode(partial: true);
    controller.start(down, hit);
    final preview = controller.eraserPreview.cut(mark)!;
    expect(preview.contains(hit), isTrue);
    expect(preview.contains(const Offset(110, 100)), isFalse);
    controller.finishCapture(1);
    expect(calls, 1);
    expect(controller.eraserPreview.cut(mark), same(preview));
    result.completeError(StateError('failed'));
    await tester.pump();
    expect(controller.eraserPreview.cut(mark), isNull);
    expect(controller.committed.value.single.path.contains(hit), isTrue);
  });

  testWidgets('eraser ring follows hover and contact without a trail', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
      erase: (_, _, _) async => fail('cancelled erasure'),
    )..selectTool(WritingTool.eraser);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final canvas = find.byKey(writingSurfaceKey);
    final ring = find.byKey(const ValueKey('eraser-tip'));
    final center = tester.getCenter(canvas);
    final pen = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await pen.addPointer(location: center);
    await pen.moveTo(center + const Offset(30, 0));
    await tester.pump();
    expect(ring, paints..circle(x: tester.getSize(canvas).width / 2 + 30));
    await pen.removePointer();
    await tester.pump();
    expect(ring, isNot(paints..circle()));
    await pen.addPointer(location: center);
    await pen.moveTo(center + const Offset(10, 0));
    await tester.pump(const Duration(seconds: 2));
    expect(ring, paints..circle());
    await pen.down(center);
    await pen.moveBy(const Offset(-32, 0));
    await tester.pump();
    expect(ring, paints..circle(x: tester.getSize(canvas).width / 2 - 32));
    expect(controller.preview.value, isEmpty);
    await pen.cancel();
    await tester.pump();
    expect(ring, isNot(paints..circle()));
    await pen.removePointer();
  });

  testWidgets('Text presets offer pinned Auto Ink without stroke controls', (
    tester,
  ) async {
    final controller = EditorController(
      commitText: (_, _, _, _, _, _) => fail('unexpected text insertion'),
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    for (final title in ['Text', 'Text', 'Auto Ink']) {
      await tester.tap(find.byTooltip(title));
      await tester.pumpAndSettle();
    }
    expect(controller.textColor, autoInk);
    expect(find.byTooltip('More colors'), findsOneWidget);
    expect(find.byTooltip('Line style'), findsNothing);
    expect(find.byTooltip('Medium width'), findsNothing);
    expect(controller.recentColors, isEmpty);
  });

  testWidgets('color presets scroll independently of pinned tools', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('ink'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.tap(find.byTooltip('Pen'));
    await tester.pumpAndSettle();
    List<Rect> controls() => [
      for (final title in [
        'Pen',
        'Auto Ink',
        'More colors',
        'Medium width',
        'Line style',
      ])
        tester.getRect(find.byTooltip(title)),
    ];
    final before = controls();
    for (var i = 0; i < 40; i++) {
      controller.addColor(0x110000 + i);
    }
    await tester.pumpAndSettle();
    expect(controls(), before);
    final last = find.byTooltip('#110027');
    expect(last.hitTestable(), findsOneWidget);
    expect(find.byTooltip('Ink black').hitTestable(), findsNothing);
    await tester.drag(last, const Offset(2200, 0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ink black').hitTestable(), findsOneWidget);
    expect(last.hitTestable(), findsNothing);
    expect(controls(), before);

    for (var i = 40; i < 62; i++) {
      controller.addColor(0x110000 + i);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('#11003D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Purple ink'));
    await tester.pumpAndSettle();
    expect(controller.swatches, hasLength(64));
    expect(controller.swatches.last, 0xa15bc5);
  });

  testWidgets('selected slots open a width rail and a paged color grid', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('unexpected stroke'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    Future<void> tap(String name) async {
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
    }

    await tap('Pen');
    await tap('Medium width');
    expect(find.text('Width: 3.2'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 12);
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(controller.width, greaterThan(4));
    await tester.tapAt(const Offset(20, 550));
    await tester.pumpAndSettle();
    final initial = controller.swatches.toList();
    expect(controller.color, autoInk);
    await tap('Auto Ink');
    expect(find.byType(PageView), findsNothing);
    expect(controller.recentColors, isEmpty);
    await tap('Ink black');
    await tap('Ink black');
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(400, 0));
    await tester.pumpAndSettle();
    await tap('Purple ink');
    expect(controller.color, 0xa15bc5);
    expect(controller.swatches, [0xa15bc5, ...initial.skip(1)]);
    await tap('More colors');
    await tap('Custom color');
    final field = find.byType(TextField);
    final hue = find.bySemanticsLabel('Hue');
    final square = find.bySemanticsLabel('Saturation and brightness');
    await tester.tap(hue);
    await tester.tap(square);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isNot('A15BC5'));
    await tester.enterText(field, '12zz');
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, AppIcons.check))
          .onPressed,
      isNull,
    );
    await tester.enterText(field, '#1724CB');
    await tester.pump();
    await tap('Use color');
    expect(controller.color, 0x1724cb);
    expect(controller.swatches, [0xa15bc5, ...initial.skip(1), 0x1724cb]);
  });

  testWidgets('laser holds a dot, fades after release and never commits', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (_) => fail('Laser entered the stroke queue'),
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    await tester.tap(find.byTooltip('Laser pointer'));
    await tester.pumpAndSettle();
    final layer = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is LaserPainter,
    );
    final origin = tester.getCenter(find.byKey(writingSurfaceKey));
    final pen = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump(const Duration(seconds: 4));
    const red = Color(0xffff172a);
    expect(
      layer,
      paints
        ..circle(color: red.withValues(alpha: .65), hasMaskFilter: true)
        ..circle(color: red, hasMaskFilter: false),
    );
    await pen.moveBy(const Offset(80, 20));
    await tester.pump();
    expect(
      layer,
      paints
        ..path(color: red.withValues(alpha: .55), hasMaskFilter: true)
        ..path(color: red, hasMaskFilter: false),
    );
    await pen.up();
    await tester.pump();
    expect(
      layer,
      paints
        ..path(color: red.withValues(alpha: .55), hasMaskFilter: true)
        ..path(color: red, hasMaskFilter: false),
    );
    expect(layer, isNot(paints..circle()));
    await tester.pump(const Duration(milliseconds: 750));
    final secondMark = await tester.startGesture(
      origin + const Offset(0, 40),
      kind: PointerDeviceKind.stylus,
    );
    await secondMark.moveBy(const Offset(80, 20));
    await secondMark.up();
    await tester.pump();
    expect(
      layer,
      paints
        ..path(color: red.withValues(alpha: .55), hasMaskFilter: true)
        ..path(color: red, hasMaskFilter: false)
        ..path(color: red.withValues(alpha: .55), hasMaskFilter: true)
        ..path(color: red, hasMaskFilter: false),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      layer,
      paints
        ..path(hasMaskFilter: true)
        ..path(hasMaskFilter: false)
        ..path(hasMaskFilter: true)
        ..path(hasMaskFilter: false),
    );
    expect(layer, isNot(paints..path(color: red)));
    expect(layer, isNot(paints..path(color: red.withValues(alpha: .55))));
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump();
    expect(layer, isNot(paints..path()));
    expect(controller.canUndo, isFalse);
    expect(controller.preview.value, isEmpty);
    expect(controller.committed.value, isEmpty);
  });

  testWidgets('a second finger cancels the laser for navigation', (
    tester,
  ) async {
    final controller = EditorController(
      page: _blankPage,
      fingerDrawing: true,
      commitStroke: (_) => fail('Cancelled laser entered the stroke queue'),
      reopenPage: () async => _blankPage,
    )..selectTool(WritingTool.laser);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final origin = tester.getCenter(find.byKey(writingSurfaceKey));
    final layer = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is LaserPainter,
    );
    final finger = await tester.startGesture(origin);
    await finger.moveBy(const Offset(35, 12));
    await tester.pump();
    expect(layer, paints..circle());
    final second = await tester.startGesture(origin - const Offset(50, 0));
    await tester.pump();
    expect(layer, isNot(paints..circle()));
    expect(layer, isNot(paints..path()));
    await second.up();
    await finger.up();
    expect(controller.canUndo, isFalse);
  });

  testWidgets('previews stylus ink and keeps pending strokes in order', (
    tester,
  ) async {
    final commits = <StrokeInput>[];
    final replies = <Completer<StrokeUpdate>>[];
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (input) {
        commits.add(input);
        final reply = Completer<StrokeUpdate>();
        replies.add(reply);
        return reply.future;
      },
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final origin =
        tester.getCenter(find.byKey(writingSurfaceKey)) + _pageOrigin;

    await tester.dragFrom(origin, const Offset(20, 0));
    expect(commits, isEmpty);
    final pen = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(25, 10));
    await tester.pump();
    expect(
      controller.preview.value.single.path.contains(const Offset(384, 288)),
      isTrue,
    );
    expect(commits, isEmpty);

    await pen.up();
    await tester.pump();
    expect(commits, hasLength(1));
    expect(controller.preview.value, hasLength(1));
    expect(controller.canReopen, isFalse);
    expect(commits.first.samples.first.x, closeTo(384, 0.001));
    expect(commits.first.samples.first.timeMs, 0);

    await tester.dragFrom(
      origin,
      const Offset(-25, 10),
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump();
    expect(commits, hasLength(1));
    expect(controller.preview.value, hasLength(2));

    replies[0].complete(_update(commits[0], 1));
    await tester.pump();
    expect(commits, hasLength(2));
    expect(controller.committed.value, hasLength(1));
    expect(controller.preview.value, hasLength(1));

    replies[1].complete(_update(commits[1], 2));
    await tester.pump();
    expect(controller.committed.value, hasLength(2));
    expect(controller.preview.value, isEmpty);
    expect(controller.canReopen, isTrue);
    expect(find.text('Saved on this device'), findsNothing);

    await tester.tap(find.byTooltip('Pen'));
    await tester.pumpAndSettle();
    expect(find.text('Dashed'), findsNothing);
    await tester.tap(find.byTooltip('Line style'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Dashed'));
    await tester.pumpAndSettle();
    expect(controller.line, StrokeLine.dashed);
  });

  testWidgets('one finger tap offers rounded Paste in every tool', (
    tester,
  ) async {
    var pastes = 0;
    final controller = EditorController(
      page: _blankPage,
      fingerDrawing: true,
      pasteSelection: (point) async {
        pastes++;
        return EditorUpdate(
          pageId: _blankPage.pageId,
          removed: Uint32List(0),
          restored: const [],
          paper: _blankPage.paper,
          canUndo: true,
          canRedo: false,
          durable: true,
        );
      },
      commitStroke: (_) => fail('tap created a dot'),
      reopenPage: () async => _blankPage,
      hitTestLasso: (_) => fail('finger traced a lasso'),
      transformSelection: (_, _) => fail('finger moved a selection'),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final point = tester.getCenter(find.byKey(writingSurfaceKey));
    controller.selectTool(WritingTool.lasso);
    await tester.pump();
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(find.text('Paste'), findsNothing);
    for (final tool in WritingTool.values) {
      controller.selectTool(tool);
      controller.hasSelectionClipboard = true;
      await tester.pump();
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(find.text('Paste'), findsOneWidget, reason: tool.name);
      final menu = Theme.of(tester.element(find.text('Paste'))).popupMenuTheme;
      expect(
        (menu.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(22),
      );
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(pastes, tool.index + 1);
      expect(controller.tool, tool);
    }
  });

  testWidgets(
    'finger taps edit points without starting a lasso or moving the stroke',
    (tester) async {
      const points = [
        RenderPoint(x: 304, y: 288, radius: 2, breakBefore: true),
        RenderPoint(x: 464, y: 288, radius: 2, breakBefore: false),
      ];
      final controller = EditorController(
        page: const PageSnapshot(
          infiniteCanvas: false,
          paper: PagePaper.blank,
          canUndo: false,
          canRedo: false,
          notebookId: 'test-notebook',
          title: 'Test notebook',
          pageId: 1,
          width: 768,
          height: 1024,
          maxStrokeSamples: 16384,
          strokes: [
            RenderedStroke(
              brush: InkBrush.pen,
              id: 1,
              rgb: 0,
              opacity: 1,
              points: points,
            ),
          ],
        ),
        fingerDrawing: true,
        commitStroke: (_) => fail('tap created a dot'),
        reopenPage: () async => _blankPage,
        hitTestLasso: (_) => fail('finger traced a lasso'),
        transformSelection: (_, _) => fail('finger moved a selection'),
        editableOutline: (id) async => const EditableOutline(points: points),
        reshape: (_, _) => fail('unexpected point edit'),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      final center =
          tester.getCenter(find.byKey(writingSurfaceKey)) + _pageOrigin;
      final handle = find.byKey(const ValueKey('shape-control-0'));
      for (final tool in [WritingTool.pen, WritingTool.lasso]) {
        controller.selectTool(tool);
        await tester.pumpAndSettle();
        for (var tap = 0; tap < 2; tap++) {
          await tester.tapAt(center, kind: PointerDeviceKind.touch);
          await tester.pumpAndSettle();
          expect(handle, findsOneWidget);
          expect(find.byType(LassoOverlay), findsNothing);
          expect(find.byKey(lassoSelectionKey), findsNothing);
          expect(find.text('Copy'), findsNothing);
          expect(controller.tool, tool);
        }
        await tester.tapAt(center + const Offset(0, 70));
        await tester.pumpAndSettle();
        expect(handle, findsNothing);
        expect(find.byKey(lassoSelectionKey), findsNothing);
      }
    },
  );

  testWidgets('finger taps select the topmost media without drawing a dot', (
    tester,
  ) async {
    const lower = RenderedStroke(
      brush: InkBrush.pen,
      id: 1,
      rgb: 0,
      opacity: 1,
      points: [],
      media: RenderedMedia(
        x: 344,
        y: 244,
        width: 80,
        height: 88,
        label: 'Lower text',
        transform: SelectionTransform(a: 1, b: 0, tx: 0, ty: 0),
      ),
    );
    const diagonal = .7071067811865476;
    const upper = RenderedStroke(
      brush: InkBrush.pen,
      id: 2,
      rgb: 0,
      opacity: 1,
      points: [],
      media: RenderedMedia(
        x: 0,
        y: 0,
        width: 52,
        height: 30,
        label: 'Rotated text',
        transform: SelectionTransform(
          a: diagonal,
          b: diagonal,
          tx: 384 - 11 * diagonal,
          ty: 288 - 41 * diagonal,
        ),
      ),
    );
    final deleted = <int>[];
    final drawn = <StrokeInput>[];
    final controller = EditorController(
      page: const PageSnapshot(
        infiniteCanvas: false,
        paper: PagePaper.blank,
        canUndo: false,
        canRedo: false,
        notebookId: 'test-notebook',
        title: 'Test notebook',
        pageId: 1,
        width: 768,
        height: 1024,
        maxStrokeSamples: 16_384,
        strokes: [lower, upper],
      ),
      fingerDrawing: true,
      commitStroke: (input) async {
        drawn.add(input);
        return _update(input, 2 + drawn.length);
      },
      reopenPage: () async => _blankPage,
      hitTestLasso: (_) async =>
          throw StateError('A tap does not trace a lasso'),
      transformSelection: (_, _) async =>
          throw StateError('Unexpected transform'),
      deleteSelection: (ids) async {
        deleted.addAll(ids);
        return EditorUpdate(
          pageId: 1,
          removed: Uint32List.fromList(ids),
          restored: [],
          paper: PagePaper.blank,
          canUndo: true,
          canRedo: false,
          durable: true,
        );
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final canvas = find.byKey(writingSurfaceKey);
    final center = tester.getCenter(canvas) + _pageOrigin;
    final outside = center + const Offset(140, 65);
    await tester.tap(find.byTooltip('Highlighter'));
    await tester.pumpAndSettle();

    final first = await tester.startGesture(center);
    final second = await tester.startGesture(center + const Offset(150, 0));
    await second.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(find.byKey(lassoSelectionKey), findsNothing);
    expect(drawn, isEmpty);

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(find.byKey(lassoSelectionKey), findsOneWidget);
    expect(controller.tool, WritingTool.highlighter);
    final frame = tester.widget<LassoOverlay>(find.byType(LassoOverlay)).frame!;
    final frameWidth = frame.corners[1].dx - frame.corners[0].dx;
    expect(frameWidth, closeTo((52 + 30) * diagonal * (800 / 768) + 10, 0.01));
    expect(drawn, isEmpty);
    await tester.tapAt(outside);
    await tester.pumpAndSettle();
    expect(find.byKey(lassoSelectionKey), findsNothing);
    expect(drawn, isEmpty);
    expect(controller.tool, WritingTool.highlighter);

    // Inside the rotated mark's bounding box but outside its actual corners.
    final lowerHit = center - const Offset(0, 25);
    await tester.tapAt(lowerHit);
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    await tester.tapAt(lowerHit);
    await tester.pump();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Cut'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted, [1]);
    expect(controller.tool, WritingTool.highlighter);
    expect(controller.committed.value.single.id, upper.id);

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(find.byKey(lassoSelectionKey), findsOneWidget);
    expect(drawn, isEmpty);
    await tester.tapAt(center, kind: PointerDeviceKind.stylus);
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(drawn, isEmpty);
    await tester.dragFrom(
      center,
      const Offset(32, 0),
      kind: PointerDeviceKind.stylus,
    );
    await tester.pumpAndSettle();
    expect(drawn.single.brush, InkBrush.highlighter);
    expect(find.byKey(lassoSelectionKey), findsNothing);
    expect(controller.tool, WritingTool.highlighter);

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(find.byKey(lassoSelectionKey), findsOneWidget);
    await tester.dragFrom(outside, const Offset(54, 16));
    await tester.pumpAndSettle();
    expect(drawn, hasLength(2));
    expect(drawn.last.brush, InkBrush.highlighter);
    expect(find.byKey(lassoSelectionKey), findsNothing);
  });

  testWidgets('keeps failed ink visible and retries without losing it', (
    tester,
  ) async {
    final attempts = <StrokeInput>[];
    final controller = EditorController(
      page: _blankPage,
      fingerDrawing: true,
      commitStroke: (input) async {
        attempts.add(input);
        if (attempts.length == 1) {
          throw StateError('Disk temporarily unavailable');
        }
        return _update(input, 1);
      },
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final surface = find.byKey(writingSurfaceKey);
    await tester.drag(surface, const Offset(30, 15));
    await tester.pump();
    expect(find.textContaining('Disk temporarily unavailable'), findsOneWidget);
    expect(controller.preview.value, hasLength(1));
    expect(controller.committed.value, isEmpty);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(attempts, hasLength(2));
    expect(attempts.first.samples, attempts.last.samples);
    expect(controller.preview.value, isEmpty);
    expect(controller.committed.value, hasLength(1));
  });

  testWidgets(
    'cancels interrupted strokes and lays out both tablet orientations',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (input) async => throw StateError('Unexpected commit'),
        reopenPage: () async => _blankPage,
      );
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      final canvas = find.byKey(writingSurfaceKey);
      final firstSize = tester.getSize(canvas);
      final pen = await tester.startGesture(
        tester.getCenter(canvas),
        kind: PointerDeviceKind.stylus,
      );
      await pen.cancel();
      await tester.pump();
      expect(controller.preview.value, isEmpty);
      expect(controller.canReopen, isTrue);

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      final rotatedSize = tester.getSize(canvas);
      expect(firstSize.height, greaterThan(rotatedSize.height));
      expect(firstSize, const Size(800, 1200));
      expect(rotatedSize, const Size(1200, 800));
      expect(tester.takeException(), isNull);
    },
  );
}

/// Opens a notebook that can take new pages, scrolled to the end.
Future<
  ({
    EditorController controller,
    WritingCanvasState state,
    Finder surface,
    List<int> added,
  })
>
_pullEditor(
  WidgetTester tester, {
  int count = 2,
  bool canvas = false,
  bool rtl = false,
  bool reduced = false,
  Object? Function()? failAdd,
}) async {
  final added = <int>[];
  final side = canvas ? 32768.0 : null;
  PageSnapshot snapshot(int id) => PageSnapshot(
    infiniteCanvas: canvas,
    paper: PagePaper.blank,
    canUndo: false,
    canRedo: false,
    notebookId: 'test-notebook',
    title: 'Test notebook',
    pageId: id,
    width: side ?? 768,
    height: side ?? 1024,
    maxStrokeSamples: 16_384,
    strokes: const [],
  );
  final controller = EditorController(
    page: snapshot(1),
    pages: [
      for (var id = 1; id <= count; id++)
        PageSize(id: id, width: side ?? 768, height: side ?? 1024),
    ],
    commitStroke: (_) => fail('unexpected stroke'),
    reopenPage: () async => snapshot(1),
    loadPage: (id) async => snapshot(id),
    addPage: () async {
      final error = failAdd?.call();
      if (error != null) throw error;
      final id = count + added.length + 1;
      added.add(id);
      return AddedPage(page: snapshot(id), durable: true);
    },
  );
  addTearDown(controller.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = rtl ? const Size(600, 800) : const Size(800, 600);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(rtl ? 'he' : 'en'),
      supportedLocales: const [Locale('en'), Locale('he')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: EditorScreen(controller: controller),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final surface = find.byKey(writingSurfaceKey);
  final state = tester.state<WritingCanvasState>(find.byType(WritingCanvas));
  if (!canvas) {
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(surface),
        scrollDelta: const Offset(0, 9000),
      ),
    );
    await tester.pumpAndSettle();
  }
  return (controller: controller, state: state, surface: surface, added: added);
}

StrokeUpdate _update(StrokeInput input, int id) => StrokeUpdate(
  durable: true,
  stroke: RenderedStroke(
    brush: InkBrush.pen,
    id: id,
    rgb: input.rgb,
    opacity: input.opacity,
    points: input.samples
        .map(
          (sample) => RenderPoint(
            x: sample.x,
            y: sample.y,
            radius: 2,
            breakBefore: false,
          ),
        )
        .toList(),
  ),
);
