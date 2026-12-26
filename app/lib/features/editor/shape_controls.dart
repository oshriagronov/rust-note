import 'dart:math' as math;
import 'dart:ui';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'stroke_capture.dart';

/// Keep the mapping to the stored samples, including the two smoothing
/// neighbours on either side of each corrected corner.
class ShapeControls {
  ShapeControls(this.outline) {
    final samples = outline.points;
    final anchored =
        samples.length >= 5 &&
        (samples.length - 2) % 3 == 0 &&
        [for (var i = 1; i < samples.length - 1; i += 3) i].every(
          (i) => points[i] == points[i + 1] && points[i + 1] == points[i + 2],
        );
    indices = anchored
        ? [
            0,
            for (var i = 2; i < samples.length - 1; i += 3) i,
            samples.length - 1,
          ]
        : List.generate(samples.length, (i) => i);
    vertices = [for (final i in indices) points[i]];
    closed = (vertices.first - vertices.last).distance < .00001;
    final count = vertices.length - (closed ? 1 : 0);
    if (closed && count == 4 && _rectangular) {
      _kind = _Geometry.rectangle;
      handles = [0, 1, 2, 3];
    } else if (closed && count >= 32 && count % 4 == 0 && _elliptical) {
      _kind = _Geometry.ellipse;
      handles = [0, count ~/ 4, count ~/ 2, 3 * count ~/ 4];
    } else {
      _kind = _Geometry.outline;
      // Freehand lines can have extra pointer samples at their midpoint.
      // Keep the span between their endpoints available for moving the mark.
      handles = anchored && count <= 12
          ? List.generate(count, (i) => i)
          : _anchors(count);
    }
    // One handle for coincident vertices, particularly the arrowhead.
    anchorIndices = List.of(handles);
    final seen = <Offset>{};
    handles.removeWhere((i) => !seen.add(vertices[i]));
  }

  final EditableOutline outline;
  late final points = [for (final p in outline.points) Offset(p.x, p.y)];
  late final List<int> indices, handles, anchorIndices;
  late final List<Offset> vertices;
  late final bool closed;
  late final _Geometry _kind;

  List<Offset> get locations => [for (final i in handles) vertices[i]];

  bool get _rectangular {
    final x = vertices[1] - vertices[0], y = vertices[3] - vertices[0];
    return x.distance > 0 &&
        y.distance > 0 &&
        (vertices[2] - vertices[0] - x - y).distance < .00001 &&
        _dot(x, y).abs() < .00001 * x.distance * y.distance;
  }

  bool get _elliptical {
    final n = vertices.length - 1;
    final center = (vertices[0] + vertices[n ~/ 2]) / 2;
    final x = vertices[0] - center, y = vertices[n ~/ 4] - center;
    if (x.distance == 0 ||
        y.distance == 0 ||
        _dot(x, y).abs() > .00001 * x.distance * y.distance) {
      return false;
    }
    for (var i = 0; i < n; i++) {
      final angle = 2 * math.pi * i / n;
      if ((vertices[i] - center - x * math.cos(angle) - y * math.sin(angle))
              .distance >
          .00001) {
        return false;
      }
    }
    return true;
  }

  // Split the least accurate segment first. This picks acute corners before
  // smooth spans and limits the number of handles on long freehand strokes.
  List<int> _anchors(int count) {
    final anchors = [0, closed ? count : count - 1];
    final tolerance = boundsOf(vertices).longestSide * .05;
    while (anchors.length < (closed ? 13 : 12)) {
      var error = tolerance, next = -1, slot = 0;
      for (var j = 1; j < anchors.length; j++) {
        final a = vertices[anchors[j - 1]], edge = vertices[anchors[j]] - a;
        for (var i = anchors[j - 1] + 1; i < anchors[j]; i++) {
          final t = edge == Offset.zero
              ? 0.0
              : (_dot(vertices[i] - a, edge) / edge.distanceSquared).clamp(
                  0.0,
                  1.0,
                );
          final distance = (vertices[i] - a - edge * t).distance;
          if (distance > error) {
            error = distance;
            next = i;
            slot = j;
          }
        }
      }
      if (next < 0) break;
      anchors.insert(slot, next);
    }
    if (closed) anchors.removeLast();
    return anchors;
  }

  List<Offset> drag(int handle, Offset delta, Size page) {
    final index = handles[handle];
    final origin = vertices[index];
    final target = origin + delta;
    final result = List.of(points);
    if (_kind == _Geometry.rectangle) {
      final opposite = vertices[(index + 2) % 4];
      final axis = vertices[(index + 1) % 4] - opposite;
      final side = vertices[(index + 3) % 4] - opposite;
      final d = target - opposite;
      final a = _dot(d, axis) / axis.distanceSquared,
          b = _dot(d, side) / side.distanceSquared;
      if (a * axis.distance < 1 || b * side.distance < 1) return points;
      final corners = List.of(vertices);
      corners[index] = target;
      corners[(index + 1) % 4] = opposite + axis * a;
      corners[(index + 3) % 4] = opposite + side * b;
      corners[4] = corners[0];
      for (var i = 0; i < 5; i++) {
        result[indices[i]] = corners[i];
        if (i > 0 && i < 4 && indices.length != points.length) {
          result[indices[i] - 1] = corners[i];
          result[indices[i] + 1] = corners[i];
        }
      }
    } else if (_kind == _Geometry.ellipse) {
      final opposite = vertices[handles[(handle + 2) % 4]];
      final axis = origin - opposite;
      final amount = _dot(delta, axis) / axis.distanceSquared;
      if ((1 + amount) * axis.distance < 1) return points;
      for (var i = 0; i < points.length; i++) {
        result[i] +=
            axis *
            (amount * _dot(points[i] - opposite, axis) / axis.distanceSquared);
      }
    } else {
      final distances = <double>[0];
      for (var i = 1; i < points.length; i++) {
        distances.add(distances.last + (points[i] - points[i - 1]).distance);
      }
      final anchors = [for (final i in anchorIndices) indices[i]];
      if (closed) anchors.add(points.length - 1);
      // Hold the other anchors still. Blend displacement by arc length
      // between them, including the closing edge and retraced arrow tip.
      for (var j = 1; j < anchors.length; j++) {
        final a = anchors[j - 1], b = anchors[j];
        final start = (points[a] - origin).distance < .00001;
        final end = (points[b] - origin).distance < .00001;
        if (!start && !end) continue;
        final length = distances[b] - distances[a];
        for (var i = a; i <= b; i++) {
          final t = length == 0 ? 0.0 : (distances[i] - distances[a]) / length;
          result[i] =
              points[i] +
              delta *
                  (start && end
                      ? 1.0
                      : start
                      ? 1 - t
                      : t);
        }
      }
    }
    if (result.any(
          (p) =>
              p.dx < -1e-8 ||
              p.dy < -1e-8 ||
              p.dx > page.width + 1e-8 ||
              p.dy > page.height + 1e-8,
        ) ||
        result.every((p) => (p - result.first).distance < .001)) {
      return points;
    }
    return result;
  }

  InkPath preview(InkPath source, List<Offset> positions) {
    final color = source.paint.color;
    final ink = InkPath(
      id: source.id,
      brush: source.brush,
      rgb: color.toARGB32() & 0xffffff,
      opacity: color.a,
    );
    if (outline.pattern case final pattern?) {
      paintPattern(ink, positions, pattern, outline.points.first.radius * 2);
    } else {
      for (var i = 0; i < positions.length; i++) {
        ink.add(positions[i], outline.points[i].radius);
      }
    }
    return ink;
  }
}

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

enum _Geometry { rectangle, ellipse, outline }
