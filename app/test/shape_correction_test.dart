import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/shape_correction.dart';
import 'package:rust_note/features/editor/shape_controls.dart';

ShapeFit? recognize(
  List<Offset> path, {
  StrokeLine style = StrokeLine.fixed,
  double width = 4,
  bool highlighter = false,
  bool lines = true,
  bool shapes = true,
  bool? squareRoots,
}) {
  final fit = recognizeShape(
    StrokeInput(
      width: width,
      rgb: 0,
      opacity: 1,
      brush: highlighter ? InkBrush.highlighter : InkBrush.pen,
      line: style,
      samples: [
        for (final p in path)
          PointerSample(x: p.dx, y: p.dy, pressure: 1, timeMs: 0),
      ],
    ),
    1,
    lines: lines,
    shapes: shapes,
    squareRoots: squareRoots,
  );
  return fit;
}

ShapeInput? fit(
  List<Offset> path, {
  bool highlighter = false,
  bool lines = true,
  bool shapes = true,
}) {
  final result = recognize(
    path,
    highlighter: highlighter,
    lines: lines,
    shapes: shapes,
  );
  return result == null ? null : (result as GeometryFit).shape;
}

ShapeControls controls(List<Offset> vertices, {bool corrected = false}) {
  final samples = <RenderPoint>[];
  for (final (i, p) in vertices.indexed) {
    final sample = RenderPoint(
      x: p.dx,
      y: p.dy,
      radius: 2,
      breakBefore: i == 0,
    );
    samples.add(sample);
    if (corrected && i > 0 && i < vertices.length - 1) {
      samples.addAll([sample, sample]);
    }
  }
  return ShapeControls(EditableOutline(points: samples));
}

