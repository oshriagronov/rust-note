import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/shape_correction.dart';

ShapeInput? fit(
  List<Offset> path, {
  bool highlighter = false,
  bool lines = true,
  bool shapes = true,
}) => recognizeShape(
  StrokeInput(
    width: 4,
    rgb: 0,
    opacity: 1,
    brush: highlighter ? InkBrush.highlighter : InkBrush.pen,
    line: StrokeLine.fixed,
    samples: [
      for (final p in path)
        PointerSample(x: p.dx, y: p.dy, pressure: 1, timeMs: 0),
    ],
  ),
  1,
  lines: lines,
  shapes: shapes,
);

void main() {
  const line = [Offset(0, 15), Offset(30, 20), Offset(60, 2), Offset(110, 15)];
  const rectangle = [
    Offset(10, 10),
    Offset(80, 24),
    Offset(180, 8),
    Offset(168, 106),
    Offset(90, 98),
    Offset(0, 100),
    Offset(6, 50),
  ];
  const square = [
    Offset(5, 0),
    Offset(110, 9),
    Offset(100, 110),
    Offset(0, 98),
    Offset(10, 0),
    Offset(51, 4),
  ];
  const triangle = [
    Offset(0, 100),
    Offset(39, 65),
    Offset(55, 2),
    Offset(100, 53),
    Offset(114, 107),
    Offset(50, 100),
  ];
  final loop = [
    for (var i = 0; i <= 27; i++)
      Offset(
        75 + 62 * math.cos(i * math.pi / 16),
        75 + (i == 8 ? 40 : 56) * math.sin(i * math.pi / 16),
      ),
  ];
  for (final (name, path, kind) in [
    ('wavy line', line, ShapeKind.line),
    ('open rectangle with a bowed edge', rectangle, ShapeKind.rectangle),
    ('overshot square', square, ShapeKind.rectangle),
    ('unfinished triangle', triangle, ShapeKind.triangle),
    ('dented circle with a gap', loop, ShapeKind.ellipse),
  ]) {
    test(name, () {
      for (final trace in [path, path.reversed.toList()]) {
        final result = fit(trace);
        expect(result?.kind, kind);
        if (name.contains('square') || name.contains('circle')) {
          expect(
            result!.end.x - result.start.x,
            closeTo(result.end.y - result.start.y, .01),
          );
        }
      }
    });
  }
  test('line and shape detection can be controlled independently', () {
    for (final highlighter in [false, true]) {
      expect(
        fit(line, highlighter: highlighter, shapes: false)?.kind,
        ShapeKind.line,
      );
      expect(
        fit(rectangle, highlighter: highlighter, lines: false)?.kind,
        ShapeKind.rectangle,
      );
      expect(fit(line, highlighter: highlighter, lines: false), isNull);
      expect(fit(rectangle, highlighter: highlighter, shapes: false), isNull);
    }
  });
  test('handwriting, open arcs and retraced loops stay freehand', () {
    for (final path in [
      const [
        Offset(0, 80),
        Offset(22, 0),
        Offset(45, 80),
        Offset(68, 0),
        Offset(90, 80),
      ],
      const [Offset(0, 0), Offset(0, 100), Offset(100, 100)],
      const [
        Offset(0, 0),
        Offset(90, 90),
        Offset(0, 90),
        Offset(90, 0),
        Offset(0, 0),
      ],
      loop.take(18).toList(),
      [...loop, ...loop],
      loop.map((p) => p * .1).toList(),
    ]) {
      expect(fit(path), isNull);
    }
  });
}
