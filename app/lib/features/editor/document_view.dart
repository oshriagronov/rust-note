import 'dart:math' as math;

import 'package:flutter/rendering.dart';

class DocumentLayout {
  DocumentLayout(this.pages, {this.infiniteCanvas = false, this.topInset = 0}) {
    var bottom = 0.0;
    var widest = 0.0;
    for (final page in pages) {
      tops.add(bottom);
      bottom += page.height + 16;
      widest = math.max(widest, page.width);
    }
    size = Size(widest, bottom - 16);
  }

  final bool infiniteCanvas;
  final List<Size> pages;
  final List<double> tops = [];
  late final Size size;

  // Measured in screen pixels, independent of document zoom.
  final double topInset;

  Rect writingArea(Size viewport) => Rect.fromLTWH(
    0,
    topInset,
    viewport.width,
    math.max(1, viewport.height - topInset),
  );

  double fullScale(Size viewport, int index) => infiniteCanvas
      ? 1.0
      : math.max(
          viewport.width / size.width,
          viewport.height / pages[index].height,
        );

  double left(int index) => (size.width - pages[index].width) / 2;
}

class DocumentView {
  const DocumentView(
    this.layout,
    this.viewport,
    this.scale,
    this.offset, {
    this.content,
  });

  factory DocumentView.open(
    DocumentLayout layout,
    Size viewport,
    int index, {
    Rect? content,
  }) {
    if (layout.infiniteCanvas) {
      final center = content?.center ?? layout.size.center(Offset.zero);
      final scale = math.min(
        1.0,
        _fitScale(layout.writingArea(viewport).size, content),
      );
      return DocumentView(
        layout,
        viewport,
        scale,
        Offset.zero,
        content: content,
      )._constrain(scale, layout.writingArea(viewport).center - center * scale);
    }
    final scale = layout.fullScale(viewport, index);
    return DocumentView(
      layout,
      viewport,
      scale,
      Offset((viewport.width - layout.size.width * scale) / 2, 0),
    ).jumpTo(index);
  }

  final DocumentLayout layout;
  final Size viewport;
  final double scale;
  final Offset offset;
  final Rect? content;

  static double _fitScale(Size viewport, Rect? content) {
    if (content == null) return 1;
    final area = content.inflate(96);
    return math.min(viewport.width / area.width, viewport.height / area.height);
  }

  double get _canvasMinimum =>
      math.min(.5, _fitScale(layout.writingArea(viewport).size, content));

  DocumentView withContent(Rect? bounds) {
    if (bounds == content) return this;
    return DocumentView(
      layout,
      viewport,
      scale,
      offset,
      content: bounds,
    ).resizeCanvas(viewport);
  }

  PaperViewport pageAt(int index) => (
    page: layout.pages[index],
    viewport: viewport,
    scale: scale,
    offset: offset + Offset(layout.left(index), layout.tops[index]) * scale,
  );

  Iterable<int> get visible sync* {
    final top = -offset.dy / scale;
    final bottom = (viewport.height - offset.dy) / scale;
    // Find the first sheet whose bottom is below the viewport's top.
    var low = 0, high = layout.pages.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (layout.tops[mid] + layout.pages[mid].height <= top) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < layout.pages.length && layout.tops[i] < bottom; i++) {
      yield i;
    }
  }

  // A two-page lead in both directions lets a reverse drag reuse the
  // previous two sheets. Prioritize immediate neighbors on cold opens.
  Iterable<int> inkWindow(int center) sync* {
    yield center;
    for (var distance = 1; distance <= 2; distance++) {
      if (center + distance < layout.pages.length) yield center + distance;
      if (center >= distance) yield center - distance;
    }
  }

  int get primary {
    final center = layout.writingArea(viewport).center;
    var best = 0;
    var distance = double.infinity;
    final candidates = visible.toList();
    for (final index
        in candidates.isEmpty ? layout.pages.asMap().keys : candidates) {
      final rect = pageAt(index).screenRect;
      final gap = math.max(rect.top - center.dy, center.dy - rect.bottom);
      if (gap < distance) {
        best = index;
        distance = gap;
      }
    }
    return best;
  }

  DocumentView resizeCanvas(Size size, {DocumentLayout? updated}) {
    final center = pageAt(0).toPage(layout.writingArea(viewport).center);
    final nextLayout = updated ?? layout;
    final zoom = math.max(
      scale,
      math.min(.5, _fitScale(nextLayout.writingArea(size).size, content)),
    );
    return DocumentView(
      nextLayout,
      size,
      zoom,
      Offset.zero,
      content: content,
    )._constrain(zoom, nextLayout.writingArea(size).center - center * zoom);
  }

  DocumentView jumpTo(int index) => _constrain(
    scale,
    Offset(offset.dx, layout.topInset - layout.tops[index] * scale),
  );

  DocumentView withLayout(DocumentLayout updated) =>
      DocumentView(updated, viewport, scale, offset)._constrain(scale, offset);

  DocumentView zoomAndPan(Offset from, Offset to, double factor, int index) {
    final widthFit = viewport.width / layout.size.width;
    final heightFit = viewport.height / layout.pages[index].height;
    // Keep the center on the first/last sheet at either end of the scroll.
    final minimum = math.min(
      widthFit,
      layout.pages.length > 1 ? heightFit / 1.8 : heightFit,
    );
    final zoom = factor == 1
        ? scale
        : (scale * factor)
              .clamp(
                layout.infiniteCanvas ? _canvasMinimum : minimum,
                layout.infiniteCanvas ? 8.0 : math.max(widthFit, heightFit) * 5,
              )
              .toDouble();
    return _constrain(zoom, to - (from - offset) * (zoom / scale));
  }

  DocumentView _constrain(double zoom, Offset proposed) {
    double constrain(double origin, double extent) =>
        extent >= 0 ? extent / 2 : origin.clamp(extent, 0.0);
    final area = layout.writingArea(viewport);
    final origin = area.topLeft;
    proposed -= origin;
    if (layout.infiniteCanvas) {
      // Let the user extend the drawing while keeping the nearest edge of
      // its bounds at least a tenth of a screen inside the viewport.
      final bounds =
          content ??
          Rect.fromCenter(
            center: layout.size.center(Offset.zero),
            width: 0,
            height: 0,
          );
      double limit(double origin, double low, double high, double extent) {
        final margin = extent * .1;
        return origin.clamp(margin - high * zoom, extent - margin - low * zoom);
      }

      proposed = Offset(
        limit(proposed.dx, bounds.left, bounds.right, area.width),
        limit(proposed.dy, bounds.top, bounds.bottom, area.height),
      );
    }
    final next =
        origin +
        Offset(
          constrain(proposed.dx, area.width - layout.size.width * zoom),
          constrain(proposed.dy, area.height - layout.size.height * zoom),
        );
    if (next == offset && zoom == scale) return this;
    return DocumentView(layout, viewport, zoom, next, content: content);
  }
}

typedef PaperViewport = ({
  Size page,
  Size viewport,
  double scale,
  Offset offset,
});

extension PageCoordinates on PaperViewport {
  Offset toPage(Offset point) => (point - offset) / scale;
  Offset toScreen(Offset point) => point * scale + offset;

  Rect get screenRect => offset & (page * scale);

  Rect get visiblePage =>
      (toPage(Offset.zero) & (viewport / scale)).intersect(Offset.zero & page);

  void apply(Canvas canvas) {
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);
    canvas.clipRect(Offset.zero & page);
  }
}
