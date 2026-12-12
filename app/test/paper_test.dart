import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/rendering/paper.dart';

void main() {
  test('paper samples stay page-aligned across viewport offsets', () async {
    for (final paper in PagePaper.values) {
      for (final offset in [0, 7]) {
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder)
          ..translate(-offset.toDouble(), -offset.toDouble());
        paintPaper(
          canvas,
          Rect.fromLTWH(offset.toDouble(), offset.toDouble(), 48, 48),
          paper,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(48, 48);
        final bytes = (await image.toByteData())!;
        image.dispose();
        picture.dispose();
        bool mark(int x, int y) =>
            bytes.getUint32(4 * ((y - offset) * 48 + x - offset)) != 0xfffefaff;
        expect(
          mark(16, 16),
          paper == PagePaper.dots || paper == PagePaper.denseGrid,
        );
        expect(mark(16, 24), paper == PagePaper.denseGrid);
        expect(
          mark(32, 24),
          paper == PagePaper.grid || paper == PagePaper.denseGrid,
        );
        expect(
          mark(24, 32),
          paper != PagePaper.blank && paper != PagePaper.dots,
        );
      }
    }
  });
}
