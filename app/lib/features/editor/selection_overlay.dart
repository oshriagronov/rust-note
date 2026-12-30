import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../rendering/ink_path.dart';

const lassoSelectionKey = ValueKey('lasso-selection');
const _selectionColor = Color(0xff767676);

enum SelectionHandle { topLeft, topRight, bottomRight, bottomLeft, rotate }

class SelectionFrame {
  SelectionFrame(this.corners, Size viewport) {
    final top = (corners[0] + corners[1]) / 2;
    final bottom = (corners[2] + corners[3]) / 2;
    final axis = (top - bottom) / (top - bottom).distance;
    final above = top + axis * 27;
    final below = bottom - axis * 27;
    final visible = (Offset.zero & viewport).deflate(14);
    final useTop = visible.contains(above) || !visible.contains(below);
    stem = useTop ? top : bottom;
    handles = [...corners, useTop ? above : below];
  }

  final List<Offset> corners;
  late final Offset stem;
  late final List<Offset> handles;

  SelectionHandle? hit(Offset position) {
    SelectionHandle? nearest;
    var distance = 15.0;
    for (final handle in SelectionHandle.values) {
      final gap = (position - handles[handle.index]).distance;
      if (gap < distance) {
        nearest = handle;
        distance = gap;
      }
    }
    return nearest;
  }

  Rect menuRect(Size viewport, Size size) {
    final bounds = boundsOf(handles);
    final area = Rect.fromLTRB(
      viewport.width >= 300 ? 60 : 8,
      68,
      viewport.width - (viewport.width >= 300 ? 60 : 8),
      viewport.height - 8,
    );
    Rect place(Offset point) =>
        Offset(
          point.dx.clamp(
            area.left,
            math.max(area.left, area.right - size.width),
          ),
          point.dy.clamp(
            area.top,
            math.max(area.top, area.bottom - size.height),
          ),
        ) &
        size;
    final candidates = [
      Offset(bounds.center.dx - size.width / 2, bounds.top - size.height - 12),
      Offset(bounds.center.dx - size.width / 2, bounds.bottom + 12),
      Offset(bounds.right + 12, bounds.center.dy - size.height / 2),
      Offset(bounds.left - size.width - 12, bounds.center.dy - size.height / 2),
      area.topLeft,
      Offset(area.right - size.width, area.top),
      Offset(area.left, area.bottom - size.height),
      area.bottomRight - Offset(size.width, size.height),
    ].map(place);
    return candidates.firstWhere(
      (rect) => !rect.overlaps(bounds.inflate(12)),
      orElse: () => candidates.firstWhere(
        (rect) => handles.every((handle) => !rect.inflate(15).contains(handle)),
        orElse: () => candidates.first,
      ),
    );
  }
}

/// Shape edits have their own hit targets and never create a lasso frame.
class ShapeControlOverlay extends StatelessWidget {
  const ShapeControlOverlay(
    this.positions, {
    required this.invertedCanvas,
    super.key,
  });
  final List<Offset> positions;
  final bool invertedCanvas;

  static int? hit(List<Offset> positions, Offset position) {
    int? nearest;
    var distance = 15.0;
    for (final (i, p) in positions.indexed) {
      final gap = (p - position).distance;
      if (gap < distance) {
        distance = gap;
        nearest = i;
      }
    }
    return nearest;
  }

  @override
  Widget build(BuildContext context) {
    final dark =
        (Theme.of(context).brightness == Brightness.dark) != invertedCanvas;
    final surface = dark ? Colors.black : Colors.white;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final (i, center) in positions.indexed)
            Positioned.fromRect(
              rect: Rect.fromCircle(center: center, radius: 7),
              child: DecoratedBox(
                key: ValueKey('shape-control-$i'),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xff2874e8),
                  border: Border.all(color: surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LassoOverlay extends StatelessWidget {
  const LassoOverlay({
    required this.trace,
    required this.frame,
    required this.rotateLabel,
    this.invertedCanvas = false,
    super.key,
  });

  final List<Offset> trace;
  final SelectionFrame? frame;
  final String rotateLabel;
  final bool invertedCanvas;

  @override
  Widget build(BuildContext context) {
    final frame = this.frame;
    // The optional canvas filter also inverts these controls.
    final dark =
        (Theme.of(context).brightness == Brightness.dark) != invertedCanvas;
    final surface = dark ? Colors.black : Colors.white;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (frame == null)
            CustomPaint(painter: _OutlinePainter(trace))
          else
            _SelectionBorder(frame),
          if (frame != null)
            for (final handle in SelectionHandle.values)
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: frame.handles[handle.index],
                  width: handle == SelectionHandle.rotate ? 26 : 14,
                  height: handle == SelectionHandle.rotate ? 26 : 14,
                ),
                child: DecoratedBox(
                  key: ValueKey(handle),
                  decoration: BoxDecoration(
                    color: surface,
                    shape: BoxShape.circle,
                    border: handle == SelectionHandle.rotate
                        ? null
                        : Border.all(color: _selectionColor, width: 2),
                  ),
                  child: handle == SelectionHandle.rotate
                      ? Icon(
                          AppIcons.rotateCw,
                          size: 24,
                          color: dark ? Colors.white : Colors.black,
                          semanticLabel: rotateLabel,
                        )
                      : null,
                ),
              ),
        ],
      ),
    );
  }
}

class _SelectionBorder extends StatefulWidget {
  const _SelectionBorder(this.frame);
  final SelectionFrame frame;

  @override
  State<_SelectionBorder> createState() => _SelectionBorderState();
}

class _SelectionBorderState extends State<_SelectionBorder> {
  final _phase = ValueNotifier<double>(0);
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _timer?.cancel();
      _timer = null;
    } else {
      // Advance a logical pixel per tick without rebuilding the notebook.
      _timer ??= Timer.periodic(const Duration(milliseconds: 40), (timer) {
        _phase.value = timer.tick % _OutlinePainter.period;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: lassoSelectionKey,
      painter: _OutlinePainter(
        widget.frame.corners,
        frame: widget.frame,
        phase: _phase,
      ),
    ),
  );
}

class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.trace, {this.frame, this.phase}) : super(repaint: phase);
  static const period = 10.0;
  final List<Offset> trace;
  final SelectionFrame? frame;
  final ValueNotifier<double>? phase;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Paint()
      ..color = _selectionColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (trace.isEmpty) return;
    if (frame case final selection?) {
      // Submit the whole frame as one draw, even while dragging over ink.
      // The corners run clockwise, so decreasing the offset reverses motion.
      final points = <Offset>[];
      var distance = phase!.value;
      for (var i = 0; i < trace.length; i++) {
        final a = trace[i];
        final edge = trace[(i + 1) % trace.length] - a;
        final length = edge.distance;
        if (length == 0) continue;
        final unit = edge / length;
        for (
          var start = -(distance % period);
          start < length;
          start += period
        ) {
          if (start + 6 <= 0) continue;
          points.add(a + unit * math.max(0.0, start));
          points.add(a + unit * math.min(length, start + 6));
        }
        distance += length;
      }
      canvas.drawPoints(PointMode.lines, points, outline);
      canvas.drawLine(selection.stem, selection.handles.last, outline);
    } else {
      final path = Path()..addPolygon(trace, trace.length >= 3);
      for (final metric in path.computeMetrics()) {
        for (var start = 0.0; start < metric.length; start += 9) {
          canvas.drawPath(metric.extractPath(start, start + 5), outline);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_OutlinePainter oldDelegate) =>
      oldDelegate.trace != trace || oldDelegate.frame != frame;
}
