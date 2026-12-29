part of 'shape_correction.dart';

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

// Find the two bends relative to the stroke chord, then measure in the
// frame of the overbar so tilted radicals are recognized too.
List<Offset>? _radical(List<Offset> points, double scale, double length) {
  if (points.length < 4 || length * scale < 36) return null;
  for (final path in [points, points.reversed.toList()]) {
    final start = path.first, end = path.last;
    final chord = end - start;
    final low = path.reduce((a, b) => _cross(chord, a - b) > 0 ? a : b);
    final i = path.indexOf(low);
    if (i == 0 || i >= path.length - 2) continue;
    final riseAndBar = end - low;
    final top = path
        .skip(i + 1)
        .reduce((a, b) => _cross(riseAndBar, a - b) < 0 ? a : b);
    final j = path.indexOf(top, i + 1);
    final bar = end - top;
    if (bar.distance * scale < 12) continue;
    final axis = bar / bar.distance;
    final height = _cross(axis, low - top);
    final run = _dot(axis, top - low);
    if (height * scale < 15 ||
        bar.distance < height * .32 ||
        run < -height * .12 ||
        run > height * .85) {
      continue;
    }

    // Allow a short entry hook during fitting but omit it from the outline.
    // A shallow entry can be almost horizontal before the final dip.
    // Trim that prefix only when a distinct downward segment remains.
    var h = path.indexOf(
      path.take(i).reduce((a, b) => _cross(axis, a - b) < 0 ? a : b),
    );
    final entry = low - path[h];
    if (_cross(axis, entry) < height * .32 &&
        _dot(axis, entry) > _cross(axis, entry) * 1.3) {
      for (var n = h + 1; n < i; n++) {
        if (_cross(entry, path[n] - path[h]) < 0) h = n;
      }
    }
    final hook = path[h];
    final drop = _cross(axis, low - hook);
    final lead = _dot(axis, low - hook);
    if (drop < height * .10 ||
        drop * scale < 3 ||
        drop > height * .85 ||
        lead < height * .025 ||
        lead > drop * 1.3 ||
        (hook - start).distance > height * .42 ||
        _dot(axis, hook - start) < -height * .06) {
      continue;
    }
    final corners = [
      0,
      if (hook != start && (hook - start).distance > height * .09) h,
      i,
      j,
      path.length - 1,
    ];
    var perimeter = 0.0;
    var straight = true;
    for (var k = 1; k < corners.length; k++) {
      final from = corners[k - 1], to = corners[k];
      final edge = path[to] - path[from];
      perimeter += edge.distance;
      for (var n = from + 1; n < to; n++) {
        if (_cross(edge, path[n] - path[from]).abs() >
            edge.distance * height * .12) {
          straight = false;
          break;
        }
      }
    }
    if (straight && length <= perimeter * 1.15) {
      // Level the whole radical around the corner to preserve its proportions.
      final sign = bar.dx < 0 ? -1.0 : 1.0;
      Offset level(Offset p) =>
          top + Offset(_dot(axis, p - top), _cross(axis, p - top)) * sign;
      final result = [
        level(path[corners.length == 5 ? h : 0]),
        level(low),
        top,
        Offset(top.dx + sign * bar.distance, top.dy),
      ];
      return identical(path, points) ? result : result.reversed.toList();
    }
  }
  return null;
}

