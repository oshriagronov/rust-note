import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/page_browser.dart';
import 'package:rust_note/features/library/notebook_gallery.dart';
import 'package:rust_note/rendering/page_image.dart';

const _photoColor = 0x008477;
const _textColor = 0xa62185;
const _originalInk = 0x2255bb;
const _editedInk = 0xc84519;
const _paperColor = 0xffe6bc;

List<RenderedStroke> _artwork(Uint8List png, int ink) => [
  RenderedStroke(
    id: 1,
    brush: InkBrush.pen,
    rgb: 0,
    opacity: 1,
    points: const [],
    media: RenderedMedia(
      x: 0,
      y: 0,
      width: 44,
      height: 30,
      png: png,
      transform: const SelectionTransform(a: 1, b: 0, tx: 52, ty: 16),
    ),
  ),
  RenderedStroke(
    id: 2,
    brush: InkBrush.pen,
    rgb: _textColor,
    opacity: 1,
    points: const [],
    media: RenderedMedia(
      x: 104,
      y: 16,
      width: 20,
      height: 28,
      label: 'L',
      outline: Float32List.fromList([
        0,
        0,
        0,
        1,
        8,
        0,
        1,
        8,
        20,
        1,
        20,
        20,
        1,
        20,
        28,
        1,
        0,
        28,
        4,
      ]),
      transform: const SelectionTransform(a: 1, b: 0, tx: 0, ty: 0),
    ),
  ),
  for (var stroke = 0; stroke < 200; stroke++)
    RenderedStroke(
      id: stroke + 3,
      brush: InkBrush.pen,
      rgb: ink,
      opacity: 1,
      points: [
        for (var point = 0; point < 24; point++)
          RenderPoint(
            x: (12 + point * 5).toDouble(),
            y: (56 + stroke % 10 * 2).toDouble(),
            radius: 1.6,
            breakBefore: false,
          ),
      ],
    ),
];

void main() => registerThumbnailGridTests();

void registerThumbnailGridTests() {
  for (final pageGrid in [false, true]) {
    testWidgets(
      '${pageGrid ? 'page' : 'library'} grid preserves mixed artwork and refreshes it',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        tester.view.physicalSize = const Size(820, 1100);
        final png = (await tester.runAsync(
          () => renderPageImage(
            size: const Size(44, 30),
            paper: PagePaper.blank,
            paperRgb: _photoColor,
            marks: [],
            infiniteCanvas: false,
            jpeg: false,
          ),
        ))!;
        var marks = _artwork(png, _originalInk);
        PageSnapshot snapshot() => PageSnapshot(
          infiniteCanvas: false,
          notebookId: 'mixed',
          title: 'Mixed media',
          pageId: 1,
          width: 160,
          height: 100,
          maxStrokeSamples: 1024,
          paper: PagePaper.blank,
          paperRgb: _paperColor,
          canUndo: false,
          canRedo: false,
          strokes: marks,
        );
        final controller = EditorController(
          page: snapshot(),
          commitStroke: (_) => fail('unexpected stroke'),
          reopenPage: () async => snapshot(),
          loadPagePreview: (_) async => PagePreview(
            width: 160,
            height: 100,
            paper: PagePaper.blank,
            paperRgb: _paperColor,
            strokes: marks,
          ),
        );
        addTearDown(controller.dispose);
        const book = WorkspaceBook(
          id: 'mixed',
          title: 'Mixed media',
          favorite: false,
          createdMs: 0,
          modifiedMs: 0,
          infiniteCanvas: false,
          pageCount: 1,
        );
        Widget grid() => pageGrid
            ? ListenableBuilder(
                listenable: controller,
                builder: (_, _) => PageBrowser(
                  controller: controller,
                  label: (en, he) => en,
                  onSelect: (_) {},
                  onClose: () {},
                ),
              )
            : NotebookGallery(
                notebooks: const [book],
                folders: const [],
                childFolders: const [],
                onOpenFolder: (_) {},
                view: NotebookView.grid,
                thumbnail: (_) async => NotebookThumbnail(
                  width: 160,
                  height: 100,
                  paper: PagePaper.blank,
                  paperRgb: _paperColor,
                  strokes: marks,
                ),
                onOpen: (_) {},
                onAction: (_, _) {},
                interactive: true,
                location: 'All',
              );

        const capture = ValueKey('grid-capture');
        Future<void> showGrid() async {
          await tester.runAsync(() async {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: RepaintBoundary(key: capture, child: grid()),
                ),
              ),
            );
            await tester.pumpAndSettle();
          });
        }

        Future<void> verifyArtwork(int color) async {
          final artwork = pageGrid
              ? find
                    .descendant(
                      of: find.byType(PageTile),
                      matching: find.byType(ClipRRect),
                    )
                    .first
              : find.byKey(const ValueKey('notebook-paper-preview'));
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(capture),
          );
          // Let the thumbnail finish its asynchronous embedded PNG decode.
          await tester.runAsync(() async {
            for (var attempt = 0; attempt < 30; attempt++) {
              await tester.pump();
              final size = tester.getSize(artwork);
              final topLeft =
                  tester.getTopLeft(artwork) -
                  tester.getTopLeft(find.byKey(capture));
              final scale = math.min(size.width / 160, size.height / 100);
              final origin =
                  topLeft +
                  Offset(
                    (size.width - 160 * scale) / 2,
                    (size.height - 100 * scale) / 2,
                  );
              final image = boundary.toImageSync();
              final bytes = (await image.toByteData())!;
              final width = image.width;
              image.dispose();
              int pixel(double x, double y) => bytes.getUint32(
                ((origin.dy + y * scale).floor() * width +
                        (origin.dx + x * scale).floor()) *
                    4,
              );
              if (pixel(72, 30) != (_photoColor << 8 | 0xff) && attempt < 29) {
                continue;
              }
              if (pageGrid) expect(size.aspectRatio, closeTo(1.6, .02));
              expect(pixel(148, 87), _paperColor << 8 | 0xff);
              expect(pixel(72, 30), _photoColor << 8 | 0xff);
              expect(pixel(91, 39), _photoColor << 8 | 0xff);
              expect(pixel(101, 39), _paperColor << 8 | 0xff);
              expect(pixel(108, 23), _textColor << 8 | 0xff);
              expect(pixel(120, 24), _paperColor << 8 | 0xff);
              expect(pixel(75, 66), color << 8 | 0xff);
              return;
            }
          });
        }

        await showGrid();
        await verifyArtwork(_originalInk);

        tester.view.physicalSize = const Size(1100, 820);
        await showGrid();
        await verifyArtwork(_originalInk);

        marks = _artwork(png, _editedInk);
        if (pageGrid) await controller.reopen();
        await showGrid();
        await verifyArtwork(_editedInk);

        await tester.pumpWidget(const SizedBox.shrink());
        await showGrid();
        await verifyArtwork(_editedInk);
      },
    );
  }
}
