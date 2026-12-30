import 'package:material_ui/material_ui.dart';

enum MenuGlyph {
  paste,
  files,
  photos,
  camera,
  addPage,
  duplicate,
  movePage,
  template,
  clear,
  rename,
  move,
  favorite,
  unfavorite,
  delete,
  createFolder,
  edit,
  importFile,
  canvas,
  notebook,
}

class MenuActionIcon extends StatelessWidget {
  const MenuActionIcon(this.glyph, this.color, {super.key});
  final MenuGlyph glyph;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(22), painter: _Outline(glyph, color));
}

class _Outline extends CustomPainter {
  const _Outline(this.glyph, this.color);
  final MenuGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void line(double x, double y, double endX, double endY) =>
        canvas.drawLine(Offset(x, y), Offset(endX, endY), stroke);
    void box(Rect rect) => canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(2)),
      stroke,
    );
    switch (glyph) {
      case MenuGlyph.paste:
        box(const Rect.fromLTRB(3, 4, 19, 21));
        box(const Rect.fromLTRB(8, 1, 14, 6));
        line(7, 11, 15, 11);
        line(7, 15, 12, 15);
      case MenuGlyph.photos:
        box(const Rect.fromLTRB(1, 2, 21, 20));
        canvas.drawCircle(const Offset(7, 8), 2, stroke);
        line(3, 19, 14, 9);
        line(14, 9, 21, 16);
      case MenuGlyph.camera:
        canvas.drawPath(
          Path()
            ..moveTo(3, 6)
            ..lineTo(6, 6)
            ..lineTo(8, 3)
            ..lineTo(14, 3)
            ..lineTo(16, 6)
            ..lineTo(19, 6)
            ..quadraticBezierTo(21, 6, 21, 8)
            ..lineTo(21, 17)
            ..quadraticBezierTo(21, 19, 19, 19)
            ..lineTo(3, 19)
            ..quadraticBezierTo(1, 19, 1, 17)
            ..lineTo(1, 8)
            ..quadraticBezierTo(1, 6, 3, 6),
          stroke,
        );
        canvas.drawCircle(const Offset(11, 12), 4, stroke);
      case MenuGlyph.addPage:
        box(const Rect.fromLTRB(3, 1, 19, 21));
        line(7, 11, 15, 11);
        line(11, 7, 11, 15);
      case MenuGlyph.duplicate:
        box(const Rect.fromLTRB(7, 7, 21, 21));
        canvas.drawPath(
          Path()
            ..moveTo(15, 3)
            ..quadraticBezierTo(15, 1, 13, 1)
            ..lineTo(3, 1)
            ..quadraticBezierTo(1, 1, 1, 3)
            ..lineTo(1, 13)
            ..quadraticBezierTo(1, 15, 3, 15),
          stroke,
        );
      case MenuGlyph.movePage:
        line(6, 2, 6, 19);
        line(2, 6, 6, 2);
        line(10, 6, 6, 2);
        line(16, 3, 16, 20);
        line(12, 16, 16, 20);
        line(20, 16, 16, 20);
      case MenuGlyph.template:
        box(const Rect.fromLTRB(3, 1, 19, 21));
        line(3, 7, 19, 7);
        line(9, 7, 9, 21);
      case MenuGlyph.clear:
        canvas.drawPath(
          Path()
            ..moveTo(1, 14)
            ..lineTo(13, 2)
            ..lineTo(21, 10)
            ..lineTo(11, 20)
            ..lineTo(7, 20)
            ..close(),
          stroke,
        );
        line(6, 9, 14, 17);
        line(11, 20, 21, 20);
      case MenuGlyph.rename:
        canvas.drawPath(
          Path()
            ..moveTo(2, 19)
            ..lineTo(3, 15)
            ..lineTo(15, 3)
            ..cubicTo(18, 0, 21, 3, 18, 6)
            ..lineTo(6, 18)
            ..close(),
          stroke,
        );
        line(11, 19, 20, 19);
      case MenuGlyph.files:
      case MenuGlyph.move:
      case MenuGlyph.createFolder:
        canvas.drawPath(
          Path()
            ..moveTo(3, 3)
            ..lineTo(8, 3)
            ..lineTo(11, 6)
            ..lineTo(19, 6)
            ..quadraticBezierTo(21, 6, 21, 8)
            ..lineTo(21, 17)
            ..quadraticBezierTo(21, 19, 19, 19)
            ..lineTo(3, 19)
            ..quadraticBezierTo(1, 19, 1, 17)
            ..lineTo(1, 5)
            ..quadraticBezierTo(1, 3, 3, 3),
          stroke,
        );
        if (glyph == MenuGlyph.files) break;
        line(11, 9.5, 11, 15.5);
        if (glyph == MenuGlyph.move) {
          line(8, 12.5, 11, 9.5);
          line(14, 12.5, 11, 9.5);
        } else {
          line(8, 12.5, 14, 12.5);
        }
      case MenuGlyph.favorite:
      case MenuGlyph.unfavorite:
        final star = Path()
          ..moveTo(11, 1)
          ..lineTo(14, 7.5)
          ..lineTo(21, 8.5)
          ..lineTo(16, 13.5)
          ..lineTo(17, 20.5)
          ..lineTo(11, 17)
          ..lineTo(5, 20.5)
          ..lineTo(6, 13.5)
          ..lineTo(1, 8.5)
          ..lineTo(8, 7.5)
          ..close();
        if (glyph == MenuGlyph.unfavorite) stroke.style = PaintingStyle.fill;
        canvas.drawPath(star, stroke);
      case MenuGlyph.delete:
        box(const Rect.fromLTRB(4, 5, 18, 21));
        line(2, 5, 20, 5);
        canvas.drawPath(
          Path()
            ..moveTo(7, 5)
            ..lineTo(7, 3)
            ..quadraticBezierTo(7, 1, 9, 1)
            ..lineTo(13, 1)
            ..quadraticBezierTo(15, 1, 15, 3)
            ..lineTo(15, 5),
          stroke,
        );
      case MenuGlyph.edit:
        for (final (x, y) in [(4.0, 7.0), (11.0, 15.0), (18.0, 9.0)]) {
          line(x, 2, x, y - 2);
          canvas.drawCircle(Offset(x, y), 2, stroke);
          line(x, y + 2, x, 20);
        }
      case MenuGlyph.importFile:
        line(11, 1, 11, 14);
        line(6, 9, 11, 14);
        line(16, 9, 11, 14);
        canvas.drawPath(
          Path()
            ..moveTo(2, 14)
            ..lineTo(2, 18)
            ..quadraticBezierTo(2, 20, 4, 20)
            ..lineTo(18, 20)
            ..quadraticBezierTo(20, 20, 20, 18)
            ..lineTo(20, 14),
          stroke,
        );
      case MenuGlyph.canvas:
        canvas.drawPath(
          Path()
            ..moveTo(11, 11)
            ..cubicTo(24, -8, 24, 30, 11, 11)
            ..cubicTo(-2, -8, -2, 30, 11, 11),
          stroke,
        );
      case MenuGlyph.notebook:
        box(const Rect.fromLTRB(4, 1, 19, 21));
        for (final y in [6.0, 11.0, 16.0]) {
          line(2, y, 6, y);
        }
        line(10, 6, 15, 6);
    }
  }

  @override
  bool shouldRepaint(_Outline old) => old.glyph != glyph || old.color != color;
}
