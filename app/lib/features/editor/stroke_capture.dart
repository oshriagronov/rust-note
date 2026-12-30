import 'dart:math' as math;

import 'dart:ui' show Size;

import 'package:flutter/gestures.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'scribble_sensitivity.dart';

enum HighlighterOpacity {
  light(30),
  medium(45),
  strong(60);

  const HighlighterOpacity(this.defaultPercent);
  // The original percentages are stable slot identifiers in saved selections.
  final int defaultPercent;
}

enum WritingTool {
  pen(width: 3.2, rgb: 0x292842, opacity: 1),
  fountain(width: 3.2, rgb: 0x292842, opacity: 1),
  pencil(width: 6, rgb: 0x292842, opacity: .49),
  highlighter(width: 9, rgb: 0xf1be49, opacity: 0.45),
  eraser(width: 8, rgb: 0xba493c, opacity: 0.3),
  laser(width: 3, rgb: 0xff172a, opacity: 1),
  lasso(width: 0, rgb: 0, opacity: 0),
  text(width: 0, rgb: 0, opacity: 0);

  static const minWidth = 0.3;
  static const maxWidth = 12.0;

  const WritingTool({
    required this.width,
    required this.rgb,
    required this.opacity,
  });

  final double width;
  final int rgb;
  final double opacity;
  InkBrush get brush => switch (this) {
    fountain => InkBrush.fountain,
    pencil => InkBrush.pencil,
    highlighter => InkBrush.highlighter,
    _ => InkBrush.pen,
  };
  bool get supportsAutoInk =>
      this == pen || this == pencil || this == fountain || this == text;
  bool get hasPresets =>
      this == text || this == lasso || this == laser || usesStrokeCapture;
  bool get usesStrokeCapture =>
      this == pen ||
      this == fountain ||
      this == pencil ||
      this == highlighter ||
      this == eraser;
}

double paintedWidth(double width, StrokeLine line, double pressure) =>
    line == StrokeLine.variable ? width * (0.35 + 0.65 * pressure) : width;

class StrokeCapture {
  StrokeCapture(
    PointerEvent first, {
    required Offset pagePosition,
    required this.pageSize,
    required this.maxSamples,
    required this.tool,
    required this.line,
    required this.partialEraser,
    double? width,
    double? opacity,
    int? rgb,
  }) : pointer = first.pointer,
       _started = first.timeStamp,
       _stylus = first.kind == PointerDeviceKind.stylus,
       width = width ?? tool.width,
       opacity = opacity ?? tool.opacity,
       rgb = rgb ?? tool.rgb,
       preview = InkPath(
         brush: tool.brush,
         rgb: rgb ?? tool.rgb,
         opacity: opacity ?? tool.opacity,
       ) {
    add(first, pagePosition);
  }

  final int pointer;
  final Size pageSize;
  final int maxSamples;
  final WritingTool tool;
  final StrokeLine line;
  final bool partialEraser;
  final double width;
  final int rgb;
  final double opacity;
  final Duration _started;
  final bool _stylus;
  final InkPath preview;
  ShapeInput? correction;
  ShapeInput? adjustableLine;
  bool adjustingLine = false;
  InkPath? correctedPreview;
  InkPath get visiblePreview => correctedPreview ?? preview;
  final List<PointerSample> _samples = [];
  StrokeInput? _outline;
  late final _pattern = _Pattern(preview, line, width, width);

  PointerSample get lastSample => _samples.last;
  bool get hasMovement => _samples
      .skip(1)
      .any(
        (point) => point.x != _samples.first.x || point.y != _samples.first.y,
      );