// A single stroke runs along the shaft, down one wing, back to the
// tip and down the other. Try both directions of travel.
List<Offset>? _arrow(
  List<Offset> points,
  double scale,
  double length,
  StrokeLine line,
  double width,
) {
  if (points.length < 5 || length * scale < 45) return null;
  for (final path in [points, points.reversed.toList()]) {
    final tail = path.first;
    final tip = path.reduce(
      (a, b) =>
          (a - tail).distanceSquared >= (b - tail).distanceSquared ? a : b,
    );
    final axis = tip - tail;
    final size = axis.distance;
    if (size * scale < 32 || length < size * 1.25 || length > size * 2.6) {
      continue;
    }
    final unit = axis / size;
    final normal = Offset(-unit.dy, unit.dx);
    final firstTip = path.indexOf(tip);
    // On a retrace the second visit to the tip may be slightly farther.
    var split = firstTip;
    for (var i = 1; i < firstTip; i++) {
      if ((path[i] - tip).distance < size * .065) {
        split = i;
        break;
      }
    }
    if (split + 3 >= path.length) continue;
    final shaft = path.take(split);
    if (shaft.any((p) => _cross(unit, p - tail).abs() > size * .085)) continue;
    final head = path.skip(split).toList();
    final left = head.reduce((a, b) => _dot(a - b, normal) > 0 ? a : b);
    final right = head.reduce((a, b) => _dot(a - b, normal) < 0 ? a : b);
    final a = _dot(tip - left, unit), b = _dot(tip - right, unit);
    final u = _dot(left - tip, normal), v = _dot(tip - right, normal);
    final depth = (a + b) / 2, half = (u + v) / 2;
    if (depth < size * .09 ||
        depth > size * .42 ||
        half < math.max(4 / scale, size * .05) ||
        half < depth * .28 ||
        half > depth * 1.35 ||
        (a - b).abs() > depth * .75 ||
        (u - v).abs() > half * .85) {
      continue;
    }
    final i = head.indexOf(left), j = head.indexOf(right);
    final middle = head.sublist(math.min(i, j) + 1, math.max(i, j));
    if (!middle.any((p) => (p - tip).distance < depth * .4)) continue;
    if (head.any((p) => _dot(tip - p, unit) > depth * 1.5)) continue;
    // The first wing is traced twice. Turn around on a dot or at the
    // center of a dash so the return stroke covers the same marks.
    var factor = 1.0;
    if (line == StrokeLine.dotted || line == StrokeLine.dashed) {
      final dotted = line == StrokeLine.dotted;
      final period = width * (dotted ? 2.2 : 4.3);
      final middleOfMark = dotted ? 0.0 : width * 1.25;
      final wingLength = math.sqrt(depth * depth + half * half);
      final cycles = ((size + wingLength - middleOfMark) / period).round();
      final aligned = cycles * period + middleOfMark - size;
      if ((aligned - wingLength).abs() <= wingLength * .24) {
        factor = aligned / wingLength;
      } else {
        // A gap center also has mirror symmetry for short arrowheads.
        final gap = aligned + (aligned < wingLength ? period / 2 : -period / 2);
        if ((gap - wingLength).abs() <= wingLength * .24) {
          factor = gap / wingLength;
        }
      }
    }
    final wing = normal * ((i < j ? half : -half) * factor);
    final base = tip - unit * (depth * factor);
    return [tail, tip, base + wing, tip, base - wing];
  }
  return null;
}

const _count = 60;

// Sample one lap at equal arc lengths so pointer speed, start position
// and the number of events on a corner do not determine the match.
List<Offset> _lap(List<Offset> closed) {
  final distances = <double>[0];
  for (var i = 1; i < closed.length; i++) {
    distances.add(distances.last + (closed[i] - closed[i - 1]).distance);
  }
  var edge = 1;
  final samples = <Offset>[];
  for (var i = 0; i < _count; i++) {
    final d = distances.last * i / _count;
    while (edge < closed.length - 1 && distances[edge] < d) {
      edge++;
    }
    final from = distances[edge - 1];
    samples.add(
      Offset.lerp(
        closed[edge - 1],
        closed[edge],
        (d - from) / (distances[edge] - from),
      )!,
    );
  }
  return samples;
}

Offset _mean(List<Offset> points) =>
    points.reduce((a, b) => a + b) / points.length.toDouble();

List<Offset> _star(bool crossing) {
  final count = crossing ? 5 : 10;
  final step = math.pi * (crossing ? .8 : .2);
  final vertices = [
    for (var i = 0; i < count; i++)
      Offset.fromDirection(
        i * step - math.pi / 2,
        crossing || i.isEven ? 1 : .43,
      ),
  ];
  return [...vertices, vertices.first];
}

