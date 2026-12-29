import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/view.dart' show PptxSlideView;
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/model.dart' show ShapeKindPicture;
// ignore: implementation_imports
import 'package:flutter_office/src/drawingml/text.dart'
    show ShrinkAutoFit, TextAnchor;
import 'package:path_provider/path_provider.dart';

import '../bridge/generated/api.dart';
import 'slide_import.dart';

Future<List<DocumentPageInput>> renderPdfPages(
  File file,
  Directory directory,
  int remaining,
) async {
  final boxes = Platform.isAndroid
      ? await readPdfPageSizes(path: file.path, limit: remaining)
      : null;
  final dimensions = await const MethodChannel('org.rustnote/document')
      .invokeListMethod<Object?>('renderPdf', {
        'source': file.path,
        'directory': directory.path,
        'remaining': remaining,
        if (boxes != null)
          'boxes': [
            for (final box in boxes)
              if (box != null) [box.width, box.height] else null,
          ],
      });
  if (dimensions == null ||
      dimensions.isEmpty ||
      dimensions.length > remaining) {
    throw const FormatException('Invalid PDF page count');
  }
  return [
    for (final (index, size) in dimensions.indexed)
      if (size case [final num width, final num height])
        DocumentPageInput(
          path: '${directory.path}/$index.png',
          points: PageDimensions(
            width: width.toDouble(),
            height: height.toDouble(),
          ),
        )
      else
        throw const FormatException('Invalid PDF page dimensions'),
  ];
}

Future<void> renderDocument(
  BuildContext context,
  XFile file,
  int remaining,
  Future<void> Function(List<DocumentPageInput>) commit,
) async {
  if (await file.length() > 64 * 1024 * 1024) {
    throw const FormatException('Document too large');
  }
  if (!context.mounted) return;
  final overlay = Overlay.of(context);
  final dir = await (await getTemporaryDirectory()).createTemp('rn-import-');
  final paths = <DocumentPageInput>[];
  Widget? slide;
  final progress = OverlayEntry(
    builder: (_) => Stack(
      children: [
        if (slide != null)
          Center(
            child: OverflowBox(
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: slide,
            ),
          ),
        const ModalBarrier(dismissible: false, color: Color(0xff20252b)),
        const Center(child: CircularProgressIndicator()),
      ],
    ),
  );
  void check(int count) {
    if (count < 1 || count > remaining) {
      throw const FormatException('Invalid page count');
    }
  }

  Future<void> stage(ui.Image image) async {
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final output = File('${dir.path}/${paths.length}.png');
      await output.writeAsBytes(data!.buffer.asUint8List());
      paths.add(DocumentPageInput(path: output.path));
    } finally {
      image.dispose();
    }
  }

  try {
    if (!overlay.mounted) return;
    overlay.insert(progress);
    final name = file.name.toLowerCase();
    if (name.endsWith('.pdf')) {
      paths.addAll(await renderPdfPages(File(file.path), dir, remaining));
    } else if (name.endsWith('.pptx')) {
      final deck = await compute(readSlides, await file.readAsBytes());
      check(deck.slides.length);
      // Flutter cannot decode legacy Office vector pictures. Convert each
      // shared part once, serially, keeping its original slide geometry.
      for (final item in deck.media) {
        final name = item.name.toLowerCase();
        if (!name.endsWith('.wmf') && !name.endsWith('.emf')) continue;
        final png = await renderSlideMetafile(bytes: item.data);
        if (png == null) throw const FormatException('Invalid slide graphic');
        item.data = png;
        item.contentType = 'image/png';
      }
      final size = deck.slideSize;
      final edge = math.max(size.width, size.height);
      if (size.width <= 0 || size.height <= 0 || edge > 16384) {
        throw const FormatException('Invalid slide size');
      }
      Future<void>? encoding;
      for (final item in deck.slides) {
        fitSlideLabels(item);
        final key = GlobalKey();
        slide = RepaintBoundary(
          key: key,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery.withNoTextScaling(
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: ImportSlideView(presentation: deck, slide: item),
              ),
            ),
          ),
        );
        // Lay out the next slide while the previous snapshot is encoded.
        // Join both before capturing again to bound memory and preserve order.
        progress.markNeedsBuild();
        await Future.wait([WidgetsBinding.instance.endOfFrame, ?encoding]);
        final current = key.currentContext!;
        final images = <Future<void>>[];
        var failed = false;
        void visit(Element element) {
          final widget = element.widget;
          if (widget is Image) {
            images.add(
              precacheImage(
                widget.image,
                current,
                onError: (_, _) => failed = true,
              ),
            );
          }
          element.visitChildren(visit);
        }

        if (!current.mounted) return;
        current.visitChildElements(visit);
        // Text and vector shapes are already painted in the first frame.
        if (images.isNotEmpty) {
          await Future.wait(images);
          if (failed) throw const FormatException('Unreadable slide image');
          await WidgetsBinding.instance.endOfFrame;
        }
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        encoding = stage(await boundary.toImage(pixelRatio: 1918 / edge));
      }
      await encoding;
    } else {
      throw const FormatException('Unsupported document');
    }
    if (context.mounted) await commit(paths);
  } finally {
    if (overlay.mounted) progress.remove();
    progress.dispose();
    await dir.delete(recursive: true);
  }
}

