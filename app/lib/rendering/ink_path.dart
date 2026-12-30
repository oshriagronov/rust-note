import 'dart:math' as math;

import 'dart:typed_data';
import 'dart:ui';

import '../bridge/generated/api.dart';

// Committed lists are immutable snapshots. Resolve their order once, before
// splitting into scroll, eraser or retained paint layers. Keep journal order
// for editing, and keep leading images (including imported pages) underneath.
final _paintOrders = Expando<List<InkPath>>();

List<InkPath> inkPaintOrder(List<InkPath> marks) {
  if (marks.length < 2) return marks;
  return _paintOrders[marks] ??= _orderInk(marks);
}

List<InkPath> _orderInk(List<InkPath> marks) {
  bool highlight(InkPath mark) => mark.brush == InkBrush.highlighter;
  final first = marks.indexWhere(
    (mark) => mark.png == null && !highlight(mark),
  );
  final last = marks.lastIndexWhere(highlight);
  if (first < 0 || last <= first) return marks;
  // A marker crossing only wide ink already belongs at its journal position.
  // Avoid copying the entire pen path and rasterizing a clip per marker.
  // Work backwards so overlapping marker colors keep their original order.
  final firstWide = marks.indexWhere((mark) => mark._widePen, first);
  if (firstWide == first &&
      !marks
          .getRange(first, last)
          .any((mark) => !highlight(mark) && !mark._widePen)) {
    return marks;
  }
  final direct = <InkPath>{};
  final underlays = <InkPath>[];
  var lastUnderlay = first;
  for (var i = last; i > first; i--) {
    final marker = marks[i];
    if (!highlight(marker)) continue;
    if (firstWide >= first &&
        firstWide < i &&
        _canPaintDirectly(marks, first, i, underlays)) {
      direct.add(marker);
    } else {
      if (underlays.isEmpty) lastUnderlay = i;
      underlays.add(marker);
    }
  }
  if (underlays.isEmpty) return marks;
  final ordered = [...marks.take(first), ...underlays.reversed];
  final coverage = <(int, int), int>{};
  final wide = <InkPath>[];
  final solid = <(int, int)>{};
  for (var i = first; i <= lastUnderlay; i++) {
    final mark = marks[i];
    if (direct.contains(mark)) {
      ordered.add(mark);
    } else if (!highlight(mark)) {
      ordered.add(mark);
      if (i < lastUnderlay &&
          mark.media == null &&
          mark.brush == InkBrush.pen &&
          mark.paint.color.a >= .95) {
        // A single nib as wide as a grid cell already defines a fill.
        // Preserve its continuous outline, including pressure changes and caps.
        if (mark._widePen) {
          wide.add(mark);
          continue;
        }
        mark._coverage.forEach((cell, bits) {
          final combined = (coverage[cell] ?? 0) | bits;
          coverage[cell] = combined;
          if (combined == 0xffff) solid.add(cell);
        });
      }
    } else if (solid.isNotEmpty || wide.isNotEmpty) {
      Path? clip;
      final bounds = mark.bounds;
      for (final pen in wide) {
        if (bounds.overlaps(pen.bounds)) {
          (clip ??= Path()).addPath(pen.path, Offset.zero);
        }
      }
      for (final (x, y) in solid) {
        final rect = Rect.fromLTWH(x * 12.0, y * 12.0, 12, 12);
        if (bounds.overlaps(rect)) (clip ??= Path()).addRect(rect);
      }
      if (clip != null) ordered.add(_FillHighlight(mark, clip));
    }
  }
  ordered.addAll(marks.skip(lastUnderlay + 1));
  return ordered;
}

bool _canPaintDirectly(
  List<InkPath> marks,
  int first,
  int index,
  List<InkPath> underlays,
) {
  final bounds = marks[index].bounds;
  if (underlays.any((other) => bounds.overlaps(other.bounds))) return false;
  var crossesWide = false;
  for (var j = first; j < index; j++) {
    final prior = marks[j];
    if (prior.brush == InkBrush.highlighter || !bounds.overlaps(prior.bounds)) {
      continue;
    }
    if (!prior._widePen) return false;
    crossesWide = true;
  }
  return crossesWide;
}