  bool add(PointerEvent event, Offset pagePosition) {
    if (_samples.length >= maxSamples) return false;

    final x = pagePosition.dx.clamp(0.0, pageSize.width);
    final y = pagePosition.dy.clamp(0.0, pageSize.height);
    final last = _samples.lastOrNull;
    // Flutter may report zero pressure as the tip lifts. The last contact
    // sample provides a better width for the final position.
    final pressure = event is PointerUpEvent
        ? last?.pressure ?? 1.0
        : _pressure(event);
    if (last != null &&
        last.x == x &&
        last.y == y &&
        last.pressure == pressure) {
      return true;
    }
    final elapsed = (event.timeStamp - _started).inMilliseconds.clamp(
      last?.timeMs ?? 0,
      0xffffffff,
    );
    _samples.add(
      PointerSample(
        x: x,
        y: y,
        pressure: pressure,
        timeMs: elapsed,
        tilt: _stylus ? _angle(event.tilt, 0, math.pi / 2) : null,
        orientation: _stylus
            ? _angle(event.orientation, -math.pi, math.pi)
            : null,
      ),
    );
    if (tool == WritingTool.eraser) return true;
    final point = Offset(x, y);
    if (line == StrokeLine.dashed || line == StrokeLine.dotted) {
      _pattern.add(point);
    } else {
      preview.add(point, paintedWidth(width, line, pressure) / 2);
    }
    return true;
  }

  // Tripling interior vertices anchors the middle sample while Rust smooths
  // its two neighbours along the incoming and outgoing edges. This preserves
  // the exact centerline, including acute star tips and arrow reversals.
  bool correctOutline(List<Offset> points, double diameter) {
    if (points.length * 3 - 4 > maxSamples) return false;
    final fitted = InkPath(brush: tool.brush, rgb: rgb, opacity: opacity);
    final patterned = line == StrokeLine.dashed || line == StrokeLine.dotted;
    final style = patterned ? line : StrokeLine.fixed;
    final vertices = [
      for (final p in points)
        Offset(
          p.dx.clamp(0.0, pageSize.width),
          p.dy.clamp(0.0, pageSize.height),
        ),
    ];
    final pattern = _outlinePattern(fitted, vertices, style, diameter);
    if (pattern == null) return false;
    final samples = <PointerSample>[];
    for (var i = 0; i < vertices.length; i++) {
      final p = vertices[i];
      if (patterned) {
        pattern.add(p);
      } else {
        fitted.add(p, diameter / 2);
      }
      final sample = PointerSample(x: p.dx, y: p.dy, pressure: 1, timeMs: 0);
      samples.add(sample);
      if (i > 0 && i < vertices.length - 1) samples.addAll([sample, sample]);
    }
    _outline = StrokeInput(
      width: diameter,
      rgb: rgb,
      opacity: opacity,
      brush: tool.brush,
      line: style,
      samples: samples,
    );
    correctedPreview = fitted;
    return true;
  }

  double _pressure(PointerEvent event) {
    final span = event.pressureMax - event.pressureMin;
    if (!_stylus || !span.isFinite || span <= 0 || !event.pressure.isFinite) {
      return 1;
    }
    return ((event.pressure - event.pressureMin) / span).clamp(0.0, 1.0);
  }

  double? _angle(double value, double min, double max) {
    return value.isFinite ? value.clamp(min, max) : null;
  }

  List<EraserPoint>? scribbleSweep(ScribbleSensitivity sensitivity) {
    if (correctedPreview != null ||
        (tool != WritingTool.pen &&
            tool != WritingTool.fountain &&
            tool != WritingTool.pencil) ||
        _samples.length < 4) {
      return null;
    }
    final turns = _waveTurns();
    if (turns.isEmpty && !_isCompactScribble()) return null;
    if (sensitivity != ScribbleSensitivity.high &&
        _looksLikeJoinedWriting(sensitivity)) {
      return null;
    }
    final sweep = [
      for (final point in _samples) EraserPoint(x: point.x, y: point.y),
    ];
    // Sweep back through the spaces between consecutive arches. Follow
    // the local slope of the word so adjacent lines stay outside the sweep.
    if (turns.isNotEmpty && sweep.length + 3 * turns.length <= maxSamples) {
      for (final fraction in [.25, .5, .75]) {
        for (var step = 0; step < turns.length - 1; step++) {
          final i = fraction == .5 ? step : turns.length - 2 - step;
          // Peaks and troughs alternate, including for vertical writing.
          final point = Offset.lerp(
            turns[i],
            turns[i + 1],
            i.isEven ? fraction : 1 - fraction,
          )!;
          sweep.add(EraserPoint(x: point.dx, y: point.dy));
        }
      }
    }
    return sweep;
  }

