// Use the pinned reader's bounded ZIP and XML parsers in the import isolate.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_office/src/math/symbol_fonts.dart';
import 'package:flutter_office/src/pptx/model.dart';
import 'package:flutter_office/src/pptx/read.dart';
import 'package:flutter_office/src/xml/xml.dart';
import 'package:flutter_office/src/zip/zip.dart';

Presentation readSlides(Uint8List bytes) {
  final archive = ZipArchive.open(
    bytes,
    const ZipLimits(maxEntries: 10000, maxTotalBytes: 128 * 1024 * 1024),
  );
  if (archive.hasDuplicateNames) throw const FormatException('Duplicate parts');
  final changes = <String, Uint8List>{};
  for (final name in archive.names) {
    final path = name.toLowerCase();
    if (!path.endsWith('.xml') ||
        !(path.startsWith('ppt/slides/') ||
            path.startsWith('ppt/slidelayouts/') ||
            path.startsWith('ppt/slidemasters/'))) {
      continue;
    }
    final root = const XmlOptions(strictEndTags: true)
        .parse(archive.read(name, 8 * 1024 * 1024)!);
    if (prepareSlide(root)) changes[name] = utf8.encode(root.toXml());
  }

  // Avoid repacking ordinary decks or recompressing photographs.
  if (changes.isNotEmpty) {
    final writer = ZipWriter();
    for (final name in archive.names) {
      if (name.endsWith('/')) continue;
      writer.add(
        name,
        changes[name] ?? archive.read(name, 64 * 1024 * 1024)!,
        ZipCompression.stored,
      );
    }
    bytes = writer.finish();
  }
  final report = readPptxReport(bytes);
  if (report.lostSlides.isNotEmpty || report.warnings.isNotEmpty) {
    throw const FormatException('Incomplete presentation');
  }
  final deck = report.presentation;
  final available = {
    for (final item in deck.media)
      if (item.data.isNotEmpty) item.id,
  };
  for (final slide in deck.slides) {
    walk(slide.shapes, (shape, _) {
      final MediaId? preview;
      switch (shape.kind) {
        case ShapeKindPicture(:final fill):
          preview = fill.media;
        case ShapeKindOpaque(preview: final previewId):
          preview = previewId;
        case ShapeKindMedia(:final clip):
          preview = clip.poster;
        case ShapeKindModel3d(:final poster):
          preview = poster;
        case ShapeKindChart(:final chart):
          if (!chart.series.any(
            (series) => series.values.any((v) => v != null),
          )) {
            throw const FormatException('Chart without embedded data');
          }
          return;
        default:
          return;
      }
      if (preview == null || !available.contains(preview)) {
        throw const FormatException('Unsupported slide object without preview');
      }
      // Static pages should show the poster without the viewer's playback badge.
      if (shape.kind is! ShapeKindPicture) {
        shape.kind = ShapeKindPicture(PictureFill(media: preview));
      }
    });
  }
  return deck;
}

bool prepareSlide(El root) {
  var changed = false;
  // PowerPoint stores the original appearance of many equations as a
  // compatibility picture. Choosing the editable branch loses the math.
  for (final alt in root.findAll(const Local('AlternateContent')).toList()) {
    final choices = alt.childrenNamed(const Local('Choice')).toList();
    if (choices.any((choice) => choice.find(const Local('oMath')) != null)) {
      final fallback = alt.child(const Local('Fallback'));
      if (fallback?.find(const Local('blip')) == null) {
        throw const FormatException('Equation without a preview');
      }
      alt.children.removeWhere(choices.contains);
      changed = true;
    }
  }
  if (root.find(const Local('oMath')) != null) {
    throw const FormatException('Unsupported inline equation');
  }
  for (final run in root.findAll(const Local('r'))) {
    final props = run.child(const Local('rPr'));
    final text = run.child(const Local('t'));
    if (props == null || text == null) continue;
    final latin = props.childAttr(const Local('latin'), 'typeface');
    final symbol = props.childAttr(const Local('sym'), 'typeface');
    final family = latin != null && isSymbolFont(latin) ? latin : symbol;
    if (family == null || !isSymbolFont(family)) continue;
    final mapped = StringBuffer();
    for (final code in text.text.runes) {
      final private = code >= 0xf020 && code <= 0xf0ff;
      // A symbol override can coexist with ordinary Latin prose.
      final value = private || family == latin
          ? symbolChar(family, code)
          : null;
      if (private && value == null) {
        throw const FormatException('Unknown symbol');
      }
      mapped.writeCharCode(value ?? code);
    }
    if (mapped.toString() != text.text) {
      text.children
        ..clear()
        ..add(XmlText(mapped.toString()));
      changed = true;
    }
  }
  return changed;
}
