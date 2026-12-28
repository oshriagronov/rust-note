import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../bridge/generated/api.dart';
import 'ink_path.dart';
import 'paper.dart';

// Keep the paper phase and one grid interval of padding, as in canvas PDFs.
Rect drawingBounds(Size size, List<InkPath> marks) {
  if (marks.isEmpty) return const Rect.fromLTWH(0, 0, 768, 1024);
  final bounds = marks
      .map((mark) => mark.bounds)
      .reduce((a, b) => a.expandToInclude(b));
  double start(double v) => (v / 32).floor() * 32.0 - 32;
  double end(double v) => (v / 32).ceil() * 32.0 + 32;
  return Rect.fromLTRB(
    start(bounds.left),
    start(bounds.top),
    end(bounds.right),
    end(bounds.bottom),
  ).intersect(Offset.zero & size);
}

/// Render committed artwork independently of the viewport, selection and tool overlays.
Future<Uint8List> renderPageImage({
  required Size size,
  required PagePaper paper,
  int? paperRgb,
  required List<InkPath> marks,
  required bool infiniteCanvas,
  required bool jpeg,
}) async {
  final bounds = infiniteCanvas
      ? drawingBounds(size, marks)
      : Offset.zero & size;
  final scale = math.min(2.0, 3072 / bounds.longestSide);
  final width = (bounds.width * scale).ceil().clamp(1, 3072);
  final height = (bounds.height * scale).ceil().clamp(1, 3072);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(width / bounds.width, height / bounds.height)
    ..translate(-bounds.left, -bounds.top);
  paintPaper(canvas, bounds, paper, rgb: paperRgb);
  final whiteInk = useWhiteInk(paperRgb, marks);
  for (final mark in inkPaintOrder(marks)) {
    if (mark.png case final png?) {
      final image = await decodeImageFromList(png);
      try {
        mark.draw(canvas, {mark.id!: image});
      } finally {
        image.dispose();
      }
    } else {
      mark.drawOn(canvas, const {}, whiteInk);
    }
  }
  final picture = recorder.endRecording();
  late final Uint8List bytes;
  try {
    final image = await picture.toImage(width, height);
    try {
      final data = await image.toByteData(
        format: jpeg ? ui.ImageByteFormat.rawRgba : ui.ImageByteFormat.png,
      );
      if (data == null) throw StateError('Page rendering failed');
      bytes = Uint8List.sublistView(data);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
  if (jpeg) {
    return encodePageJpeg(width: width, height: height, rgba: bytes);
  }
  return bytes;
}
