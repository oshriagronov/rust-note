import 'dart:math' as math;
import 'dart:ui';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import 'stroke_capture.dart';

part 'symbol_fit.dart';

// The existing notebook format has compact records for four solid shapes.
// More complex or patterned outlines travel through the ordinary ink queue.
sealed class ShapeFit {
  const ShapeFit();
}

class GeometryFit extends ShapeFit {
  const GeometryFit(this.shape);
  final ShapeInput shape;
}

class OutlineFit extends ShapeFit {
  const OutlineFit(this.points, this.width);
  final List<Offset> points;
  final double width;
}

// Always measure from the original start so leaving a guide undoes its offset.
(Offset, Offset) snapLine(
  Offset start,
  Offset tip,
  PagePaper paper,
  Size page,
  double scale,
) {
  final delta = tip - start;
  final angle = delta.direction * 180 / math.pi;
  final sector = (angle / 45).round();
  // Include exact boundaries despite floating-point roundoff in atan2.
  if ((angle - sector * 45).abs() > (sector.isEven ? 7 : 5) + 1e-9) {
    return (start, tip);
  }
  if (sector.isOdd) {
    double room(double origin, double change, double limit) =>
        change < 0 ? origin : limit - origin;
    final side = math.min(
      (delta.dx.abs() + delta.dy.abs()) / 2,
      math.min(
        room(start.dx, delta.dx, page.width),
        room(start.dy, delta.dy, page.height),
      ),
    );
    return (start, start + Offset(delta.dx.sign * side, delta.dy.sign * side));
  }
  final horizontal = sector % 4 == 0;
  final grid = paper == PagePaper.grid || paper == PagePaper.denseGrid;
  var axis = horizontal ? start.dy : start.dx;
  if (grid || (horizontal && paper == PagePaper.lined)) {
    final spacing = paperLineSpacing(paper);
    final guide = (axis / spacing).round() * spacing;
    final limit = horizontal ? page.height : page.width;
    if (guide < limit &&
        (guide - axis).abs() <= math.min(5 / scale, spacing / 4)) {
      axis = guide;
    }
  }
  return horizontal
      ? (Offset(start.dx, axis), Offset(tip.dx, axis))
      : (Offset(axis, start.dy), Offset(axis, tip.dy));
}

