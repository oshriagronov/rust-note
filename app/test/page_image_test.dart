import 'dart:ui';

import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/rendering/ink_path.dart';
import 'package:rust_note/rendering/page_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
  });
}
