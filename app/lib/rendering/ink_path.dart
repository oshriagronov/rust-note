import 'dart:math' as math;

import 'dart:typed_data';
import 'dart:ui';

import '../bridge/generated/api.dart';

class InkPath {
  InkPath({
    this.brush = InkBrush.pen,
    required int rgb,
    required double opacity,
    this.id,
    this.media,
  }) : paint = (Paint()
         ..color = Color(0xff000000 | rgb).withValues(alpha: opacity));

  factory InkPath.committed(RenderedStroke stroke) {
    final ink = InkPath(
      brush: stroke.brush,
      rgb: stroke.rgb,
      opacity: stroke.opacity,
      id: stroke.id,
      media: stroke.media,
    );
    if (stroke.media?.outline case final commands?) {
      for (var i = 0; i < commands.length;) {
        final opcode = commands[i++].toInt();
        double next() => commands[i++];
        switch (opcode) {
          case 0:
            ink.path.moveTo(next(), next());
          case 1:
            ink.path.lineTo(next(), next());
          case 2:
            ink.path.quadraticBezierTo(next(), next(), next(), next());
          case 3:
            ink.path.cubicTo(next(), next(), next(), next(), next(), next());
          case 4:
            ink.path.close();
        }
      }
    }
    for (final point in stroke.points) {
      if (point.breakBefore) ink.startSegment();
      ink.add(Offset(point.x, point.y), point.radius);
    }
    return ink;
  }

  final InkBrush brush;
  final int? id;
  final RenderedMedia? media;
  Uint8List? get png => media?.png;

  Rect get bounds {
    final item = media;
    if (item == null) {
      return _grain == null
          ? path.getBounds()
          : path.getBounds().expandToInclude(_grain!.getBounds());
    }
    return boundsOf(
      rectCorners(item.localBounds).map(item.transform.apply).toList(),
    );
  }

  bool containsMedia(Offset pagePosition) {
    final item = media;
    return item != null &&
        item.localBounds.contains(item.transform.inverseApply(pagePosition));
  }

  void draw(Canvas canvas, Map<int, Image> images) {
    final item = media;
    if (item == null) {
      canvas.drawPath(path, paint);
      if (_grain case final grain?) canvas.drawPath(grain, paint);
      return;
    }
    canvas.save();
    item.transform.applyTo(canvas);
    canvas.translate(item.x, item.y);
    if (item.png != null) {
      if (images[id] case final image?) {
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromLTWH(0, 0, item.width, item.height),
          Paint()..filterQuality = FilterQuality.medium,
        );
      }
    } else {
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  final Path path = Path();
  final Paint paint;
  Offset? _previous;
  double _previousRadius = 0;

  void startSegment() => _previous = null;

  Path? _grain;
  int _seed = 17;
  int _particles = 0;
  double _fullRadius = 0;

  // Keep the sequence and density in sync with the vector PDF renderer.
  double _random() {
    _seed = (_seed * 1664525 + 1013904223) & 0xffffffff;
    return _seed / 4294967296;
  }

  void _graphite(Offset point, double radius) {
    final start = _previous ?? point;
    final delta = point - start;
    final count =
        (_previous == null ? 5 * radius * radius : delta.distance * radius * 4)
            .ceil();
    final grain = _grain ??= Path();
    for (var i = 0; i < count && _particles < 24000; i++, _particles++) {
      final t = _random();
      final r = _previous == null
          ? radius
          : _fullRadius + (radius - _fullRadius) * t;
      final angle = _random() * 2 * math.pi;
      final center =
          start + delta * t + Offset.fromDirection(angle, r * _random());
      final side = r * (.09 + .21 * _random());
      grain.addRect(Rect.fromCenter(center: center, width: side, height: side));
    }
  }

  void add(Offset point, double radius) {
    if (brush == InkBrush.pencil) {
      _graphite(point, radius);
      _fullRadius = radius;
      radius *= .65;
    } else if (brush == InkBrush.fountain) {
      // Sweep the long edge of a slanted nib. Keep winding clockwise.
      const axis = Offset(.8660254, -.5);
      final start = _previous ?? point;
      final delta = point - start;
      final edge = delta.dx * axis.dy - delta.dy * axis.dx < 0 ? -axis : axis;
      final a = edge * (_previous == null ? radius : _fullRadius);
      final b = edge * radius;
      path.addPolygon([start - a, point - b, point + b, start + a], true);
      path.addPolygon(
        [
          point - b,
          point + Offset(.09, .156) * radius,
          point + b,
          point - Offset(.09, .156) * radius,
        ].reversed.toList(),
        true,
      );
      _fullRadius = radius;
      radius *= .18;
    }
    final previous = _previous;
    if (previous != null) {
      final delta = point - previous;
      final distance = delta.distance;
      if (distance > 0) {
        final normal = Offset(-delta.dy, delta.dx) / distance;
        path.addPolygon([
          previous - normal * _previousRadius,
          point - normal * radius,
          point + normal * radius,
          previous + normal * _previousRadius,
        ], true);
      }
    }
    if (previous != point || _previousRadius != radius) {
      path.addOval(Rect.fromCircle(center: point, radius: radius));
    }
    _previous = point;
    _previousRadius = radius;
  }
}

extension on RenderedMedia {
  Rect get localBounds => Rect.fromLTWH(x, y, width, height);
}

const identityTransform = SelectionTransform(a: 1, b: 0, tx: 0, ty: 0);

extension SelectionGeometry on SelectionTransform {
  Offset apply(Offset p) =>
      Offset(a * p.dx - b * p.dy + tx, b * p.dx + a * p.dy + ty);

  Offset inverseApply(Offset p) {
    final x = p.dx - tx;
    final y = p.dy - ty;
    final squaredScale = a * a + b * b;
    return Offset(
      (a * x + b * y) / squaredScale,
      (a * y - b * x) / squaredScale,
    );
  }

  void applyTo(Canvas canvas) {
    canvas.translate(tx, ty);
    canvas.rotate(math.atan2(b, a));
    canvas.scale(math.sqrt(a * a + b * b));
  }
}

List<Offset> rectCorners(Rect rect) => [
  rect.topLeft,
  rect.topRight,
  rect.bottomRight,
  rect.bottomLeft,
];

Rect boundsOf(List<Offset> corners) => corners
    .map((p) => Rect.fromPoints(p, p))
    .reduce((a, b) => a.expandToInclude(b));
