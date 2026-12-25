part of 'editor_toolbar.dart';

class _ToolIcon extends StatelessWidget {
  const _ToolIcon(this.tool, this.ink);

  // Add photo is an action, not a persistent writing tool.
  final WritingTool? tool;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final outline = dark ? const Color(0xffececf6) : const Color(0xff232434);
    return CustomPaint(
      size: const Size.square(40),
      painter: _ToolPainter(
        tool,
        outline.withValues(alpha: IconTheme.of(context).color?.a ?? 1),
        ink,
      ),
    );
  }
}

class _ToolPainter extends CustomPainter {
  const _ToolPainter(this.tool, this.outline, this.ink);
  final WritingTool? tool;
  final Color outline;
  final Color? ink;

  @override
  bool shouldRepaint(_ToolPainter old) =>
      tool != old.tool || outline != old.outline || ink != old.ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40, size.height / 40);
    final color = ink;
    if (color != null && tool != null) {
      final accent =
          (color.computeLuminance() - outline.computeLuminance()).abs() > .65
          ? Color.lerp(color, outline, .4)!
          : color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(1, 0, 38, 38),
          const Radius.circular(9),
        ),
        Paint()..color = accent.withValues(alpha: .15),
      );
      canvas.drawLine(
        const Offset(9, 38.5),
        const Offset(31, 38.5),
        Paint()
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = accent,
      );
    }
    canvas.translate(20, 19);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.23
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = outline;

    switch (tool) {
      case null:
        if (color != null) {
          _fill(
            canvas,
            Path()..addOval(const Rect.fromLTRB(-12, -12, 12, 12)),
            color,
          );
          line.color = const Color(0xffc96008);
        }
        canvas.drawCircle(Offset.zero, 12, line);
        if (color != null) line.color = Colors.white;
        line.strokeWidth = 1.8;
        canvas.drawLine(const Offset(-5, 0), const Offset(5, 0), line);
        canvas.drawLine(const Offset(0, -5), const Offset(0, 5), line);
      case WritingTool.lasso:
        _lasso(canvas, line);
      case WritingTool.text:
        _text(canvas, line);
      default:
        canvas.rotate(-math.pi / 4);
        _instrument(canvas, line);
    }
    canvas.restore();
  }

  // A narrow reflected highlight and a shadow along the lower edge give
  // each barrel volume while keeping its middle band the chosen ink.
  void _fill(Canvas canvas, Path path, Color color) {
    final shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color.lerp(color, Colors.white, .18)!,
        Color.lerp(color, Colors.white, .47)!,
        color,
        color,
        Color.lerp(color, Colors.black, .26)!,
      ],
      stops: const [0, .18, .42, .68, 1],
    ).createShader(path.getBounds());
    canvas.drawPath(path, Paint()..shader = shader);
  }

  // All six tools share a horizontal axis, with the tip on the left.
  void _instrument(Canvas canvas, Paint line) {
    final color = ink;
    final edge = color == null ? outline : Color.lerp(color, outline, .64)!;
    void piece(Path path, [Color? pigment]) {
      if (color != null) _fill(canvas, path, pigment ?? color);
      canvas.drawPath(path, line..color = pigment == null ? edge : outline);
    }

    void seam(double x, double half) =>
        canvas.drawLine(Offset(x, -half), Offset(x, half), line);
    Path capsule(double left, double right, double half, double radius) =>
        Path()..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(left, -half, right, half),
            Radius.circular(radius),
          ),
        );
    const metal = Color(0xffe1e6f3);
    switch (tool) {
      case WritingTool.pen:
        piece(
          Path()
            ..moveTo(12, -3)
            ..lineTo(14, -3)
            ..arcToPoint(const Offset(14, 3), radius: const Radius.circular(3))
            ..lineTo(12, 3)
            ..close(),
        );
        piece(
          Path()
            ..moveTo(-17.5, 0)
            ..lineTo(-11, -3.4)
            ..lineTo(12, -3.4)
            ..lineTo(12, 3.4)
            ..lineTo(-11, 3.4)
            ..close(),
        );
        seam(-11, 3.4);
        seam(-1, 3.4);
        canvas.drawPath(
          Path()
            ..moveTo(-.5, -5.6)
            ..lineTo(9, -5.6)
            ..quadraticBezierTo(12, -5.6, 12, -3.4),
          line,
        );
        canvas.drawLine(const Offset(-17.5, 0), const Offset(-15, 0), line);
      case WritingTool.fountain:
        piece(
          Path()
            ..moveTo(-18, 0)
            ..lineTo(-9, -4.7)
            ..quadraticBezierTo(-6, -3, -4.5, -3)
            ..lineTo(-4.5, 3)
            ..quadraticBezierTo(-6, 3, -9, 4.7)
            ..close(),
          metal,
        );
        if (color != null) line.color = const Color(0xff25283c);
        canvas.drawLine(const Offset(-17, 0), const Offset(-10, 0), line);
        canvas.drawCircle(
          const Offset(-10, 0),
          1.25,
          Paint()..color = line.color,
        );
        piece(
          Path()
            ..moveTo(-1.5, -3.8)
            ..cubicTo(4, -5, 17, -4.5, 17, 0)
            ..cubicTo(17, 4.5, 4, 5, -1.5, 3.8)
            ..close(),
        );
        piece(capsule(-4.5, -1.5, 4.6, 1.4), metal);
      case WritingTool.pencil:
        piece(
          Path()
            ..moveTo(-18, 0)
            ..lineTo(-10, -4.5)
            ..lineTo(-10, 4.5)
            ..close(),
          const Color(0xffffd397),
        );
        canvas.drawPath(
          Path()
            ..moveTo(-18, 0)
            ..lineTo(-14, -2)
            ..lineTo(-14, 2)
            ..close(),
          Paint()..color = edge,
        );
        piece(
          Path()
            ..moveTo(-10, -4.5)
            ..lineTo(8, -4.5)
            ..lineTo(8, 4.5)
            ..lineTo(-10, 4.5)
            ..lineTo(-9, 1.5)
            ..lineTo(-10, 0)
            ..lineTo(-9, -1.5)
            ..close(),
        );
        if (color == null) {
          for (final y in [-1.5, 1.5]) {
            canvas.drawLine(Offset(-9, y), Offset(8, y), line..strokeWidth = 1);
          }
          line.strokeWidth = 1.23;
        }
        piece(
          Path()
            ..moveTo(11, -4.5)
            ..lineTo(13, -4.5)
            ..quadraticBezierTo(17, -4.5, 17, 0)
            ..quadraticBezierTo(17, 4.5, 13, 4.5)
            ..lineTo(11, 4.5)
            ..close(),
        );
        piece(capsule(8, 11, 4.5, .4), metal);
      case WritingTool.highlighter:
        piece(
          Path()
            ..moveTo(-17, -2.3)
            ..lineTo(-12, -2.3)
            ..lineTo(-12, 2.3)
            ..lineTo(-15, 2.3)
            ..close(),
        );
        piece(
          Path()
            ..moveTo(-13, -2.5)
            ..quadraticBezierTo(-10, -3, -8, -6)
            ..lineTo(-8, 6)
            ..quadraticBezierTo(-10, 3, -13, 2.5)
            ..close(),
          const Color(0xff323441),
        );
        piece(
          Path()
            ..moveTo(-8, -6)
            ..lineTo(12, -6)
            ..quadraticBezierTo(15, -6, 15, -3)
            ..lineTo(15, 3)
            ..quadraticBezierTo(15, 6, 12, 6)
            ..lineTo(-8, 6)
            ..close(),
        );
      case WritingTool.eraser:
        piece(capsule(-14, 14, 7, 3.4), metal);
        piece(
          Path()
            ..moveTo(-3, -7)
            ..lineTo(10, -7)
            ..quadraticBezierTo(14, -7, 14, -3)
            ..lineTo(14, 3)
            ..quadraticBezierTo(14, 7, 10, 7)
            ..lineTo(-3, 7)
            ..close(),
        );
        canvas.drawLine(const Offset(-3, 4.5), const Offset(8, 4.5), line);
        canvas.drawLine(
          const Offset(-12, 6.5),
          const Offset(-4, 14.5),
          line..color = outline,
        );
      case WritingTool.laser:
        piece(capsule(-17, 2, 4, 3.7));
        seam(-2, 3.9);
        canvas.drawCircle(
          const Offset(-5, 0),
          1.1,
          Paint()..color = color == null ? outline : Colors.white,
        );
        line.color = color ?? outline;
        canvas.drawLine(const Offset(2, 0), const Offset(8, 0), line);
        canvas.translate(11, 0);
        for (var i = 0; i < 7; i++) {
          canvas.rotate(math.pi / 4);
          canvas.drawLine(
            const Offset(3, 0),
            Offset(i.isEven ? 5.2 : 6.5, 0),
            line,
          );
        }
      default:
        break;
    }
  }

  void _lasso(Canvas canvas, Paint line) {
    final rope = Path()
      ..moveTo(-9, 3)
      ..cubicTo(-19, -9, 1, -16, 10, -10)
      ..cubicTo(19, -3, 9, 6, -9, 3)
      ..cubicTo(-15, 17, -5, 13, 2, 10)
      ..quadraticBezierTo(9, 7, 12, 11);
    const knot = Offset(-9, 3);
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(const Rect.fromLTRB(-16, -16, 16, 16))
        ..addOval(Rect.fromCircle(center: knot, radius: 2.3)),
    );
    for (final curve in rope.computeMetrics()) {
      for (double start = 0; start < curve.length; start += 5) {
        canvas.drawPath(curve.extractPath(start, start + 2.4), line);
      }
    }
    canvas.restore();
    canvas.drawCircle(knot, 2.3, line);
  }

  void _text(Canvas canvas, Paint line) {
    canvas.drawPath(
      Path()
        ..moveTo(-13, -10)
        ..lineTo(3, -10)
        ..lineTo(3, -4)
        ..lineTo(0, -4)
        ..lineTo(0, -7)
        ..lineTo(-3, -7)
        ..lineTo(-3, 7)
        ..lineTo(-1, 7)
        ..lineTo(-1, 10)
        ..lineTo(-9, 10)
        ..lineTo(-9, 7)
        ..lineTo(-7, 7)
        ..lineTo(-7, -7)
        ..lineTo(-10, -7)
        ..lineTo(-10, -4)
        ..lineTo(-13, -4)
        ..close(),
      line,
    );
    canvas.drawPath(
      Path()
        ..moveTo(6, -4)
        ..lineTo(9, -4)
        ..lineTo(9, -1)
        ..lineTo(12, -1)
        ..lineTo(12, 2)
        ..lineTo(9, 2)
        ..lineTo(9, 6)
        ..quadraticBezierTo(9, 8, 12, 7)
        ..lineTo(12, 10)
        ..quadraticBezierTo(6, 11, 6, 6)
        ..lineTo(6, 2)
        ..lineTo(4, 2)
        ..lineTo(4, -1)
        ..lineTo(6, -1)
        ..close(),
      line,
    );
  }
}
