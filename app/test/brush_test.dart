import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/stroke_capture.dart';
import 'package:rust_note/rendering/ink_path.dart';

void main() {
  for (final tool in [WritingTool.fountain, WritingTool.pencil]) {
    for (final line in StrokeLine.values) {
      test('${tool.name} captures ${line.name} with custom ink', () {
        final capture = StrokeCapture(
          const PointerDownEvent(kind: PointerDeviceKind.stylus, pressure: .4),
          pagePosition: const Offset(20, 20),
          pageSize: const ui.Size(200, 200),
          maxSamples: 100,
          tool: tool,
          line: line,
          partialEraser: false,
          width: 3.2,
          rgb: 0x3364c2,
        );
        capture.add(
          const PointerMoveEvent(kind: PointerDeviceKind.stylus),
          const Offset(120, 20),
        );
        final input = capture.finish();
        expect(input.brush, tool.brush);
        expect(input.rgb, 0x3364c2);
        expect(input.width, 3.2);
        expect(input.line, line);
        expect(
          capture.preview.path.contains(const Offset(24, 20)),
          line != StrokeLine.dotted,
        );
        expect(
          capture.preview.path.contains(const Offset(31, 20)),
          line != StrokeLine.dashed && line != StrokeLine.dotted,
        );
      });
    }
  }

  test('fountain nib produces broad and hairline diagonals', () {
    InkPath mark(Offset end) =>
        InkPath(brush: InkBrush.fountain, rgb: 0, opacity: 1)
          ..add(Offset.zero, 5)
          ..add(end, 5);
    final fine = mark(const Offset(86.60254, -50));
    final broad = mark(const Offset(50, 86.60254));
    expect(fine.path.contains(const Offset(44.8, -22.4)), isFalse);
    expect(broad.path.contains(const Offset(27.6, 41.8)), isTrue);
  });

  test('graphite produces repeatable grains beyond the soft core', () async {
    Future<List<int>> pixels() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final mark = InkPath(brush: InkBrush.pencil, rgb: 0, opacity: .49)
        ..add(const Offset(12, 12), 8)
        ..add(const Offset(88, 12), 8);
      mark.draw(canvas, {});
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 24);
      final bytes = (await image.toByteData())!;
      image.dispose();
      picture.dispose();
      return [
        for (int x = 15; x < 85; x++) bytes.getUint8((5 * 100 + x) * 4 + 3),
      ];
    }

    final row = await pixels();
    expect(row.toSet().length, greaterThan(4));
    expect(await pixels(), orderedEquals(row));
  });
}
