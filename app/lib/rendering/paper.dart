import 'dart:ui';

import '../bridge/generated/api.dart';

void paintPaper(Canvas canvas, Rect visible, PagePaper paper) {
  canvas.drawRect(visible, Paint()..color = const Color(0xfffffefa));
  final line = Paint()
    ..color = const Color(0xffd8dde9)
    ..strokeWidth = 0.9;
  const spacing = 32.0;
  if (paper != PagePaper.blank) {
    for (
      var y = (visible.top / spacing).ceil() * spacing;
      y < visible.bottom;
      y += spacing
    ) {
      canvas.drawLine(Offset(visible.left, y), Offset(visible.right, y), line);
    }
  }
  if (paper == PagePaper.grid) {
    for (
      var x = (visible.left / spacing).ceil() * spacing;
      x < visible.right;
      x += spacing
    ) {
      canvas.drawLine(Offset(x, visible.top), Offset(x, visible.bottom), line);
    }
  }
}
