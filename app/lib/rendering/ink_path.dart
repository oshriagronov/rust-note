import 'dart:math' as math;

import 'dart:typed_data';
import 'dart:ui';

import '../bridge/generated/api.dart';

class InkPath {
  InkPath({required int rgb, required double opacity, this.id, this.media})
    : paint = (Paint()
        ..color = Color(0xff000000 | rgb).withValues(alpha: opacity));

  factory InkPath.committed(RenderedStroke stroke) {
    final ink = InkPath(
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

  final int? id;
  final RenderedMedia? media;
  Uint8List? get png => media?.png;

  Rect get bounds {
    final item = media;
    if (item == null) return path.getBounds();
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

  void add(Offset point, double radius) {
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