List<Offset> _heart() {
  const notch = Offset(0, -.48), tip = Offset(0, 1);
  final half = <Offset>[notch];
  void curve(Offset b, Offset c, Offset d) {
    final a = half.last;
    for (var i = 1; i <= 16; i++) {
      final t = i / 16, s = 1 - t;
      half.add(
        a * (s * s * s) +
            b * (3 * s * s * t) +
            c * (3 * s * t * t) +
            d * (t * t * t),
      );
    }
  }

  curve(const Offset(.38, -1.18), const Offset(1, -.92), const Offset(1, -.32));
  curve(const Offset(1, .17), const Offset(.43, .61), tip);
  return [...half, for (final p in half.reversed.skip(1)) Offset(-p.dx, p.dy)];
}

class _Template {
  _Template(this.vertices) {
    final samples = _lap(vertices);
    center = _mean(samples);
    unit = [for (final p in samples) p - center];
    energy = unit.fold<double>(0, (sum, p) => sum + p.distanceSquared);
  }
  final List<Offset> vertices;
  late final Offset center;
  late final List<Offset> unit;
  late final double energy;
}

final _heartModel = _Template(_heart());
final _starModel = _Template(_star(false));
final _crossingModel = _Template(_star(true));

List<Offset>? _closedSymbol(
  List<Offset> points,
  Rect bounds,
  double perimeter,
) {
  final ratio = perimeter / bounds.longestSide;
  if (ratio < 2.6 || ratio > 6.1 || points.length < 6) return null;
  final lap = _lap([...points, points.first]);
  final center = _mean(lap);
  final trace = [for (final p in lap) p - center];
  final energy = trace.fold<double>(0, (sum, p) => sum + p.distanceSquared);
  if (energy == 0) return null;
  for (final model in [
    if (ratio < 3.95 && points.length >= 8) _heartModel,
    if (ratio > 3.15 && ratio < 4.65 && points.length >= 10) _starModel,
    if (ratio > 4.2) _crossingModel,
  ]) {
    // Least-squares similarity fit. The dot and cross sums give the real
    // and imaginary parts of the rotation multiplied by a uniform scale.
    var best = 0.0, x = 0.0, y = 0.0;
    var start = 0, direction = 1;
    for (final step in [1, -1]) {
      for (var shift = 0; shift < _count; shift++) {
        double dot = 0, cross = 0;
        for (var k = 0; k < _count; k++) {
          final sample = trace[(shift + step * k) % _count];
          dot += _dot(model.unit[k], sample);
          cross += _cross(model.unit[k], sample);
        }
        final score = dot * dot + cross * cross;
        if (score > best) {
          best = score;
          x = dot / model.energy;
          y = cross / model.energy;
          start = shift;
          direction = step;
        }
      }
    }
    final residual = 1 - best / (energy * model.energy);
    if (residual > (model == _heartModel ? .036 : .055)) continue;
    Offset transform(Offset p) =>
        center + Offset(x * p.dx - y * p.dy, y * p.dx + x * p.dy);
    Offset sample(int i) => lap[(start + direction * i) % _count];
    if (model == _heartModel) {
      // A close oval fit alone is insufficient. Require a cleft between
      // two lobes and a pointed bottom on the opposite side.
      final down = Offset(-y, x);
      double depth(int index, int span) =>
          _dot(
            sample(index) - (sample(index - span) + sample(index + span)) / 2,
            down,
          ) /
          down.distanceSquared;
      if (depth(0, 6) < .13 || depth(30, 6) < .34) continue;
    }
    if (model == _starModel) {
      // A convex pentagon or wobbly circle lacks the five inner valleys.
      var valleys = 0;
      for (var i = 6; i < _count; i += 12) {
        final radius = (sample(i) - center).distance;
        final tips =
            (sample(i - 6) - center).distance +
            (sample(i + 6) - center).distance;
        if (radius < tips * .37) valleys++;
      }
      if (valleys < 4) continue;
    }
    return [
      for (final vertex in model.vertices) transform(vertex - model.center),
    ];
  }
  return null;
}
