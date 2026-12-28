import 'dart:ui';

import '../bridge/generated/api.dart';

double paperLineSpacing(PagePaper paper) =>
    paper == PagePaper.denseGrid ? 16 : 32;

void paintPaper(Canvas canvas, Rect visible, PagePaper paper, {int? rgb}) {
  canvas.drawRect(
    visible,
    Paint()..color = Color(0xff000000 | (rgb ?? 0xfffefa)),
  );
  final line = Paint()
    ..color = const Color(0xffd8dde9)
    ..strokeWidth = 0.9;
  if (paper == PagePaper.dots) {
    line
      ..color = const Color(0xff9aa6c0)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    // Include partially visible dots when panning past the viewport edge.
    final bounds = visible.inflate(1.5);
    double first(double start) => ((start - 16) / 32).ceil() * 32.0 + 16;
    final row = [
      for (var x = first(bounds.left); x < bounds.right; x += 32) Offset(x, 0),
    ];
    canvas.save();
    canvas.translate(0, first(bounds.top));
    for (var y = first(bounds.top); y < bounds.bottom; y += 32) {
      canvas.drawPoints(PointMode.points, row, line);
      canvas.translate(0, 32);
    }
    canvas.restore();
    return;
  }
  final spacing = paperLineSpacing(paper);
  if (paper != PagePaper.blank) {
    for (
      var y = (visible.top / spacing).ceil() * spacing;
      y < visible.bottom;
      y += spacing
    ) {
      canvas.drawLine(Offset(visible.left, y), Offset(visible.right, y), line);
    }
  }
  if (paper == PagePaper.grid || paper == PagePaper.denseGrid) {
    for (
      var x = (visible.left / spacing).ceil() * spacing;
      x < visible.right;
      x += spacing
    ) {
      canvas.drawLine(Offset(x, visible.top), Offset(x, visible.bottom), line);
    }
  }
}