// A second, clipped pass at the marker's journal position. Keep the same
// identity for eraser hits and selection without adding a stored stroke.
class _FillHighlight extends InkPath {
  _FillHighlight(this.source, this.clip)
    : super(
        id: source.id,
        brush: source.brush,
        rgb: source.rgb,
        opacity: source.paint.color.a,
      );
  final InkPath source;
  final Path clip;
  @override
  Rect get bounds => source.bounds;
  @override
  bool touches(Offset a, Offset b, double radius) =>
      source.touches(a, b, radius);
  @override
  void draw(Canvas canvas, Map<int, Image> images) {
    canvas.save();
    canvas.clipPath(clip);
    source.draw(canvas, images);
    canvas.restore();
  }
}

// Match pdf.rs. Sample the union of round nibs on a three-point lattice.
// A 12-point square needs all 16 samples, so retracing a thin line never
// counts as a fill. Cache each immutable stroke across successive edits.
Map<(int, int), int> _sampleCoverage(InkPath mark) {
  final result = <(int, int), int>{};
  final points = mark._samples;
  if (points == null) return result;
  for (var i = 0; i < mark._used; i += 3) {
    final j = i == 0 || points[i + 2] < 0 ? i : i - 3;
    final dx = points[i] - points[j], dy = points[i + 1] - points[j + 1];
    final steps = math.max(1, (math.max(dx.abs(), dy.abs()) / 1.5).ceil());
    for (var k = 1; k <= steps; k++) {
      final t = k / steps;
      final x = points[j] + dx * t, y = points[j + 1] + dy * t;
      final r = points[j + 2].abs() * (1 - t) + points[i + 2].abs() * t;
      for (var v = ((y - r - 1.5) / 3).ceil(); v * 3 + 1.5 <= y + r; v++) {
        final b = v * 3 + 1.5 - y;
        for (var u = ((x - r - 1.5) / 3).ceil(); u * 3 + 1.5 <= x + r; u++) {
          final a = u * 3 + 1.5 - x;
          if (a * a + b * b > r * r) continue;
          final cell = (u >> 2, v >> 2);
          result[cell] = (result[cell] ?? 0) | (1 << ((v & 3) * 4 + (u & 3)));
        }
      }
    }
  }
  return result;
}

// Reserved outside 24-bit RGB. The Rust journal and workspace use AUTO_INK.
const autoInk = 0x01415554;

// Immutable page snapshots are shared by the editor, scroll cache and exports.
final _sourcePages = Expando<bool>();
bool hasSourcePage(List<InkPath> marks) =>
    _sourcePages[marks] ??= marks.any((mark) => mark.media?.fixed == true);

bool useWhiteInk(int? paperRgb, List<InkPath> marks, {bool inverted = false}) {
  if (hasSourcePage(marks)) return false;
  final rgb = paperRgb ?? 0xfffefa;
  var paper = Color(0xff000000 | rgb);
  if (inverted) {
    // Match the canvas luminance filter, including channel clipping.
    final r = rgb >> 16, g = (rgb >> 8) & 255, b = rgb & 255;
    final shift = 255 - 2 * (.2126 * r + .7152 * g + .0722 * b);
    int channel(int c) => (c + shift).round().clamp(0, 255);
    paper = Color.fromARGB(255, channel(r), channel(g), channel(b));
  }
  // Compare white and black contrast ratios against this background.
  final l = paper.computeLuminance() + .05;
  return l * l < .0525;
}

class InkPath {
  final int rgb;
  InkPath({
    this.brush = InkBrush.pen,
    required this.rgb,
    required double opacity,
    this.id,
    this.media,
  }) : paint = (Paint()
         ..color = Color(0xff000000 | (rgb == autoInk ? 0 : rgb))
             .withValues(alpha: opacity));

