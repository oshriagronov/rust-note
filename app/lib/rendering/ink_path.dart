import 'dart:ui';

import '../bridge/generated/api.dart';

class InkPath {
  InkPath({required int rgb, required double opacity, this.id})
    : paint = (Paint()
        ..color = Color(0xff000000 | rgb).withValues(alpha: opacity));

  factory InkPath.committed(RenderedStroke stroke) {
    final ink = InkPath(
      rgb: stroke.rgb,
      opacity: stroke.opacity,
      id: stroke.id,
    );
    for (final point in stroke.points) {
      if (point.breakBefore) ink.startSegment();
      ink.add(Offset(point.x, point.y), point.radius);
    }
    return ink;
  }

  final int? id;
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
