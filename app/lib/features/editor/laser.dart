import 'package:flutter/widgets.dart';

import 'document_view.dart';

typedef _LaserMark = ({Path? path, Color color, double width});

/// Page-space presentation marks never enter the editor's stroke queue.
class LaserTrail extends ChangeNotifier {
  LaserTrail(this.vsync);
  final TickerProvider vsync;
  final _released = <AnimationController, _LaserMark>{};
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
    final fade = AnimationController(
      vsync: vsync,
      duration: const Duration(seconds: 3),
    );
    _released[fade] = _active!;
    _active = null;
    _tip = null;
    fade.addListener(notifyListeners);
    fade.forward().whenComplete(() {
      _released.remove(fade);
      fade.dispose();
      notifyListeners();
    });
    notifyListeners();
  }

  void cancel() {
    _active = null;
    _tip = null;
    notifyListeners();
  }

  void clear() {
    for (final fade in _released.keys) {
      fade.dispose();
    }
    _released.clear();
    cancel();
  }

  @override
  void dispose() {
    clear();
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
    for (final entry in trail._released.entries) {
      final opacity = 1 - const Interval(.6, 1).transform(entry.key.value);
      canvas.drawPath(
        entry.value.path!,
        line
          ..strokeWidth = entry.value.width / view.scale
          ..color = entry.value.color.withValues(alpha: opacity),
      );
    }
    if (trail._tip case final tip?) {
      final mark = trail._active!;
      final radius = mark.width * 2 / view.scale;
      if (mark.path case final path?) {
        canvas.drawPath(
          path,
          line
            ..strokeWidth = mark.width / view.scale
            ..color = mark.color,
        );
      }
      canvas.drawCircle(
        tip,
        radius * 2,
        Paint()..color = mark.color.withValues(alpha: .24),
      );
      canvas.drawCircle(tip, radius, Paint()..color = mark.color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LaserPainter old) =>
      old.view != view || old.pageId != pageId || old.trail != trail;
}
