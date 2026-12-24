import 'dart:ui';

import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/rendering/ink_path.dart';
import 'package:rust_note/rendering/page_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
