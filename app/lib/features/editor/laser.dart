import 'package:flutter/widgets.dart';

import 'document_view.dart';

/// Page-space presentation marks never enter the editor's stroke queue.
class LaserTrail extends ChangeNotifier {
  LaserTrail(this.vsync);
  final TickerProvider vsync;
  final _released = <AnimationController, Path>{};
  Path? _active;
  Offset? _tip;
  int? _pageId;

  bool start(int pageId, Offset point) {
    if (_pageId != pageId) clear();
    _pageId = pageId;
    _active = Path()..moveTo(point.dx, point.dy);
    _tip = point;
    notifyListeners();
    return true;
  }

  void move(Offset point) {
    _active!.lineTo(point.dx, point.dy);
    _tip = point;
    notifyListeners();
  }

  void finish(Offset point) {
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
    const red = Color(0xffff172a);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3 / view.scale;
    for (final entry in trail._released.entries) {
      final opacity = 1 - const Interval(.6, 1).transform(entry.key.value);
      canvas.drawPath(
        entry.value,
        line..color = red.withValues(alpha: opacity),
      );
    }
    if (trail._tip case final tip?) {
      canvas.drawPath(trail._active!, line..color = red);
      canvas.drawCircle(
        tip,
        12 / view.scale,
        Paint()..color = red.withValues(alpha: .24),
      );
      canvas.drawCircle(tip, 6 / view.scale, Paint()..color = red);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LaserPainter old) =>
      old.view != view || old.pageId != pageId || old.trail != trail;
}