// The pinned viewer produces a clipped stack in visible shape order. Keep its
// exact positions and rotation, adapting only the contents of each frame.
class ImportSlideView extends PptxSlideView {
  const ImportSlideView({
    super.key,
    required super.presentation,
    required super.slide,
  });

  @override
  Widget build(BuildContext context) {
    final surface = super.build(context) as ColoredBox;
    final stack = (surface.child as ClipRect).child as Stack;
    final shapes = slide.shapes.where((s) => !s.hidden).toList();
    final children = stack.children.toList();
    final offset = children.length - shapes.length;
    for (final (index, shape) in shapes.indexed) {
      final frame = children[index + offset];
      if (frame is! Positioned || frame.child is! Transform) continue;
      final rotation = frame.child as Transform;
      Widget content = rotation.child!;
      if (shape.kind case ShapeKindPicture(:final fill)) {
        final (l, t, r, b) = fill.crop;
        final width = 1 - l - r, height = 1 - t - b;
        if (width > 0 && height > 0 && (l != 0 || t != 0 || r != 0 || b != 0)) {
          content = ClipRect(
            child: FractionalTranslation(
              translation: Offset(-l / width, -t / height),
              child: Transform.scale(
                scaleX: 1 / width,
                scaleY: 1 / height,
                alignment: Alignment.topLeft,
                child: content,
              ),
            ),
          );
        }
      } else if (shape.text case final text?) {
        final rtl = text.paragraphs.any((p) => p.props.rtl == true);
        // Give the scrollable text its natural height before capture. Fit
        // only the text, leaving the outline and other layers stationary.
        if (text.body.autofit is ShrinkAutoFit &&
            content is CustomPaint &&
            content.child is SizedBox &&
            frame.width != null &&
            frame.height != null) {
          final label = (content.child as SizedBox).child;
          content = CustomPaint(
            painter: content.painter,
            child: FittedBox(
              alignment: Alignment(rtl ? 1 : -1, switch (text.body.anchor) {
                TextAnchor.bottom => 1,
                TextAnchor.middle => 0,
                _ => -1,
              }),
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: frame.width!,
                  maxWidth: frame.width!,
                ),
                child: label,
              ),
            ),
          );
        }
        if (rtl) {
          content = Directionality(
            textDirection: TextDirection.rtl,
            child: content,
          );
        }
      }
      if (identical(content, rotation.child)) continue;
      children[index + offset] = Positioned(
        left: frame.left,
        top: frame.top,
        width: frame.width,
        height: frame.height,
        child: Transform(
          transform: rotation.transform,
          alignment: rotation.alignment,
          child: content,
        ),
      );
    }
    return ColoredBox(
      color: surface.color,
      child: ClipRect(child: Stack(children: children)),
    );
  }
}