  // A loop can look like a scrawl before the writer finishes the letter.
  // Check the whole candidate, including its connector, before erasing.
  bool _looksLikeJoinedWriting(ScribbleSensitivity sensitivity) {
    final first = _samples.first;
    final advance = lastSample.x - first.x;
    if (advance <= 0) return false;
    var left = first.x, right = first.x, top = first.y, bottom = first.y;
    var backwards = 0.0, vertical = 0.0;
    var previous = first;
    for (final p in _samples.skip(1)) {
      left = math.min(left, p.x);
      right = math.max(right, p.x);
      top = math.min(top, p.y);
      bottom = math.max(bottom, p.y);
      backwards += math.max(0.0, previous.x - p.x);
      vertical += (p.y - previous.y).abs();
      previous = p;
    }
    final width = right - left, height = bottom - top;
    // Preserve repeated sweeps over the same area, vertical scrawls and
    // nearly horizontal strikeouts. Ratios are independent of page zoom.
    if (advance < width * .55 ||
        advance < height * .45 ||
        backwards >= width * .5 ||
        height == 0 ||
        vertical < height * 1.6) {
      return false;
    }
    // A tight zigzag covers the full height several times in a short span.
    // Medium also admits shorter, less tightly packed erase waves.
    if (sensitivity == ScribbleSensitivity.medium) {
      return !(height >= width * .40 && vertical >= height * 3.5);
    }
    return !(height >= width * .55 && vertical >= height * 5);
  }

  // Project onto the normal to the writing direction. This catches a wave
  // moving across a slanted word even if its x coordinate never reverses.
  List<Offset> _waveTurns() {
    final origin = Offset(_samples.first.x, _samples.first.y);
    final axis = Offset(lastSample.x, lastSample.y) - origin;
    final span = axis.distance;
    if (span < 6 || _samples.length < 6) return const [];
    final normal = Offset(-axis.dy, axis.dx) / span;
    double height(Offset p) =>
        (p - origin).dx * normal.dx + (p - origin).dy * normal.dy;
    final turns = [origin];
    var tip = origin;
    var direction = 0;
    final minimum = span * .09;
    for (final sample in _samples.skip(1)) {
      final point = Offset(sample.x, sample.y);
      final delta = height(point) - height(tip);
      if (direction == 0) {
        if (delta.abs() < minimum) continue;
        direction = delta > 0 ? 1 : -1;
      }
      if (delta * direction >= 0) {
        tip = point;
      } else if (delta.abs() >= minimum) {
        turns.add(tip);
        tip = point;
        direction = -direction;
      }
    }
    turns.add(tip);
    if (turns.length < 6) return const [];
    var travel = 0.0;
    var shortest = double.infinity;
    var longest = 0.0;
    for (var i = 1; i < turns.length; i++) {
      final distance = (height(turns[i]) - height(turns[i - 1])).abs();
      travel += distance;
      shortest = math.min(shortest, distance);
      longest = math.max(longest, distance);
    }
    // Regular, evenly spaced zigzags are also common in ordinary writing.
    if (travel < span * 1.15 || shortest > longest * .85) return const [];
    return turns;
  }

