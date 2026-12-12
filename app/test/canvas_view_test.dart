import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/features/editor/document_view.dart';

void main() {
  final layout = DocumentLayout(const [
    Size.square(32768),
  ], infiniteCanvas: true);
  const landscape = Size(1200, 800);
  const portrait = Size(800, 1200);
  const anchor = Offset(840, 350);
  test('canvas zoom follows the pinch and rotation preserves the focus', () {
    final view = DocumentView.open(layout, landscape, 0);
    expect(
      view.pageAt(0).toPage(const Offset(600, 400)),
      const Offset(16384, 16384),
    );
    final zoom = view.zoomAndPan(anchor, anchor, 100, 0);
    expect(zoom.scale, 8);
    expect(zoom.pageAt(0).toPage(anchor), view.pageAt(0).toPage(anchor));
    final rotated = zoom.resizeCanvas(portrait);
    expect(
      rotated.pageAt(0).visiblePage.center,
      zoom.pageAt(0).visiblePage.center,
    );
    final overview = rotated.zoomAndPan(anchor, anchor, .00001, 0);
    expect(overview.scale, 800 / 32768);
    expect(overview.pageAt(0).visiblePage, Offset.zero & layout.size);
  });

  test('fit frames distant marks and clamps the view at edges', () {
    for (final size in [portrait, landscape]) {
      for (final rect in const [
        Rect.fromLTRB(0, 0, 32768, 32768),
        Rect.fromLTRB(32000, 32, 32100, 132),
        Rect.fromLTRB(200, 31000, 250, 31500),
      ]) {
        final view = DocumentView.open(layout, size, 0, content: rect);
        expect(view.pageAt(0).visiblePage.intersect(rect), rect);
        expect(view.scale, lessThanOrEqualTo(1));
      }
    }
  });
}
