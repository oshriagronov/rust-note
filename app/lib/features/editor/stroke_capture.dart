import 'dart:math' as math;

import 'dart:ui' show Size;

import 'package:flutter/gestures.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';

enum WritingTool {
  pen(width: 3.2, rgb: 0x292842, opacity: 1),
  highlighter(width: 18, rgb: 0xf1be49, opacity: 0.45),
  eraser(width: 16, rgb: 0xba493c, opacity: 0.3);

  const WritingTool({
    required this.width,
    required this.rgb,
    required this.opacity,
  });

  final double width;
  final int rgb;
  final double opacity;
}

class StrokeCapture {
  StrokeCapture(
    PointerEvent first, {
    required this.surface,
    required this.pageSize,
    required this.maxSamples,
    required this.tool,
    double? width,
    int? rgb,
  }) : pointer = first.pointer,
       _started = first.timeStamp,
       _stylus = first.kind == PointerDeviceKind.stylus,
       width = width ?? tool.width,
       rgb = rgb ?? tool.rgb,
       preview = InkPath(rgb: rgb ?? tool.rgb, opacity: tool.opacity) {
    add(first);
  }

  final int pointer;
  final Size surface;
  final Size pageSize;
  final int maxSamples;
  final WritingTool tool;
  final double width;
  final int rgb;
  final Duration _started;
  final bool _stylus;
  final InkPath preview;
  final List<PointerSample> _samples = [];

  bool add(PointerEvent event) {
    if (_samples.length >= maxSamples) return false;

    final x = (event.localPosition.dx * pageSize.width / surface.width).clamp(
      0.0,
      pageSize.width,
    );
    final y = (event.localPosition.dy * pageSize.height / surface.height).clamp(
      0.0,
      pageSize.height,
    );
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
    final widthFactor = tool == WritingTool.pen ? 0.35 + 0.65 * pressure : 1.0;
    preview.add(Offset(x, y), width * widthFactor / 2);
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

  StrokeInput finish() => StrokeInput(
    width: width,
    rgb: rgb,
    opacity: tool.opacity,
    highlighter: tool == WritingTool.highlighter,
    samples: _samples,
  );
}
