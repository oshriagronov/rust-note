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
      return path.getBounds();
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
      if (_pencil case final layers?) {
        for (final layer in layers) {
          canvas.drawPath(layer.path, layer.paint);
        }
      } else {
        canvas.drawPath(path, paint);
      }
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

  // Each outline deposits a different fine grain. Use the outermost path
  // for bounds and share the five texture tiles across the entire notebook.
  late final _pencil = brush == InkBrush.pencil
      ? [
          for (var i = 0; i < _graphite.length; i++)
            (
              path: i == 0 ? path : Path(),
              paint: Paint()
                ..shader = _graphite[i]
                ..colorFilter = ColorFilter.mode(paint.color, BlendMode.srcIn),
            ),
        ]
      : null;

  // Match the page-space grain pitch, density and seeds in pdf.rs.
  static const _scales = [1.0, .91, .82, .71, .55];
  static final _graphite = [
    for (final (index, density) in [33, 64, 92, 100, 69].indexed)
      _tile(index + 17, density),
  ];

  static ImageShader _tile(int seed, int density) {
    const size = 128;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final dot = Paint()..isAntiAlias = false;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        seed = (seed * 1664525 + 1013904223) & 0xffffffff;
        if ((seed >> 24) < density) {
          canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), dot);
        }
      }
    }
    final picture = recorder.endRecording();
    final tile = picture.toImageSync(size, size);
    picture.dispose();
    final shader = ImageShader(
      tile,
      TileMode.repeated,
      TileMode.repeated,
      Float64List.fromList([
        .20,
        0,
        0,
        0,
        0,
        .20,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        1,
      ]),
      filterQuality: FilterQuality.medium,
    );
    tile.dispose();
    return shader;
  }

  void add(Offset point, double radius) {
    if (brush == InkBrush.fountain) {
      // Sweep the long edge of a slanted nib. Keep winding clockwise.
      const axis = Offset(.8660254, -.5);
      final start = _previous ?? point;
      final delta = point - start;
      final edge = delta.dx * axis.dy - delta.dy * axis.dx < 0 ? -axis : axis;
      final a = edge * (_previous == null ? radius : _previousRadius);
      final b = edge * radius;
      path.addPolygon([start - a, point - b, point + b, start + a], true);
      // The sweep flips on reverse travel, but the cap must never flip.
      final tip = axis * radius;
      final cross = const Offset(.09, .156) * radius;
      path.addPolygon([
        point - tip,
        point - cross,
        point + tip,
        point + cross,
      ], true);
    }
    if (_pencil case final layers?) {
      for (var i = 0; i < layers.length; i++) {
        _round(layers[i].path, point, radius, _scales[i]);
      }
    } else {
      _round(path, point, radius, brush == InkBrush.fountain ? 0.18 : 1);
    }
    _previous = point;
    _previousRadius = radius;
  }

  void _round(Path outline, Offset point, double radius, double scale) {
    final previous = _previous;
    if (previous != null) {
      final delta = point - previous;
      final distance = delta.distance;
      if (distance > 0) {
        final normal = Offset(-delta.dy, delta.dx) / distance;
        outline.addPolygon([
          previous - normal * (_previousRadius * scale),
          point - normal * (radius * scale),
          point + normal * (radius * scale),
          previous + normal * (_previousRadius * scale),
        ], true);
      }
    }
    if (previous != point || _previousRadius != radius) {
      outline.addOval(Rect.fromCircle(center: point, radius: radius * scale));
    }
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