ShapeFit? recognizeShape(
  StrokeInput ink,
  double scale, {
  bool lines = true,
  bool shapes = true,
  bool? squareRoots,
}) {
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
  final width = paintedWidth(ink.width, ink.line, pressureIntegral / length);
  GeometryFit shape(ShapeKind kind, Offset a, Offset b, [Offset? c]) =>
      GeometryFit(
        ShapeInput(
          kind: kind,
          start: EraserPoint(x: a.dx, y: a.dy),
          end: EraserPoint(x: b.dx, y: b.dy),
          third: c == null ? null : EraserPoint(x: c.dx, y: c.dy),
          width: width,
          brush: ink.brush,
          opacity: ink.opacity,
          rgb: ink.rgb,
        ),
      );
  if (shapes) {
    final arrow = _arrow(points, scale, length, ink.line, width);
    if (arrow != null) return OutlineFit(arrow, width);
  }
  if (squareRoots ?? shapes) {
    final radical = _radical(points, scale, length);
    if (radical != null) return OutlineFit(radical, width);
  }
  if (span * scale >= 28 && length <= span * 1.30) {
    double error = 0;
    for (var i = 1; i < points.length; i++) {
      final p = points[i - 1], q = points[i];
      final u = _cross(chord, p - first) / span;
      final v = _cross(chord, q - first) / span;
      // Integrate squared distance to the line over each segment.
      error += (q - p).distance * (u * u + u * v + v * v) / 3;
    }
    if (error <= length * span * span * .085 * .085) {
      return lines ? shape(ShapeKind.line, first, points.last) : null;
    }
  }
  if (!shapes) return null;
  if (short * scale < 24 || span > short * .62 || points.length < 4) {
    return null;
  }

  if (span <= short * .34 && short * scale >= 32) {
    final symbol = _closedSymbol(points, bounds, length + span);
    if (symbol != null) return OutlineFit(symbol, width);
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
  final triangle = _triangle(points, center, twiceArea.abs(), length, span);
  if (triangle != null) {
    final (p, q, r) = triangle;
    return shape(ShapeKind.triangle, p, q, r);
  }
  if (points.length < 5 ||
      twiceArea.abs() < bounds.width * bounds.height * 1.08) {
    return null;
  }

  // Compare both outlines in a unit box. Weight by distance, so neither
  // a slow corner nor a single misplaced sample decides the entire fit.
  final a = bounds.width / 2, b = bounds.height / 2;
  if (length > 4 * (a + b) * 1.35) return null;
  double boxError = 0, ovalError = 0;
  for (final (p, weight) in _outlineSamples(points, short)) {
    final d = p - center;
    final x = d.dx.abs() / a, y = d.dy.abs() / b;
    final edge = 1 - math.max(x, y);
    final radial = math.sqrt(x * x + y * y) - 1;
    boxError += edge * edge * weight;
    ovalError += radial * radial * weight;
  }
  final rectangle = boxError < ovalError;
  if (math.min(boxError, ovalError) > length * .18 * .18) return null;
  final perimeter = rectangle
      ? 4 * (a + b)
      : math.pi * (3 * (a + b) - math.sqrt((3 * a + b) * (a + 3 * b)));
  if (!_oneLap(length, span, perimeter)) return null;
  // Fit equal sides inside the original bounds, including at page edges.
  final equalSides = bounds.longestSide <= short * (rectangle ? 1.22 : 1.28);
  final fitted = equalSides
      ? Rect.fromCircle(center: center, radius: short / 2)
      : bounds;
  return shape(
    rectangle ? ShapeKind.rectangle : ShapeKind.ellipse,
    fitted.topLeft,
    fitted.bottomRight,
  );
}

// Include the edges between sparse pointer samples. Each midpoint represents
// its share of the segment length, even when the pen speed changes.
Iterable<(Offset, double)> _outlineSamples(
  List<Offset> points,
  double size,
) sync* {
  for (var i = 1; i < points.length; i++) {
    final start = points[i - 1], end = points[i];
    final length = (end - start).distance;
    final steps = (length / size * 12).ceil().clamp(1, 64);
    for (var j = 0; j < steps; j++) {
      yield (Offset.lerp(start, end, (j + .5) / steps)!, length / steps);
    }
  }
}

// A gap can account for missing perimeter, but an overshoot should not
// count twice when the pen travels past the starting point.
bool _oneLap(double length, double gap, double perimeter) =>
    length + gap >= perimeter * .78 && length <= perimeter * 1.35;

double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

(Offset, Offset, Offset)? _triangle(
  List<Offset> points,
  Offset center,
  double twiceArea,
  double length,
  double gap,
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
      (twiceArea - area).abs() > area * .36 ||
      !_oneLap(length, gap, perimeter)) {
    return null;
  }
  double distance(Offset p, Offset u, Offset v) =>
      _cross(v - u, p - u).abs() / (v - u).distance;
  double error = 0;
  for (final (p, weight) in _outlineSamples(points, altitude)) {
    final deviation = math.min(
      distance(p, a, b),
      math.min(distance(p, b, c), distance(p, c, a)),
    );
    error += deviation * deviation * weight;
  }
  if (error > length * altitude * altitude * .11 * .11) return null;
  return (a, b, c);
}

InkPath shapePreview(ShapeInput shape) {
  final ink = InkPath(
    brush: shape.brush,
    rgb: shape.rgb,
    opacity: shape.opacity,
  );
  final start = Offset(shape.start.x, shape.start.y);
  final end = Offset(shape.end.x, shape.end.y);
  if (shape.brush == InkBrush.fountain || shape.brush == InkBrush.pencil) {
    final points = shapeOutline(shape);
    for (final point in points) {
      ink.add(point, shape.width / 2);
    }
    return ink;
  }
  ink.paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = shape.width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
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

List<Offset> shapeOutline(ShapeInput shape) {
  final start = Offset(shape.start.x, shape.start.y);
  final end = Offset(shape.end.x, shape.end.y);
  final rect = Rect.fromPoints(start, end);
  final segments = (math.sqrt(rect.longestSide / 2).floor() * 4).clamp(32, 512);
  return switch (shape.kind) {
    ShapeKind.line => [start, end],
    ShapeKind.triangle => [
      start,
      end,
      Offset(shape.third!.x, shape.third!.y),
      start,
    ],
    ShapeKind.rectangle => [
      start,
      Offset(end.dx, start.dy),
      end,
      Offset(start.dx, end.dy),
      start,
    ],
    ShapeKind.ellipse => [
      for (var i = 0; i <= segments; i++)
        rect.center +
            Offset(
              rect.width * math.cos(2 * math.pi * i / segments) / 2,
              rect.height * math.sin(2 * math.pi * i / segments) / 2,
            ),
    ],
  };
}
