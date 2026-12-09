import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';

const lassoSelectionKey = ValueKey('lasso-selection');
const _selectionColor = Color(0xff6652aa);

enum SelectionHandle { topLeft, topRight, bottomRight, bottomLeft, rotate }

const identityTransform = SelectionTransform(a: 1, b: 0, tx: 0, ty: 0);

extension SelectionGeometry on SelectionTransform {
  Offset apply(Offset p) =>
      Offset(a * p.dx - b * p.dy + tx, b * p.dx + a * p.dy + ty);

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

class LassoOverlay extends StatelessWidget {
  const LassoOverlay({
    required this.trace,
    required this.frame,
    required this.rotateLabel,
    super.key,
  });

  final List<Offset> trace;
  final SelectionFrame? frame;
  final String rotateLabel;

  @override
  Widget build(BuildContext context) {
    final frame = this.frame;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            key: frame == null ? null : lassoSelectionKey,
            painter: _OutlinePainter(trace, frame),
          ),
          if (frame != null)
            for (final handle in SelectionHandle.values)
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: frame.handles[handle.index],
                  width: handle == SelectionHandle.rotate ? 26 : 14,
                  height: handle == SelectionHandle.rotate ? 26 : 14,
                ),
                child: handle == SelectionHandle.rotate
                    ? ColoredBox(
                        key: ValueKey(handle),
                        color: Theme.of(context).colorScheme.surface,
                        child: Icon(
                          Icons.rotate_right,
                          size: 24,
                          color: _selectionColor,
                          semanticLabel: rotateLabel,
                        ),
                      )
                    : DecoratedBox(
                        key: ValueKey(handle),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          border: Border.all(color: _selectionColor, width: 2),
                        ),
                      ),
              ),
        ],
      ),
    );
  }
}

class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.trace, this.frame);
  final List<Offset> trace;
  final SelectionFrame? frame;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Paint()
      ..color = _selectionColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (frame case final selection?) {
      final path = Path()..addPolygon(selection.corners, true);
      canvas.drawPath(
        path,
        Paint()..color = _selectionColor.withValues(alpha: .09),
      );
      canvas.drawPath(path, outline);
      canvas.drawLine(selection.stem, selection.handles.last, outline);
    } else if (trace.isNotEmpty) {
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
