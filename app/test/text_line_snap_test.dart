import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/text_line_snap.dart';
import 'package:rust_note/rendering/ink_path.dart';

void main() {
  testWidgets('smart highlighter finds a glyph band and skips rules and gaps', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final paint = ui.Paint()..color = const ui.Color(0xffffffff);
      canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 300, 160), paint);
      paint.color = const ui.Color(0xff111111);
      for (final start in [25, 170]) {
        for (var i = 0; i < 8; i++) {
          canvas.drawRect(ui.Rect.fromLTWH(start + i * 8.0, 25, 4, 9), paint);
        }
      }
      canvas.drawRect(const ui.Rect.fromLTWH(10, 80, 280, 2), paint);
      final picture = recorder.endRecording();
      final image = await picture.toImage(300, 160);
      picture.dispose();
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      final page = InkPath(
        id: 1,
        rgb: 0,
        opacity: 1,
        media: RenderedMedia(
          x: 0,
          y: 0,
          width: 300,
          height: 160,
          transform: identityTransform,
          png: png.buffer.asUint8List(),
        ),
      );
      final line = await snapDocumentLine(page, const ui.Offset(50, 28));
      expect(line, const ui.Rect.fromLTRB(25, 24, 85, 35));
      expect(await snapDocumentLine(page, const ui.Offset(125, 28)), isNull);
      expect(await snapDocumentLine(page, const ui.Offset(50, 80)), isNull);
    });
  });
}