void main() {
  test('line tolerances include both boundaries in every direction', () {
    const start = Offset(300, 300);
    for (var angle = 0; angle < 360; angle += 45) {
      final limit = angle % 90 == 0 ? 7 : 5;
      for (final side in [-1, 1]) {
        for (final difference in [-0.01, 0.0, 0.01]) {
          final radians = (angle + side * (limit + difference)) * math.pi / 180;
          final tip = start + Offset.fromDirection(radians, 120);
          final (a, b) = snapLine(
            start,
            tip,
            PagePaper.blank,
            const Size.square(600),
            1,
          );
          expect(a, start);
          if (difference > 0) {
            expect(b, tip);
          } else {
            final unit = Offset.fromDirection(angle * math.pi / 180);
            expect(
              ((b - a) / (b - a).distance - unit).distance,
              lessThan(1e-9),
            );
          }
        }
      }
    }
  });

  test('guides match paper spacing, zoom, direction and page edges', () {
    (Offset, Offset) fit(
      PagePaper paper, {
      double scale = 1,
      bool vertical = false,
    }) => snapLine(
      const Offset(34, 50),
      vertical ? const Offset(32, 145) : const Offset(142, 46),
      paper,
      const Size(180, 160),
      scale,
    );
    expect(fit(PagePaper.denseGrid), (
      const Offset(34, 48),
      const Offset(142, 48),
    ));
    expect(fit(PagePaper.grid).$1.dy, 50);
    expect(fit(PagePaper.grid, vertical: true).$1.dx, 32);
    expect(fit(PagePaper.lined, vertical: true).$1.dx, 34);
    expect(fit(PagePaper.denseGrid, scale: 3).$1.dy, 50);
    expect(fit(PagePaper.dots).$1.dy, 50);
    expect(
      snapLine(
        const Offset(140, 67),
        const Offset(10, 65),
        PagePaper.lined,
        const Size(160, 180),
        1,
      ),
      (const Offset(140, 64), const Offset(10, 64)),
    );
    expect(
      snapLine(
        const Offset(10, 10),
        const Offset(100, 110),
        PagePaper.grid,
        const Size(100, 120),
        1,
      ).$2,
      const Offset(100, 100),
    );
  });

  test('intermediate samples on a short straight stroke leave its middle free to move', () {
    final shape = controls([
      const Offset(10, 10),
      const Offset(30, 16),
      const Offset(55, 25),
    ]);
    expect(shape.locations, [const Offset(10, 10), const Offset(55, 25)]);
    final edited = shape.drag(1, const Offset(15, 5), const Size(120, 120));
    expect(edited.first, shape.points.first);
    expect(edited[1].dx, greaterThan(30));
    expect(edited.last, const Offset(70, 30));
  });
  const page = Size(700, 700);
  for (final corrected in [false, true]) {
    test(
      'line, triangle, square, rotated rectangle, circle and oval controls (anchored $corrected)',
      () {
        const a = Offset(100, 100),
            b = Offset(200, 100),
            c = Offset(200, 200),
            d = Offset(100, 200);
        const delta = Offset(-20, -10);
        for (final path in [
          [a, b],
          [a, b, c, a],
          [a, b, c, d, a],
          [
            a,
            const Offset(180, 140),
            const Offset(160, 180),
            const Offset(80, 140),
            a,
          ],
        ]) {
          final shape = controls(path, corrected: corrected);
          final edited = shape.drag(0, delta, page);
          final corners = [for (final i in shape.indices) edited[i]];
          expect(corners.first, a + delta);
          expect(
            corners[2.clamp(0, path.length - 1)],
            path[2.clamp(0, path.length - 1)],
          );
          if (path.length > 2) expect(corners.last, corners.first);
          if (path.length == 5) {
            final x = corners[1] - corners.first,
                y = corners[3] - corners.first;
            expect(x.dx * y.dx + x.dy * y.dy, closeTo(0, .0001));
            expect(
              (corners.first + x + y - corners[2]).distance,
              lessThan(.0001),
            );
          }
        }
        for (final ry in [30, 50]) {
          final shape = controls([
            for (var i = 0; i <= 32; i++)
              Offset(
                200 + 50 * math.cos(i * math.pi / 16),
                200 + ry * math.sin(i * math.pi / 16),
              ),
          ], corrected: corrected);
          expect(shape.locations, hasLength(4));
          final result = shape.drag(0, const Offset(20, 15), page);
          expect(result.first, const Offset(270, 200));
          expect(result[shape.indices[16]], const Offset(150, 200));
          expect(result[shape.indices[8]].dy, 200 + ry);
          expect(controls(result).locations, hasLength(4));
        }
      },
    );
  }
  test(
    'custom strokes bend locally and reject collapsed or out-of-page edits',
    () {
      final shape = controls([
        for (var i = 0; i <= 40; i++)
          Offset(100 + i * 5, 100 + math.sin(i * math.pi / 20) * 50),
      ]);
      final result = shape.drag(1, const Offset(30, 10), page);
      expect(result.first, shape.points.first);
      expect(result.last, shape.points.last);
      expect(
        result[shape.handles[1]],
        shape.locations[1] + const Offset(30, 10),
      );
      expect(shape.drag(0, const Offset(-300, 0), page), same(shape.points));
      final line = controls([const Offset(20, 20), const Offset(40, 20)]);
      expect(line.drag(1, const Offset(-20, 0), page), same(line.points));
    },
  );

  const root = [
    Offset(0, 28),
    Offset(8, 22),
    Offset(15, 39),
    Offset(20, 60),
    Offset(31, 32),
    Offset(40, 0),
    Offset(80, 3),
    Offset(118, 0),
  ];
  test('radicals level the bar and keep proportions in both directions', () {
    for (final size in [.5, 1.0, 3.0]) {
      for (final angle in [0.0, .37, -1.2, math.pi]) {
        final axis = Offset.fromDirection(angle, size);
        Offset map(Offset p) =>
            const Offset(300, 350) +
            axis * p.dx +
            Offset(-axis.dy, axis.dx) * p.dy;
        for (final style in [
          StrokeLine.fixed,
          StrokeLine.dotted,
          StrokeLine.dashed,
        ]) {
          for (final reverse in [true, false]) {
            final path = (reverse ? root.reversed : root).map(map).toList();
            final result =
                recognize(path, style: style, lines: false) as OutlineFit;
            final points = reverse
                ? result.points.reversed.toList()
                : result.points;
            expect(points, hasLength(4));
            expect(points[2], map(root[5]));
            expect(points[3].dy, points[2].dy);
            final direction = axis.dx < 0 ? -1.0 : 1.0;
            for (final (index, corner) in [1, 3, 5, 7].indexed) {
              final expected =
                  points[2] + (root[corner] - root[5]) * (size * direction);
              expect((points[index] - expected).distance, lessThan(1e-8));
            }
          }
        }
      }
    }
    expect((recognize(root.sublist(1)) as OutlineFit).points, hasLength(4));
    expect(recognize(root, shapes: false), isNull);
    expect(recognize(root, squareRoots: false), isNull);
    expect(
      recognize(root, lines: false, shapes: false, squareRoots: true),
      isA<OutlineFit>(),
    );
  });

  test('upright radicals with a shallow entry dip level on hold', () {
    const recorded = [
      Offset(0, 54),
      Offset(15, 57),
      Offset(24, 60),
      Offset(30, 69),
      Offset(29, 34),
      Offset(30, 2),
      Offset(64, 3),
      Offset(120, 0),
    ];
    final dense = [
      for (var i = 1; i < recorded.length; i++)
        for (var j = 0; j < 40; j++)
          Offset.lerp(recorded[i - 1], recorded[i], j / 40)!,
      recorded.last,
    ];
    for (final path in [recorded, dense, recorded.reversed.toList()]) {
      final fit = recognize(path) as OutlineFit;
      final points = path.first == recorded.first
          ? fit.points
          : fit.points.reversed.toList();
      expect(points[0].dx, greaterThan(15));
      expect(points[2].dy, points[3].dy);
    }
    for (final (height, run, bar) in [
      (18.0, 6.0, 24.0),
      (60.0, 20.0, 22.0),
      (60.0, 3.0, 78.0),
    ]) {
      expect(
        recognize([
          Offset(-height * .2, -height * .6),
          Offset.zero,
          Offset(run, -height),
          Offset(run + bar, -height),
        ]),
        isA<OutlineFit>(),
      );
    }
  });

  test('checks, small writing, zigzags and curved bars stay freehand', () {
    for (final path in [
      root.take(6).toList(),
      // A flat foot without a dip is a step, not a radical.
      [
        const Offset(-30, 0),
        Offset.zero,
        const Offset(0, -60),
        const Offset(90, -60),
      ],
      root.map((p) => p * .2).toList(),
      [const Offset(0, 0), ...root.skip(2)],
      [...root.take(6), const Offset(80, 25), root.last],
      [...root.take(6), const Offset(42, 55)],
    ]) {
      expect(recognize(path), isNull, reason: path.toString());
    }
  });

  const heart = [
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
  ];
  const star = [
    Offset(0, -52),
    Offset(13, -16),
    Offset(50, -15),
    Offset(21, 6),
    Offset(30, 42),
    Offset(1, 21),
    Offset(-29, 41),
    Offset(-20, 7),
    Offset(-47, -16),
    Offset(-13, -17),
    Offset(0, -52),
  ];
  const crossing = [
    Offset(0, -50),
    Offset(30, 42),
    Offset(-48, -16),
    Offset(46, -14),
    Offset(-30, 39),
    Offset(0, -50),
  ];
  const arrow = [
    Offset(-70, 0),
    Offset(-6, 3),
    Offset(50, 0),
    Offset(21, -19),
    Offset(49, 2),
    Offset(19, 16),
  ];
  for (final (name, path, count) in [
    ('arrow', arrow, 5),
    ('heart', heart, 65),
    ('star', star, 11),
    ('crossing star', crossing, 6),
  ]) {
    test('$name deforms locally and keeps connected vertices', () {
      final fit = recognize([
        for (final p in path) p + const Offset(200, 200),
      ]) as OutlineFit;
      final shape = controls(fit.points, corrected: true);
      expect(
        shape.locations.length,
        name == 'arrow'
            ? 4
            : name == 'heart'
            ? greaterThan(3)
            : count - 1,
      );
      const delta = Offset(12, 15);
      final edited = shape.drag(1, delta, page);
      expect(
        edited[shape.indices[shape.handles[1]]],
        shape.locations[1] + delta,
      );
      expect(edited.first, shape.points.first);
      if (name == 'arrow') {
        expect(edited[shape.indices[3]], edited[shape.indices[1]]);
        expect(edited.last, shape.points.last);
      } else {
        expect((edited.first - edited.last).distance, lessThan(.00001));
      }
    });
    test(
      'rough $name preserves orientation and handles either drawing direction',
      () {
        for (final scale in [.6, 1.7]) {
          for (final rotation in [0.0, .7, 2.8, 4.6]) {
            Offset map(Offset p) =>
                const Offset(200, 200) +
                Offset.fromDirection(
                  p.direction + rotation,
                  p.distance * scale,
                );
            final trace = path.map(map).toList();
            for (final input in [
              trace,
              trace.reversed.toList(),
              if (name != 'arrow') [...trace.skip(2), ...trace.skip(1).take(2)],
            ]) {
              final result = recognize(input, lines: false);
              expect(
                result,
                isA<OutlineFit>(),
                reason: '$name $rotation $scale',
              );
              final outline = (result as OutlineFit).points;
              expect(outline, hasLength(count));
              if (name == 'arrow') {
                expect(outline.first, trace.first);
                expect((outline[1] - trace[2]).distance, lessThan(4));
                expect(outline[1], outline[3]);
              } else {
                expect((outline.first - outline.last).distance, lessThan(.001));
                final tip = name == 'heart' ? trace[6] : trace.first;
                expect(
                  outline.any((p) => (p - tip).distance < 12 * scale),
                  isTrue,
                );
              }
            }
          }
        }
        expect(recognize(path, shapes: false), isNull);
        expect(recognize(path.map((p) => p * .12).toList()), isNull);
      },
    );
  }
  test('each patterned arrow retraces the first wing in phase', () {
    for (final style in [StrokeLine.dotted, StrokeLine.dashed]) {
      final points = (recognize(arrow, style: style) as OutlineFit).points;
      final turn =
          (points[0] - points[1]).distance + (points[1] - points[2]).distance;
      final dotted = style == StrokeLine.dotted;
      final phases = (turn - (dotted ? 0 : 5)) / (dotted ? 4.4 : 8.6);
      expect(phases, closeTo(phases.round(), .001));
    }
  });
  test('a plain oval and a pentagon are not new symbols', () {
    for (final n in [5, 40]) {
      final ring = [
        for (int i = 0; i <= n; i++)
          Offset.fromDirection(i * math.pi * 2 / n, 60),
      ];
      expect(recognize(ring), isNot(isA<OutlineFit>()));
    }
  });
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
