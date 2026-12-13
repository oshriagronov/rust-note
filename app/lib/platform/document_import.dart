import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
// The pinned renderer exposes the slide widget and loss report internally.
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/read.dart';
// ignore: implementation_imports
import 'package:flutter_office/src/pptx/view.dart' show PptxSlideView;
import 'package:path_provider/path_provider.dart';

Future<void> importDocument(
  BuildContext context,
  int remaining,
  Future<void> Function(List<String>) commit,
) async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PDF / PowerPoint',
        extensions: ['pdf', 'pptx'],
        mimeTypes: [
          'application/pdf',
          'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        ],
        uniformTypeIdentifiers: [
          'com.adobe.pdf',
          'org.openxmlformats.presentationml.presentation',
        ],
      ),
    ],
  );
  if (file == null || !context.mounted) return;
  await renderDocument(context, file, remaining, commit);
}

Future<void> renderDocument(
  BuildContext context,
  XFile file,
  int remaining,
  Future<void> Function(List<String>) commit,
) async {
  if (await file.length() > 64 * 1024 * 1024) {
    throw const FormatException('Document too large');
  }
  if (!context.mounted) return;
  final overlay = Overlay.of(context);
  final dir = await (await getTemporaryDirectory()).createTemp('rn-import-');
  final paths = <String>[];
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

  Future<void> stage(Uint8List data) async {
    final output = File('${dir.path}/${paths.length}.png');
    await output.writeAsBytes(data);
    paths.add(output.path);
  }

  try {
    if (!overlay.mounted) return;
    overlay.insert(progress);
    final name = file.name.toLowerCase();
    if (name.endsWith('.pdf')) {
      final count = await const MethodChannel('org.rustnote/document')
          .invokeMethod<int>('renderPdf', {
            'source': file.path,
            'directory': dir.path,
            'remaining': remaining,
          });
      check(count ?? 0);
      for (var i = 0; i < count!; i++) {
        paths.add('${dir.path}/$i.png');
      }
    } else if (name.endsWith('.pptx')) {
      final report = await compute(readPptxReport, await file.readAsBytes());
      final deck = report.presentation;
      check(deck.slides.length);
      if (report.lostSlides.isNotEmpty) {
        throw const FormatException('Missing slides');
      }
      final size = deck.slideSize;
      final edge = math.max(size.width, size.height);
      if (size.width <= 0 || size.height <= 0 || edge > 16384) {
        throw const FormatException('Invalid slide size');
      }
      for (final item in deck.slides) {
        final key = GlobalKey();
        slide = RepaintBoundary(
          key: key,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery.withNoTextScaling(
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: PptxSlideView(presentation: deck, slide: item),
              ),
            ),
          ),
        );
        progress.markNeedsBuild();
        await WidgetsBinding.instance.endOfFrame;
        final current = key.currentContext!;
        final images = <Future<void>>[];
        void visit(Element element) {
          final widget = element.widget;
          if (widget is Image) images.add(precacheImage(widget.image, current));
          element.visitChildren(visit);
        }

        if (!current.mounted) return;
        current.visitChildElements(visit);
        await Future.wait(images);
        await WidgetsBinding.instance.endOfFrame;
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1598 / edge);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await stage(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }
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
