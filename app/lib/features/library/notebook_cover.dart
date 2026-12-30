import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';

/// A plain color binds the first-page preview. Artwork replaces only its face.
class NotebookCoverView extends StatelessWidget {
  const NotebookCoverView({required this.cover, this.page, super.key});

  final NotebookCover cover;
  final Widget? page;

  @override
  Widget build(BuildContext context) {
    final color = Color(0xff000000 | cover.rgb);
    final photo = cover.photo;
    return ClipRect(
      child: ColoredBox(
        color: color,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (photo != null)
              Image.memory(
                photo,
                fit: BoxFit.cover,
                cacheWidth: 384,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.broken_image_outlined),
              )
            else if (cover.pattern != 0)
              CustomPaint(painter: _Artwork(cover.pattern, color))
            else
              page ?? const ColoredBox(color: Color(0xfffaf9f5)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: .09,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    border: const BorderDirectional(
                      end: BorderSide(color: Colors.black26),
                    ),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Artwork extends CustomPainter {
  const _Artwork(this.pattern, this.color);
  final int pattern;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = math.max(size.shortestSide / 9, 3.0);
    final ink = color.computeLuminance() > .42 ? Colors.black : Colors.white;
    final pen = Paint()
      ..color = ink.withValues(alpha: .42)
      ..strokeWidth = step * .075;
    final w = size.width;
    final h = size.height;
    switch (pattern) {
      case 1: // Horizontal rules
      case 2: // Graph paper
        for (double y = step / 2; y < h; y += step) {
          canvas.drawLine(Offset(0, y), Offset(w, y), pen);
        }
        if (pattern == 2) {
          for (double x = step / 2; x < w; x += step) {
            canvas.drawLine(Offset(x, 0), Offset(x, h), pen);
          }
        }
      case 3:
        for (double y = step / 2; y < h; y += step) {
          for (double x = step / 2; x < w; x += step) {
            canvas.drawCircle(Offset(x, y), step * .12, pen);
          }
        }
      case 4:
        pen.strokeWidth = step * .48;
        for (double x = -h; x < w; x += step * 1.6) {
          canvas.drawLine(Offset(x, h), Offset(x + h, 0), pen);
        }
      case 5:
        pen.style = PaintingStyle.stroke;
        pen.strokeWidth = step * .23;
        for (double r = step; r < w + h; r += step) {
          canvas.drawCircle(Offset(w * .76, h * .35), r, pen);
        }
      case 6:
        for (double y = 0; y < h + step; y += step) {
          final wave = Path()..moveTo(0, y);
          for (double x = 0; x < w; x += step * 4) {
            wave.relativeCubicTo(step, -step, 3 * step, step, 4 * step, 0);
          }
          canvas.drawPath(wave, pen..style = PaintingStyle.stroke);
        }
      case 7:
        canvas.drawCircle(Offset(w * .7, h * .28), step * 1.35, pen);
        canvas.drawPath(
          Path()
            ..moveTo(0, h)
            ..lineTo(w * .38, h * .32)
            ..lineTo(w * .62, h * .7)
            ..lineTo(w * .85, h * .48)
            ..lineTo(w, h * .66)
            ..lineTo(w, h)
            ..close(),
          pen,
        );
      case 8:
        pen.style = PaintingStyle.stroke;
        pen.strokeWidth = step * .18;
        canvas.drawRect(Rect.fromLTRB(w * .19, h * .1, w * .9, h * .9), pen);
        canvas.drawRect(Rect.fromLTRB(w * .24, h * .15, w * .85, h * .85), pen);
    }
  }

  @override
  bool shouldRepaint(_Artwork old) =>
      old.pattern != pattern || old.color != color;
}
