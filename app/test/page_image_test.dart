import 'dart:ui';

import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:flutter/widgets.dart' show MediaQuery, MediaQueryData, RawImage;
import 'package:rust_note/rendering/page_thumbnail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/rendering/ink_path.dart';
import 'package:rust_note/rendering/page_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<RenderedStroke> filledPage(int rgb) {
    RenderedStroke line(
      int id,
      double x,
      double end,
      double y,
      int color, {
      bool marker = false,
    }) => RenderedStroke(
      id: id,
      brush: marker ? InkBrush.highlighter : InkBrush.pen,
      rgb: color,
      opacity: marker ? .45 : 1,
      points: [
        for (final px in [x, end])
          RenderPoint(x: px, y: y, radius: marker ? 7 : 2, breakBefore: false),
      ],
    );
    return [
      for (var y = 8; y <= 28; y += 2) line(y, 6, 32, y.toDouble(), rgb),
      line(31, 42, 56, 18, 0x3364c2),
      line(32, 3, 58, 18, 0xffff00, marker: true),
    ];
  }

  test(
    'repeated wide highlights use one draw each, even beside handwriting',
    () {
      final pen = InkPath(id: 1, rgb: 0, opacity: 1)
        ..add(const Offset(100, 103), 64)
        ..add(const Offset(300, 103), 64);
      final writing = InkPath(id: 2, rgb: 0x334455, opacity: 1)
        ..add(const Offset(150, 210), 2);
      final markers = List.generate(
        20,
        (i) =>
            InkPath(
                id: i + 3,
                rgb: 0xffee00,
                opacity: .45,
                brush: InkBrush.highlighter,
              )
              ..add(Offset(50, 40.0 + i * 5), 8)
              ..add(Offset(350, 40.0 + i * 5), 8),
      );
      final page = [writing, pen, ...markers];
      expect(inkPaintOrder(page), same(page));
      final earlier = InkPath(
        id: 42,
        rgb: 0xff0000,
        opacity: .4,
        brush: InkBrush.highlighter,
      )..add(const Offset(150, 210), 8);
      expect(inkPaintOrder([writing, earlier, pen, ...markers]), [
        earlier,
        writing,
        pen,
        ...markers,
      ]);
      final crossing =
          InkPath(
              id: 44,
              rgb: 0x00ff00,
              opacity: .4,
              brush: InkBrush.highlighter,
            )
            ..add(const Offset(150, 120), 8)
            ..add(const Offset(150, 220), 8);
      final mixed = inkPaintOrder([...page, crossing]);
      expect(mixed.indexOf(markers.last), lessThan(mixed.indexOf(crossing)));
      expect(mixed.indexOf(crossing), lessThan(mixed.indexOf(writing)));
      expect(mixed.last.id, crossing.id);
    },
  );

  test(
    'wide pen keeps marker color at straight edges and rounded caps',
    () async {
      final pen = InkPath(id: 1, rgb: 0, opacity: 1)
        ..add(const Offset(100, 103), 64)
        ..add(const Offset(300, 103), 64);
      final marker =
          InkPath(
              id: 2,
              brush: InkBrush.highlighter,
              rgb: 0xffff00,
              opacity: .45,
            )
            ..add(const Offset(5, 42), 8)
            ..add(const Offset(395, 42), 8);
      final bytes = await renderPageImage(
        size: const Size(400, 200),
        paper: PagePaper.blank,
        paperRgb: 0xffffff,
        marks: [pen, marker],
        infiniteCanvas: false,
        jpeg: false,
      );
      final image = await decodeImageFromList(bytes);
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      int pixel(int x, int y) =>
          data.getUint32((2 * y * image.width + 2 * x) * 4);
      for (final x in [90, 150, 310]) {
        expect(pixel(x, 41), pixel(150, 48));
        expect(pixel(x, 41) >> 24, inInclusiveRange(113, 116));
        expect(pixel(x, 37), pixel(10, 37));
      }
      expect(pixel(80, 41), pixel(10, 41));
      expect(pixel(150, 52), 0x000000ff);
    },
  );

  test('one marker crosses a fill and thin handwriting on light, dark and imported pages', () async {
    final background = await renderPageImage(
      size: const Size.square(30),
      paper: PagePaper.blank,
      marks: [],
      infiniteCanvas: false,
      jpeg: false,
    );
    for (final paper in [0xffffff, 0x121212, null]) {
      final rgb = paper == 0x121212 ? 0x335599 : 0;
      final marks = [
        if (paper == null)
          InkPath(
            id: 1,
            rgb: 0,
            opacity: 1,
            media: RenderedMedia(
              x: 0,
              y: 0,
              width: 60,
              height: 60,
              transform: identityTransform,
              png: background,
              fixed: true,
            ),
          ),
        ...filledPage(rgb).map(InkPath.committed),
      ];
      final bytes = await renderPageImage(
        size: const Size.square(60),
        paper: PagePaper.blank,
        paperRgb: paper,
        marks: marks,
        infiniteCanvas: false,
        jpeg: false,
      );
      final image = await decodeImageFromList(bytes);
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      int pixel(int x, int y) =>
          data.getUint32((y * 2 * image.width + x * 2) * 4);
      expect(pixel(18, 18) >> 24, inInclusiveRange(113, 116 + (rgb >> 16)));
      expect(pixel(18, 27), rgb << 8 | 255);
      expect(pixel(48, 18), 0x3364c2ff);
      expect(
        inkPaintOrder(marks).last
            .touches(const Offset(18, 18), const Offset(18, 18), 1),
        isTrue,
      );
    }
  });

  testWidgets('reconstructed thumbnail keeps marker over black fill', (
    tester,
  ) async {
    final thumbnail = PageThumbnail(
      paperRgb: null,
      size: const Size.square(60),
      paper: PagePaper.blank,
      strokes: filledPage(0),
      rasterEdge: 60,
    );
    await tester.runAsync(thumbnail.warm);
    await tester.pumpWidget(
      MediaQuery(data: const MediaQueryData(), child: thumbnail),
    );
    final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
    final data = await tester.runAsync(() => image.toByteData());
    expect(data!.getUint8((18 * 60 + 18) * 4), inInclusiveRange(113, 116));
    expect(data.getUint32((18 * 60 + 48) * 4), 0x3364c2ff);
  });

  test(
    'finished highlights preserve pen pixels in either drawing order',
    () async {
      for (final alpha in [.30, .45, .60]) {
        final pen = InkPath(id: 1, rgb: 0x3364c2, opacity: 1)
          ..add(const Offset(16, 16), 3);
        final highlight = InkPath(
          id: 2,
          brush: InkBrush.highlighter,
          rgb: 0xf1be49,
          opacity: alpha,
        )..add(const Offset(16, 16), 10);
        for (final marks in [
          [pen, highlight],
          [highlight, pen],
        ]) {
          final original = marks.toList();
          final bytes = await renderPageImage(
            size: const Size(32, 32),
            paper: PagePaper.blank,
            marks: marks,
            infiniteCanvas: false,
            jpeg: false,
          );
          final image = await decodeImageFromList(bytes);
          addTearDown(image.dispose);
          final data = (await image.toByteData())!;
          int pixel(int x) => data.getUint32((32 * image.width + x) * 4);
          expect(pixel(32), 0x3364c2ff);
          expect(pixel(44), isNot(pixel(2)));
          expect(marks, original);
        }
      }
    },
  );

  test('paint order spans layer boundaries and preserves each group', () {
    final pens = List.generate(
      130,
      (id) => InkPath(id: id, rgb: 0, opacity: 1),
    );
    InkPath marker(int id) => InkPath(
      id: id,
      brush: InkBrush.highlighter,
      rgb: 0xffee00,
      opacity: .45,
    );
    final highlights = [marker(131), marker(132)];
    final marks = [
      ...pens.take(65),
      highlights.first,
      ...pens.skip(65),
      highlights.last,
    ];
    final ordered = inkPaintOrder(marks);
    expect(ordered, [...highlights, ...pens]);
    expect(inkPaintOrder(marks), same(ordered));
    expect(inkPaintOrder(pens), same(pens));
  });

  test('canvas PNG crops around marks and preserves the paper grid', () async {
    final bytes = await renderPageImage(
      size: const Size(32768, 32768),
      paper: PagePaper.grid,
      marks: [
        InkPath(id: 1, rgb: 0x3364c2, opacity: 1)
          ..add(const Offset(16400, 16400), 5),
      ],
      infiniteCanvas: true,
      jpeg: false,
    );
    final image = await decodeImageFromList(bytes);
    addTearDown(image.dispose);
    expect((image.width, image.height), (192, 192));
    final data = (await image.toByteData())!;
    int pixel(int x, int y) => data.getUint32((y * image.width + x) * 4);
    expect(pixel(96, 96), 0x3364c2ff);
    expect(pixel(64, 40), isNot(pixel(40, 40)));
  });

  test('PNG composites transformed photos under later ink', () async {
    final photo = await renderPageImage(
      size: const Size(16, 16),
      paper: PagePaper.blank,
      marks: [
        InkPath(id: 1, rgb: 0x006677, opacity: 1)..add(const Offset(8, 8), 16),
      ],
      infiniteCanvas: false,
      jpeg: false,
    );
    final bytes = await renderPageImage(
      size: const Size(64, 64),
      paper: PagePaper.blank,
      marks: [
        InkPath(
          id: 1,
          rgb: 0,
          opacity: 1,
          media: RenderedMedia(
            x: 0,
            y: 0,
            width: 16,
            height: 16,
            png: photo,
            transform: const SelectionTransform(a: 1, b: 0, tx: 24, ty: 24),
          ),
        ),
        InkPath(id: 2, rgb: 0xdd5500, opacity: 1)..add(const Offset(32, 32), 3),
        InkPath(id: 3, brush: InkBrush.highlighter, rgb: 0xffff00, opacity: .45)
          ..add(const Offset(32, 32), 6),
      ],
      infiniteCanvas: false,
      jpeg: false,
    );
    final image = await decodeImageFromList(bytes);
    addTearDown(image.dispose);
    final data = (await image.toByteData())!;
    int pixel(int x, int y) => data.getUint32((y * image.width + x) * 4);
    expect(pixel(6, 6), 0xfffefaff);
    expect(pixel(52, 52), 0x006677ff);
    expect(pixel(64, 64), 0xdd5500ff);
    expect(pixel(73, 64), isNot(0x006677ff));
  });
}