  bool _isCompactScribble() {
    final first = _samples.first;
    var left = first.x;
    var right = left;
    var top = first.y;
    var bottom = top;
    var travelX = 0.0;
    var travelY = 0.0;
    var previous = first;
    for (final point in _samples.skip(1)) {
      travelX += (point.x - previous.x).abs();
      travelY += (point.y - previous.y).abs();
      previous = point;
      left = math.min(left, point.x);
      right = math.max(right, point.x);
      top = math.min(top, point.y);
      bottom = math.max(bottom, point.y);

      // A scrawl folds into its own area. A simple oval travels twice its
      // width and height. Look for extra movement and overlap on both axes
      // so advancing letters stay ink. Check as we go: a long exit at lift
      // must not dilute a small scrawl that already qualified.
      final width = right - left;
      final height = bottom - top;
      if (math.max(width, height) >= 3 &&
          travelX >= width * 1.35 &&
          travelY >= height * 1.35 &&
          travelX + travelY >= (width + height) * 2.1) {
        return true;
      }
    }

    final width = right - left;
    final height = bottom - top;
    final horizontal = width >= height;
    final span = math.max(width, height);
    if (span < 3) return false;

    // A tight zigzag may advance along a word while the pen repeatedly
    // crosses its height. Exclude widely spaced humps in normal writing.
    final shortSide = math.min(width, height);
    final transverseTravel = horizontal ? travelY : travelX;
    if (shortSide >= span * .55 && transverseTravel >= shortSide * 5) {
      return true;
    }

    double along(PointerSample point) => horizontal ? point.x : point.y;
    double across(PointerSample point) => horizontal ? point.y : point.x;

    // Track the actual turning points, ignoring small changes of direction
    // near each end. Three overlapping passes need two clear reversals.
    final minimum = span * .35;
    var start = _samples.first;
    var tip = start;
    PointerSample? previousStart;
    var direction = 0;
    var passes = 0;
    var travel = 0.0;
    bool recordPass() {
      // Compare actual turns on the same side. A row of letters progresses
      // across the page, while a scribble keeps coming back over the ink.
      if (previousStart case final previous?) {
        if ((across(tip) - across(previous)).abs() > span * .65) return false;
      }
      passes++;
      travel += (along(tip) - along(start)).abs();
      previousStart = start;
      start = tip;
      return true;
    }

    for (final point in _samples.skip(1)) {
      final delta = along(point) - along(tip);
      if (direction == 0) {
        if (delta.abs() < minimum) continue;
        direction = delta > 0 ? 1 : -1;
      }
      if (delta * direction >= 0) {
        tip = point;
      } else if (delta.abs() >= minimum) {
        if (!recordPass()) return false;
        tip = point;
        direction = -direction;
      }
    }
    // Ignore a short tail after one round trip, common in cursive letters.
    if (!recordPass() || passes < 3) return false;
    final drift = (across(tip) - across(_samples.first)).abs();
    return travel >= span * 2.25 || (travel >= span * 2 && drift < span * .3);
  }

  StrokeInput finish() =>
      _outline ??
      StrokeInput(
        width: width,
        rgb: rgb,
        opacity: opacity,
        brush: tool.brush,
        line: line,
        samples: _samples,
      );
}

void paintPattern(
  InkPath ink,
  List<Offset> points,
  StrokeLine line,
  double diameter,
) {
  final pattern = _outlinePattern(ink, points, line, diameter);
  for (final point in points) {
    pattern?.add(point);
  }
}

_Pattern? _outlinePattern(
  InkPath fitted,
  List<Offset> vertices,
  StrokeLine style,
  double diameter,
) {
  double length = 0;
  for (var i = 1; i < vertices.length; i++) {
    length += (vertices[i] - vertices[i - 1]).distance;
  }
  if (length == 0) return null;
  // Match the maximum repeat count in notebook/src/ink.rs.
  final spacing = math.max(
    diameter,
    length / (4096 * (style == StrokeLine.dotted ? 2.2 : 4.3)),
  );
  return _Pattern(fitted, style, diameter, spacing);
}

class _Pattern {
  _Pattern(this.preview, this.line, this.width, this.spacing);
  final InkPath preview;
  final StrokeLine line;
  final double width, spacing;
  Offset? _previous;
  double _patternUntilNext = 0;
  bool _patternDrawing = false;
  int _patternTransitions = 0;

  void add(Offset point) {
    final start = _previous;
    _previous = point;
    final dotted = line == StrokeLine.dotted;
    final radius = width / 2;
    if (start == null) {
      preview.add(point, radius);
      _patternDrawing = !dotted;
      _patternUntilNext = spacing * (dotted ? 2.2 : 2.5);
      return;
    }
    final delta = point - start;
    final distance = delta.distance;
    if (distance == 0 || _patternTransitions >= 8192) return;
    while (_patternUntilNext <= distance && _patternTransitions < 8192) {
      final boundary = start + delta * (_patternUntilNext / distance);
      if (!_patternDrawing) preview.startSegment();
      preview.add(boundary, radius);
      if (!dotted) _patternDrawing = !_patternDrawing;
      _patternUntilNext +=
          spacing *
          (dotted
              ? 2.2
              : _patternDrawing
              ? 2.5
              : 1.8);
      _patternTransitions++;
    }
    if (_patternDrawing) preview.add(point, radius);
    _patternUntilNext -= distance;
  }
}