  factory InkPath.committed(RenderedStroke stroke, {bool trackSamples = true}) {
    final ink = InkPath(
      brush: stroke.brush,
      rgb: stroke.rgb,
      opacity: stroke.opacity,
      id: stroke.id,
      media: stroke.media,
    );
    ink._trackSamples = trackSamples;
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
    if (trackSamples && stroke.points.isNotEmpty) {
      ink._samples = Float32List(stroke.points.length * 3);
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

  Rect? _inkBounds;
  Rect get bounds {
    final item = media;
    if (item == null) {
      return id == null ? path.getBounds() : (_inkBounds ??= path.getBounds());
    }
    return boundsOf(
      rectCorners(item.localBounds).map(item.transform.apply).toList(),
    );
  }

  bool hitsEditableMedia(Offset pagePosition) {
    final item = media;
    return item != null &&
        !item.fixed &&
        item.localBounds.contains(item.transform.inverseApply(pagePosition));
  }

  void drawOn(Canvas canvas, Map<int, Image> images, bool whiteInk) {
    if (!whiteInk || rgb != autoInk) {
      draw(canvas, images);
      return;
    }
    _draw(canvas, images, true);
  }

  void draw(Canvas canvas, Map<int, Image> images) =>
      _draw(canvas, images, false);

  void _draw(Canvas canvas, Map<int, Image> images, bool white) {
    late final color = const Color(0xffffffff).withValues(alpha: paint.color.a);
    final ink = white ? (Paint.from(paint)..color = color) : paint;
    final item = media;
    if (item == null) {
      if (_pencil case final layers?) {
        for (final layer in layers) {
          canvas.drawPath(
            layer.path,
            white
                ? (Paint.from(layer.paint)
                    ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn))
                : layer.paint,
          );
        }
      } else {
        canvas.drawPath(path, ink);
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
      canvas.drawPath(path, ink);
    }
    canvas.restore();
  }

  final Path path = Path();
  final Paint paint;
  Offset? _previous;
  double _previousRadius = 0;
  double _maxRadius = 0;
  bool get _widePen =>
      media == null &&
      brush == InkBrush.pen &&
      paint.color.a >= .95 &&
      _maxRadius >= 6;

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

  // Packed x, y, radius triples for fast swept-circle tests on committed
  // ink. A negative radius starts a new fragment (including dotted lines).
  bool _trackSamples = true;
  Float32List? _samples;
  int _used = 0;
  late final _coverage = _sampleCoverage(this);
  int get sampleCount => _used ~/ 3;

  // Rebuild the preview from centers so changing the selection size keeps
  // pressure, cap radii and the breaks between pattern segments intact.
  InkPath resized(SelectionTransform transform) {
    final points = _samples;
    if (points == null) return this;
    final color = paint.color;
    final preview = InkPath(brush: brush, rgb: rgb, opacity: color.a);
    for (var i = 0; i < _used; i += 3) {
      final radius = points[i + 2];
      if (radius < 0) preview.startSegment();
      preview.add(
        transform.apply(Offset(points[i], points[i + 1])),
        radius.abs(),
      );
    }
    return preview;
  }

  bool touches(Offset a, Offset b, double radius) {
    final points = _samples;
    if (points == null) return false;
    final left = math.min(a.dx, b.dx), right = math.max(a.dx, b.dx);
    final top = math.min(a.dy, b.dy), bottom = math.max(a.dy, b.dy);
    for (var i = 0; i < _used; i += 3) {
      final j = points[i + 2] < 0 || i == 0 ? i : i - 3;
      final r = radius + math.max(points[i + 2].abs(), points[j + 2].abs());
      final x = points[i], y = points[i + 1], u = points[j], v = points[j + 1];
      if (math.min(x, u) > right + r ||
          math.max(x, u) < left - r ||
          math.min(y, v) > bottom + r ||
          math.max(y, v) < top - r) {
        continue;
      }
      final c = Offset(x, y), d = Offset(u, v);
      if (_near(a, c, d, r) ||
          _near(b, c, d, r) ||
          _near(c, a, b, r) ||
          _near(d, a, b, r) ||
          (_side(a, b, c) * _side(a, b, d) < 0 &&
              _side(c, d, a) * _side(c, d, b) < 0)) {
        return true;
      }
    }
    return false;
  }

  static double _side(Offset a, Offset b, Offset p) =>
      (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);

  static bool _near(Offset p, Offset a, Offset b, double radius) {
    final delta = b - a;
    final length = delta.distanceSquared;
    final v = p - a;
    final t = length == 0
        ? 0.0
        : ((v.dx * delta.dx + v.dy * delta.dy) / length).clamp(0.0, 1.0);
    return (v - delta * t).distanceSquared <= radius * radius;
  }

  void add(Offset point, double radius) {
    _maxRadius = math.max(_maxRadius, radius);
    if (id != null && media == null) {
      _inkBounds = null;
    }
    if (_trackSamples && id != null && media == null) {
      var points = _samples ??= Float32List(12);
      if (_used == points.length) {
        points = _samples = Float32List(_used * 2)..setAll(0, points);
      }
      points[_used++] = point.dx;
      points[_used++] = point.dy;
      points[_used++] = _previous == null ? -radius : radius;
    }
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
