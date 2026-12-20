import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../bridge/generated/api.dart';
import 'artwork_images.dart';
import 'ink_path.dart';
import 'page_image.dart';
import 'paper.dart';

/// Both grids paint the complete page using the editor's ink and paper paths.
class PageThumbnail extends StatefulWidget {
  const PageThumbnail({
    required this.size,
    required this.paper,
    required this.paperRgb,
    required this.strokes,
    this.infiniteCanvas = false,
    super.key,
  });

  final Size size;
  final PagePaper paper;
  final int? paperRgb;
  final List<RenderedStroke> strokes;
  final bool infiniteCanvas;

  @override
  State<PageThumbnail> createState() => _PageThumbnailState();
}

class _PageThumbnailState extends State<PageThumbnail> {
  late List<InkPath> marks = widget.strokes.map(InkPath.committed).toList();

  @override
  void didUpdateWidget(PageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.strokes != oldWidget.strokes) {
      marks = widget.strokes.map(InkPath.committed).toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final area = widget.infiniteCanvas
        ? drawingBounds(widget.size, marks)
        : Offset.zero & widget.size;
    return ArtworkImages(
      key: ObjectKey(marks),
      marks: marks,
      builder: (images) => CustomPaint(
        painter: _ThumbnailPainter(
          area,
          widget.paper,
          widget.paperRgb,
          marks,
          images,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ThumbnailPainter extends CustomPainter {
  _ThumbnailPainter(this.area, this.paper, this.rgb, this.marks, this.images);

  final Rect area;
  final PagePaper paper;
  final int? rgb;
  final List<InkPath> marks;
  final Map<int, ui.Image> images;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / area.width, size.height / area.height);
    canvas.save();
    canvas.translate(
      size.width / 2 - area.center.dx * scale,
      size.height / 2 - area.center.dy * scale,
    );
    canvas.scale(scale);
    canvas.clipRect(area);
    paintPaper(canvas, area, paper, rgb: rgb);
    for (final mark in marks) {
      mark.draw(canvas, images);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailPainter old) =>
      old.area != area ||
      old.paper != paper ||
      old.rgb != rgb ||
      old.marks != marks ||
      old.images != images;
}
