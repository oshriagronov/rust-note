import 'dart:math' as math;
import 'dart:ui';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';

// Recognition is a preview decision. Rust validates and renders the resulting
// two-point element just like every other shape in the notebook.
ShapeInput? recognizeShape(StrokeInput ink, double scale) {
  final points = [for (final p in ink.samples) Offset(p.x, p.y)];
  if (points.length < 3) return null;
  final bounds = boundsOf(points);
  final short = bounds.shortestSide;
  final first = points.first;
  final chord = points.last - first;
  final span = chord.distance;
  double length = 0;
  for (var i = 1; i < points.length; i++) {
    length += (points[i] - points[i - 1]).distance;
  }
  ShapeInput shape(ShapeKind kind, Offset a, Offset b) => ShapeInput(
    kind: kind,
    start: EraserPoint(x: a.dx, y: a.dy),
    end: EraserPoint(x: b.dx, y: b.dy),
    width: ink.width,
    rgb: ink.rgb,
  );
  if (span * scale >= 44 && length <= span * 1.10) {
    for (final point in points) {
      final d = point - first;
      if ((d.dx * chord.dy - d.dy * chord.dx).abs() > span * span * .045) {
        return null;
      }
    }
    return shape(ShapeKind.line, first, points.last);
  }
  if (short * scale < 28 || span > short * .24 || points.length < 5) {
    return null;
  }

  // Sample along edges too, so a sparse diamond cannot pass as an ellipse.
  final center = bounds.center;
  final a = bounds.width / 2, b = bounds.height / 2;
  var rectangle = true, ellipse = true;
  for (var i = 1; i <= points.length; i++) {
    final p = points[i - 1], q = points[i % points.length];
    final steps = math.max(1, ((q - p).distance / short * 10).ceil());
    for (var j = 0; j < steps; j++) {
      final d = Offset.lerp(p, q, j / steps)! - center;
      final x = d.dx.abs(), y = d.dy.abs();
      if (math.min(a - x, b - y) > short * .08) rectangle = false;
      if ((math.sqrt(x * x / (a * a) + y * y / (b * b)) - 1).abs() > .16) {
        ellipse = false;
      }
      if (!rectangle && !ellipse) return null;
    }
  }
  // Require one lap, rejecting retraced loops and partial outlines.
  final perimeter = rectangle
      ? 4 * (a + b)
      : math.pi * (3 * (a + b) - math.sqrt((3 * a + b) * (a + 3 * b)));
  if (length + span < perimeter * .87 || length + span > perimeter * 1.18) {
    return null;
  }
  if (rectangle) {
    return shape(ShapeKind.rectangle, bounds.topLeft, bounds.bottomRight);
  }
  // Inscribe near-round loops to keep the fitted circle on the page.
  final oval = bounds.longestSide <= short * 1.20
      ? Rect.fromCircle(center: center, radius: short / 2)
      : bounds;
  return shape(ShapeKind.ellipse, oval.topLeft, oval.bottomRight);
}

InkPath shapePreview(ShapeInput shape) {
  final ink = InkPath(rgb: shape.rgb, opacity: 1);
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
    case ShapeKind.rectangle:
      ink.path.addRect(Rect.fromPoints(start, end));
    case ShapeKind.ellipse:
      ink.path.addOval(Rect.fromPoints(start, end));
  }
  return ink;
}
