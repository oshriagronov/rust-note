import 'package:flutter/widgets.dart';

import 'document_view.dart';

typedef _LaserMark = ({Path? path, Color color, double width});

/// Page-space presentation marks never enter the editor's stroke queue.
class LaserTrail extends ChangeNotifier {
  LaserTrail(this.vsync);
  final TickerProvider vsync;
  final _released = <_LaserMark>[];
  late final _fade =
      AnimationController(vsync: vsync, duration: const Duration(seconds: 2))
        ..addListener(notifyListeners)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            _released.clear();
            notifyListeners();
          }
        });
  _LaserMark? _active;
  Offset? _tip;
  int? _pageId;

  bool start(
    int pageId,
    Offset point, {
    required Color color,
    required double width,
    required bool tail,
  }) {
    if (_pageId != pageId) clear();
    _pageId = pageId;
    if (tail) _fade.reset();
    _active = (
      path: tail ? (Path()..moveTo(point.dx, point.dy)) : null,
      color: color,
      width: width,
    );
    _tip = point;
    notifyListeners();
    return true;
  }

  void move(Offset point) {
    _active!.path?.lineTo(point.dx, point.dy);
    _tip = point;
    notifyListeners();
  }

  void finish(Offset point) {
    if (_active!.path == null) {
      cancel();
      return;
    }
    move(point);
    _released.add(_active!);
    cancel();
  }

  void cancel() {
    _active = null;
    _tip = null;
    if (_released.isNotEmpty && !_fade.isAnimating) _fade.forward(from: 0);
    notifyListeners();
  }

  void clear() {
    _fade.stop();
    _released.clear();
    cancel();
  }

  @override
  void dispose() {
    clear();
    _fade.dispose();
    super.dispose();
  }
}

class LaserPainter extends CustomPainter {
  LaserPainter(this.trail, this.pageId, this.view) : super(repaint: trail);

  final LaserTrail trail;
  final int pageId;
  final PaperViewport view;

  @override
  void paint(Canvas canvas, Size size) {
    if (trail._pageId != pageId) return;
    canvas.save();
    view.apply(canvas);

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void drawTrail(_LaserMark mark, double opacity) {
      final width = mark.width / view.scale;
      canvas.drawPath(
        mark.path!,
        line
          ..strokeWidth = width * 2.5
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, width)
          ..color = mark.color.withValues(alpha: .55 * opacity),
      );
      canvas.drawPath(
        mark.path!,
        line
          ..maskFilter = null
          ..strokeWidth = width
          ..color = mark.color.withValues(alpha: opacity),
      );
    }

    final opacity = 1 - const Interval(.6, 1).transform(trail._fade.value);
    for (final mark in trail._released) {
      drawTrail(mark, opacity);
    }
    if (trail._tip case final tip?) {
      final mark = trail._active!;
      final radius = mark.width * 2 / view.scale;
      if (mark.path != null) drawTrail(mark, 1);
      canvas.drawCircle(
        tip,
        radius * 1.6,
        Paint()
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * .65)
          ..color = mark.color.withValues(alpha: .65),
      );
      canvas.drawCircle(tip, radius, Paint()..color = mark.color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LaserPainter old) =>
      old.view != view || old.pageId != pageId || old.trail != trail;
}
