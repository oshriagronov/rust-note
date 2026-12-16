import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../rendering/ink_path.dart';

/// Finds the dark glyph band nearest the contact on a rendered document page.
/// Requiring several separate glyph runs avoids snapping to rules and borders.
Future<ui.Rect?> snapDocumentLine(InkPath page, ui.Offset point) async {
  final codec = await ui.instantiateImageCodec(
    page.png!,
    targetWidth: 800,
    allowUpscaling: false,
  );
  try {
    final frame = await codec.getNextFrame();
    try {
      final image = frame.image;
      final bytes = await image.toByteData();
      if (bytes == null) return null;
      final w = image.width, h = image.height;
      final bounds = page.bounds;
      final x = ((point.dx - bounds.left) * w / bounds.width).round();
      final y = ((point.dy - bounds.top) * h / bounds.height).round();
      bool dark(int col, int row) {
        final i = (row * w + col) * 4;
        return bytes.getUint8(i + 3) > 160 &&
            bytes.getUint8(i) + bytes.getUint8(i + 1) + bytes.getUint8(i + 2) <
                440;
      }

      final searchLeft = math.max(0, x - 45);
      final searchRight = math.min(w, x + 46);
      bool hasGlyphs(int row) {
        var runs = 0;
        var previous = false;
        for (var col = searchLeft; col < searchRight; col++) {
          final current = dark(col, row);
          if (current && !previous) runs++;
          previous = current;
        }
        return runs >= 3;
      }

      var middle = -1;
      for (var d = 0; d <= 9 && middle < 0; d++) {
        for (final row in [y - d, y + d]) {
          if (row >= 0 && row < h && hasGlyphs(row)) {
            middle = row;
            break;
          }
        }
      }
      if (middle < 0) return null;
      var top = middle, bottom = middle;
      while (top > 0 && hasGlyphs(top - 1)) {
        top--;
      }
      while (bottom < h - 1 && hasGlyphs(bottom + 1)) {
        bottom++;
      }
      if (bottom - top > 30) return null;
      top = math.max(0, top - 1);
      bottom = math.min(h - 1, bottom + 1);
      var left = -1, right = -1, last = -100, glyphs = 0;
      ui.Rect? result;
      void check() {
        if (glyphs < 3 || x < left - 8 || x > right + 8) return;
        result = ui.Rect.fromLTRB(
          bounds.left + left * bounds.width / w,
          bounds.top + top * bounds.height / h,
          bounds.left + (right + 1) * bounds.width / w,
          bounds.top + (bottom + 1) * bounds.height / h,
        );
      }

      var previous = false;
      for (var col = 0; col < w; col++) {
        var occupied = false;
        for (var row = top; row <= bottom && !occupied; row++) {
          occupied = dark(col, row);
        }
        if (occupied) {
          if (col - last > 20) {
            check();
            left = col;
            glyphs = 0;
          }
          if (!previous) glyphs++;
          last = right = col;
        }
        previous = occupied;
      }
      check();
      return result;
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
