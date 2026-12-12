import 'dart:math' as math;
import 'dart:ui';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'stroke_capture.dart';

// Recognition is a preview decision. Rust validates and renders the resulting
// element just like every other shape in the notebook.
ShapeInput? recognizeShape(StrokeInput ink, double scale) {
  // Ignore tip jitter in the fit so a stationary hold cannot inflate the
  // measured perimeter. The original samples stay intact for freehand ink.
  final points = <Offset>[];
  double length = 0, pressureIntegral = 0, previousPressure = 0;
  for (final sample in ink.samples) {
    final point = Offset(sample.x, sample.y);
    if (points.isNotEmpty) {
      final distance = (point - points.last).distance;
      if (distance * scale <= 3) continue;
      // Weight by distance so extra events during a pause cannot thicken
      // the outline. Pressure varies linearly between the two sample radii.
      pressureIntegral += distance * (previousPressure + sample.pressure) / 2;
      length += distance;
    }
    previousPressure = sample.pressure;
    points.add(point);
  }
  if (points.length < 2) return null;
  final bounds = boundsOf(points);
  final short = bounds.shortestSide;
  final first = points.first;
  final chord = points.last - first;
  final span = chord.distance;
  ShapeInput shape(ShapeKind kind, Offset a, Offset b, [Offset? c]) =>
      ShapeInput(
        kind: kind,
        start: EraserPoint(x: a.dx, y: a.dy),
        end: EraserPoint(x: b.dx, y: b.dy),
        third: c == null ? null : EraserPoint(x: c.dx, y: c.dy),
        width: paintedWidth(ink.width, ink.line, pressureIntegral / length),
        highlighter: ink.highlighter,
        opacity: ink.opacity,
        rgb: ink.rgb,
      );
  if (span * scale >= 32 && length <= span * 1.18) {
    for (final point in points) {
      final d = point - first;
      if ((d.dx * chord.dy - d.dy * chord.dx).abs() > span * span * .07) {
        return null;
      }
    }
    return shape(ShapeKind.line, first, points.last);
  }
  if (ink.highlighter) return null;
  if (short * scale < 28 || span > short * .32 || points.length < 4) {
    return null;
  }

  // Find three extreme vertices regardless of drawing direction or where
  // the stroke began. Compare the enclosed area to reject retraced outlines.
  final center = bounds.center;
  var twiceArea = 0.0;
  for (var i = 0; i < points.length; i++) {
    twiceArea += _cross(
      points[i] - center,
      points[(i + 1) % points.length] - center,
    );
  }
  final lap = length + span;
  final triangle = _triangle(points, center, twiceArea.abs(), lap);
  if (triangle != null) {
    final (p, q, r) = triangle;
    return shape(ShapeKind.triangle, p, q, r);
  }
  if (points.length < 5 ||
      twiceArea.abs() < bounds.width * bounds.height * 1.2) {
    return null;
  }

  // Sample along edges too, so a sparse diamond cannot pass as an ellipse.
  final a = bounds.width / 2, b = bounds.height / 2;
  var rectangle = true, ellipse = true;
  for (var i = 1; i <= points.length; i++) {
    final p = points[i - 1], q = points[i % points.length];
    final steps = math.max(1, ((q - p).distance / short * 10).ceil());
    for (var j = 0; j < steps; j++) {
      final d = Offset.lerp(p, q, j / steps)! - center;
      final x = d.dx.abs(), y = d.dy.abs();
      if (math.min(a - x, b - y) > short * .11) rectangle = false;
      if ((math.sqrt(x * x / (a * a) + y * y / (b * b)) - 1).abs() > .19) {
        ellipse = false;
      }
      if (!rectangle && !ellipse) return null;
    }
  }
  // Require one lap, rejecting retraced loops and partial outlines.
  final perimeter = rectangle
      ? 4 * (a + b)
      : math.pi * (3 * (a + b) - math.sqrt((3 * a + b) * (a + 3 * b)));
  if (lap < perimeter * .82 || lap > perimeter * 1.25) {
    return null;
  }
  // Fit equal sides inside the original bounds, including at page edges.
  final equalSides = bounds.longestSide <= short * (rectangle ? 1.16 : 1.20);
  final fitted = equalSides
      ? Rect.fromCircle(center: center, radius: short / 2)
      : bounds;
  return shape(
    rectangle ? ShapeKind.rectangle : ShapeKind.ellipse,
    fitted.topLeft,
    fitted.bottomRight,
  );
}

double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

(Offset, Offset, Offset)? _triangle(
  List<Offset> points,
  Offset center,
  double twiceArea,
  double lap,
) {
  Offset extreme(double Function(Offset) score) =>
      points.reduce((p, q) => score(p) > score(q) ? p : q);
  final a = extreme((p) => (p - center).distanceSquared);
  final b = extreme((p) => (p - a).distanceSquared);
  final c = extreme((p) => _cross(b - a, p - a).abs());
  final area = _cross(b - a, c - a).abs();
  final altitude = area / (b - a).distance;
  final perimeter = (b - a).distance + (c - b).distance + (a - c).distance;
  if (altitude < (b - a).distance * .15 ||
      (twiceArea - area).abs() > area * .22 ||
      (lap - perimeter).abs() > perimeter * .20) {
    return null;
  }
  double distance(Offset p, Offset u, Offset v) =>
      _cross(v - u, p - u).abs() / (v - u).distance;
  for (final p in points) {
    if (math.min(
          distance(p, a, b),
          math.min(distance(p, b, c), distance(p, c, a)),
        ) >
        altitude * .12) {
      return null;
    }
  }
  return (a, b, c);
}

InkPath shapePreview(ShapeInput shape) {
  final ink = InkPath(rgb: shape.rgb, opacity: shape.opacity);
  ink.paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = shape.width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  final start = Offset(shape.start.x, shape.start.y);
  final end = Offset(shape.end.x, shape.end.y);
  switch (shape.kind) {
    case ShapeKind.line:
      ink.path
        ..moveTo(start.dx, start.dy)
        ..lineTo(end.dx, end.dy);
    case ShapeKind.triangle:
      final third = shape.third!;
      ink.path
        ..moveTo(start.dx, start.dy)
        ..lineTo(end.dx, end.dy)
        ..lineTo(third.x, third.y)
        ..close();
    case ShapeKind.rectangle:
      ink.path.addRect(Rect.fromPoints(start, end));
    case ShapeKind.ellipse:
      ink.path.addOval(Rect.fromPoints(start, end));
  }
  return ink;
}
