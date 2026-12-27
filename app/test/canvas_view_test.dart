import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/features/editor/document_view.dart';

void main() {
  final layout = DocumentLayout(const [
    Size.square(32768),
  ], infiniteCanvas: true);
  const landscape = Size(1200, 800);
  const portrait = Size(800, 1200);
  const anchor = Offset(630, 370);
  test(
    'visible pages and ink window follow mixed sheet sizes at every depth',
    () {
      final book = DocumentLayout([
        for (var i = 0; i < 256; i++) Size(768, i.isEven ? 1024 : 650),
      ]);
      for (var i = 0; i < book.pages.length; i++) {
        final view = DocumentView(book, landscape, 1, Offset(0, -book.tops[i]));
        expect(view.visible, [i, if (i.isOdd && i < 255) i + 1]);
        expect(view.primary, i);
        final window = view.inkWindow(i).toSet();
        expect(window, {
          for (var j = 0; j < book.pages.length; j++)
            if ((i - j).abs() <= 2) j,
        });
      }
    },
  );

  test('zoomed-out notebooks keep both end sheets reachable', () {
    const page = Size(768, 1024);
    for (final size in [portrait, landscape]) {
      final center = size.center(Offset.zero);
      DocumentView overview(int count) => DocumentView.open(
        DocumentLayout(List.filled(count, page)),
        size,
        0,
      ).zoomAndPan(center, center, .01, 0);

      final single = overview(1);
      expect(single.pageAt(0).visiblePage, Offset.zero & page);
      final first = overview(12);
      expect(first.scale, lessThan(single.scale));
      expect(first.visible, [0, 1]);
      expect(first.primary, 0);
      final last = first.zoomAndPan(
        Offset.zero,
        const Offset(0, -100000),
        1,
        0,
      );
      expect(last.visible, [10, 11]);
      expect(last.primary, 11);
    }
  });

  test('page openings and scroll limits use a screen-sized toolbar gap', () {
    final book = DocumentLayout(
      List.filled(3, const Size(768, 1024)),
      topInset: 68,
    );
    final first = DocumentView.open(book, landscape, 0);
    expect(first.pageAt(0).screenRect.top, 68);
    final next = first.jumpTo(1);
    expect(next.pageAt(1).screenRect.top, 68);
    expect(next.primary, 1);
    final anchor = const Offset(600, 100);
    final zoomed = next.zoomAndPan(anchor, anchor, 2, 1);
    expect(zoomed.pageAt(1).toPage(anchor), next.pageAt(1).toPage(anchor));
    final back = zoomed.zoomAndPan(Offset.zero, const Offset(0, 100000), 1, 1);
    expect(back.pageAt(0).screenRect.top, 68);
    final end = back.zoomAndPan(Offset.zero, const Offset(0, -100000), 1, 0);
    expect(end.pageAt(2).screenRect.bottom, landscape.height);
  });

  test('canvas opens and rotates around the area below the toolbar', () {
    final canvas = DocumentLayout(
      layout.pages,
      infiniteCanvas: true,
      topInset: 68,
    );
    final blank = DocumentView.open(canvas, landscape, 0);
    expect(
      blank.pageAt(0).toScreen(const Offset(16384, 16384)),
      const Offset(600, 434),
    );
    const marks = Rect.fromLTRB(100, 200, 500, 2000);
    final reopened = DocumentView.open(canvas, landscape, 0, content: marks);
    expect(reopened.pageAt(0).toScreen(marks.topLeft).dy, greaterThan(68));
    expect(reopened.pageAt(0).toScreen(marks.bottomRight).dy, lessThan(800));
    final wrapped = DocumentLayout(
      layout.pages,
      infiniteCanvas: true,
      topInset: 122,
    );
    final rotated = reopened.resizeCanvas(portrait, updated: wrapped);
    expect(rotated.pageAt(0).toScreen(marks.center).dy, closeTo(661, .001));
  });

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
    expect(overview.scale, .5);
    expect(
      overview.pageAt(0).visiblePage.contains(const Offset(16384, 16384)),
      isTrue,
    );
  });

  test(
    'pan and minimum zoom expand with the drawing and shrink after undo',
    () {
      const center = Offset(600, 400);
      const small = Rect.fromLTRB(16200, 16200, 16400, 16400);
      const wide = Rect.fromLTRB(2000, 16000, 30000, 17000);
      final page = DocumentView.open(layout, landscape, 0, content: small);
      for (final sign in [-1.0, 1.0]) {
        final far = page.zoomAndPan(center, Offset(1e6, 1e6) * sign, 1, 0);
        expect(far.pageAt(0).visiblePage.overlaps(small), isTrue);
      }
      final big = page.withContent(wide).zoomAndPan(center, center, .0001, 0);
      expect(big.scale, closeTo(1200 / (wide.width + 192), 1e-9));
      final reduced = big.withContent(small);
      expect(reduced.scale, .5);
      expect(reduced.pageAt(0).visiblePage.overlaps(small), isTrue);
    },
  );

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
