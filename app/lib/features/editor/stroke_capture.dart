import 'dart:math' as math;

import 'dart:ui' show Size;

import 'package:flutter/gestures.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';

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
  highlighter(width: 18, rgb: 0xf1be49, opacity: 0.45),
  eraser(width: 16, rgb: 0xba493c, opacity: 0.3),
  laser(width: 3, rgb: 0xff172a, opacity: 1),
  lasso(width: 0, rgb: 0, opacity: 0),
  text(width: 0, rgb: 0, opacity: 0);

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
  bool get hasPresets => this == lasso || this == laser || usesStrokeCapture;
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
  InkPath? correctedPreview;
  InkPath get visiblePreview => correctedPreview ?? preview;
  final List<PointerSample> _samples = [];
  double _patternUntilNext = 0;
  bool _patternDrawing = false;
  int _patternTransitions = 0;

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
      _appendPattern(point, last);
    } else {
      preview.add(point, paintedWidth(width, line, pressure) / 2);
    }
    return true;
  }

  void _appendPattern(Offset point, PointerSample? last) {
    final dotted = line == StrokeLine.dotted;
    final radius = width / 2;
    if (last == null) {
      preview.add(point, radius);
      _patternDrawing = !dotted;
      _patternUntilNext = width * (dotted ? 2.2 : 2.5);
      return;
    }
    final start = Offset(last.x, last.y);
    final delta = point - start;
    final distance = delta.distance;
    if (distance == 0 || _patternTransitions >= 8192) return;
    while (_patternUntilNext <= distance && _patternTransitions < 8192) {
      final boundary = start + delta * (_patternUntilNext / distance);
      if (!_patternDrawing) preview.startSegment();
      preview.add(boundary, radius);
      if (!dotted) _patternDrawing = !_patternDrawing;
      _patternUntilNext +=
          width *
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

  StrokeInput finish() => StrokeInput(
    width: width,
    rgb: rgb,
    opacity: opacity,
    brush: tool.brush,
    line: line,
    samples: _samples,
  );
}
