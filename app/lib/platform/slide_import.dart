// Use the pinned reader's bounded ZIP and XML parsers in the import isolate.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_office/src/drawingml/style.dart'
    show SolidFill, NoFill, PatternFill;
import 'package:flutter/rendering.dart'
    show TextPainter, TextDirection, TextStyle, TextSpan, FontWeight;
import 'package:flutter_office/src/drawingml/color.dart' show ColorTransform;
import 'package:flutter_office/src/drawingml/text.dart'
    show NoBullet, ShrinkAutoFit, SpacingPts, SpacingPct, TextAnchor;
import 'package:flutter_office/src/math/symbol_fonts.dart';
import 'package:flutter_office/src/pptx/model.dart';
import 'package:flutter_office/src/pptx/read.dart';
import 'package:flutter_office/src/pptx/placeholder.dart' show Owner, parents;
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
    _separateEquations(slide);
    _resolveLayout(deck, slide);
    walk(slide.shapes, (shape, _) {
      _prepareShape(shape);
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

// Resolve body geometry before measuring text. A slide can supply its own
// text and still inherit the frame, anchor and insets independently.
void _resolveLayout(Presentation deck, Slide slide) {
  final owner = deck.masterFor(slide);
  if (owner == null) return;
  final (master, layout) = owner;
  for (final shape in slide.shapes) {
    final text = shape.text;
    if (shape.ph == null || text == null) continue;
    final (local, base) = parents(master, layout, Owner.slide, shape);
    shape.xfrm ??= local?.xfrm ?? base?.xfrm;
    for (final parent in [local, base]) {
      final body = parent?.text?.body;
      if (body != null) text.body.inherit(body);
    }
    if (shape.phType == PhType.title || shape.phType == PhType.ctrTitle) {
      for (final para in text.paragraphs) {
        final size =
            local?.text?.listStyle.level(para.level)?.run.size ??
            base?.text?.listStyle.level(para.level)?.run.size ??
            master.titleStyle.level(para.level)?.run.size;
        for (final run in para.runs) {
          run.props.size ??= para.defProps.size ?? size;
        }
      }
    }
  }
  // The pinned viewer gates layout decorations on the master's visibility.
  // Materialize them in z-order, including zero-height separator lines.
  if (slide.showMasterShapes) {
    final decorations = [
      if (layout == null || layout.showMasterShapes) ...master.shapes,
      if (layout != null) ...layout.shapes,
    ];
    // A content placeholder may extend slightly into a full-width footer.
    // Reserve that overlap inside the text area without moving the shape.
    final size = deck.slideSize;
    for (final decoration in decorations) {
      final band = decoration.xfrm;
      if (decoration.hidden ||
          decoration.ph != null ||
          band == null ||
          band.x > 0 ||
          band.w < size.width ||
          band.y < size.height * .85 ||
          band.y + band.h < size.height - 1) {
        continue;
      }
      for (final shape in slide.shapes) {
        final box = shape.xfrm;
        final body = shape.text?.body;
        if (shape.ph == null ||
            box == null ||
            body == null ||
            body.autofit is! ShrinkAutoFit ||
            box.rot != 0) {
          continue;
        }
        final overlap = box.y + box.h - band.y;
        if (overlap > 0 && overlap < box.h * .1) {
          body.insetB = math.max(body.insetB ?? 3.6, overlap + 3.6);
        }
      }
    }
    slide.shapes.insertAll(
      0,
      decorations.where((s) => s.ph == null && !s.hidden).map((s) => s.copy()),
    );
    slide.showMasterShapes = false;
  }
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
  // Masters and layouts can inherit bullets through defPPr or lvl1pPr
  // through lvl9pPr as well as the paragraph's own pPr.
  for (final props in root.descendants) {
    if (!props.local.endsWith('pPr') && props.local != 'defPPr') continue;
    final font = props.child(const Local('buFont'));
    final family = font?.attr('typeface');
    final bullet = props.child(const Local('buChar'));
    final code = bullet?.attr('char');
    if (family == null || code == null || !isSymbolFont(family)) continue;
    bullet!.setAttr('char', mapText(family, code));
    props.children.remove(font);
    changed = true;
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

// The viewer paints in points. Group child units and custom path units can
// be thousands of times smaller than points, while pen widths stay in points.
void _prepareShape(Shape shape) {
  final box = shape.xfrm;
  final text = shape.text;
  if (text != null) {
    final fit = text.body.autofit;
    if (fit is ShrinkAutoFit && fit.lineReduction > 0) {
      // Applying both reductions to Flutter line height can overlap glyphs.
      text.body.autofit = ShrinkAutoFit(fontScale: fit.fontScale);
    }
    for (final paragraph in text.paragraphs) {
      for (final run in paragraph.runs) {
        final offset = run.props.baseline ?? 0;
        if (offset == 0) continue;
        // The static viewer ignores baseline. Preserve common mathematical
        // indices using actual subscript and superscript code points.
        final plain = offset < 0
            ? '0123456789+-=()aehijklmnoprstuvx'
            : '0123456789+-=()in';
        final raised = offset < 0
            ? '₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ'
            : '⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁱⁿ';
        if (run.text.split('').every(plain.contains)) {
          run.text = run.text
              .split('')
              .map((c) => raised[plain.indexOf(c)])
              .join();
        }
      }
      if (paragraph.runs.isEmpty) {
        paragraph.props.bullet = const NoBullet();
        paragraph.defProps.size ??= paragraph.endProps.size;
      }
    }
  }
  if (box == null) return;
  if (shape.kind case ShapeKindGroup(:final children, :final child)) {
    if (child.w <= 0 || child.h <= 0) return;
    final sx = box.w / child.w;
    final sy = box.h / child.h;
    for (final item in children) {
      final position = item.xfrm;
      if (position == null) continue;
      item.xfrm = position.copyWith(
        x: (position.x - child.x) * sx,
        y: (position.y - child.y) * sy,
        w: position.w * sx,
        h: position.h * sy,
      );
    }
    (shape.kind as ShapeKindGroup).child = Xfrm.box(0, 0, box.w, box.h);
    return;
  }
  if (shape.kind is! ShapeKindShape && shape.kind is! ShapeKindConnector) {
    return;
  }
  if (shape.fill case PictureFill picture) {
    if (text == null || text.isEmpty) {
      shape.kind = ShapeKindPicture(picture);
      return;
    }
  }
  if (shape.fill case PatternFill(:final fg)) {
    // A solid foreground would obscure the plot under a hatched region.
    shape.fill = SolidFill(fg.withMod(const ColorTransform.alpha(18000)));
  }
  final style = shape.style;
  if (style != null) {
    if (style.lineRef.$1 > 0) {
      final line = shape.line ??= Outline();
      line.fill ??= SolidFill(style.lineRef.$2);
      line.width ??= switch (style.lineRef.$1) {
        1 => 0.75,
        2 => 1.5,
        _ => 2.25,
      };
    }
    if (style.fillRef.$1 > 0 && shape.kind is! ShapeKindConnector) {
      shape.fill ??= SolidFill(style.fillRef.$2);
    }
  }
  final w = box.w, h = box.h;
  if (shape.kind is ShapeKindConnector || shape.geom.presetName == 'line') {
    shape.kind = const ShapeKindShape();
    shape.fill = const NoFill();
    shape.geom = CustomGeom([
      _connector(box, shape.line, shape.geom.presetName),
    ]);
  } else if (shape.geom case CustomGeom(:final paths)) {
    for (final path in paths) {
      var x = true;
      path.d = path.d.replaceAllMapped(RegExp(r'-?\d+(?:\.\d+)?'), (m) {
        final extent = x ? path.w : path.h;
        final scale = extent > 0 ? (x ? w : h) / extent : 1.0;
        x = !x;
        return (double.parse(m[0]!) * scale).toStringAsFixed(5);
      });
    }
  } else if (shape.geom.presetName == 'leftBrace' ||
      shape.geom.presetName == 'rightBrace') {
    final left = (shape.geom.presetName == 'leftBrace') != box.flipH;
    final edge = left ? w : 0.0;
    final tip = left ? 0.0 : w;
    final x = w / 2;
    final y = h / 2;
    final radius = math.min(x, h / 4);
    shape.fill = const NoFill();
    shape.geom = CustomGeom([
      CustomPath(
        d:
            'M $edge 0 Q $x 0 $x $radius L $x ${y - radius} '
            'Q $x $y $tip $y Q $x $y $x ${y + radius} '
            'L $x ${h - radius} Q $x $h $edge $h',
      ),
    ]);
  } else if (shape.geom.presetName == 'rightArrow') {
    final neck = w - math.min(w / 2, h / 2);
    shape.geom = CustomGeom([
      CustomPath(
        d: 'M 0 ${h / 4} L $neck ${h / 4} L $neck 0 L $w ${h / 2} L $neck $h L $neck ${3 * h / 4} L 0 ${3 * h / 4} Z',
      ),
    ]);
  } else {
    return;
  }
  // A perfectly vertical or horizontal line still needs a paint surface.
  shape.xfrm = box.copyWith(w: math.max(w, 0.01), h: math.max(h, 0.01));
}

CustomPath _connector(Xfrm box, Outline? line, String? preset) {
  final start = math.Point(box.flipH ? box.w : 0.0, box.flipV ? box.h : 0.0);
  final end = math.Point(box.flipH ? 0.0 : box.w, box.flipV ? 0.0 : box.h);
  final path = StringBuffer('M ${start.x} ${start.y} ');
  if (preset == 'curvedConnector3') {
    final mid = box.w / 2;
    path.write('C $mid ${start.y} $mid ${end.y} ${end.x} ${end.y}');
  } else {
    path.write('L ${end.x} ${end.y}');
  }
  void arrow(math.Point<double> tip, math.Point<double> from, String? kind) {
    if (kind == null || kind == 'none' || tip == from) return;
    final length = math.min(tip.distanceTo(from) / 3, 4 * (line?.width ?? 1.0));
    final back = (from - tip) * (length / tip.distanceTo(from));
    final side = math.Point(-back.y, back.x) * 0.5;
    final a = tip + back + side, b = tip + back - side;
    path.write(' M ${a.x} ${a.y} L ${tip.x} ${tip.y} L ${b.x} ${b.y}');
  }

  arrow(start, end, line?.head?.kind);
  arrow(end, start, line?.tail?.kind);
  return CustomPath(d: path.toString());
}

// Equation Editor objects are positioned independently over blank paragraphs.
// Keep their bounding boxes clear even when tablet fonts have other metrics.
void _separateEquations(Slide slide) {
  final objects = [
    for (final s in slide.shapes)
      if (s.kind is ShapeKindOpaque && s.xfrm != null) s.xfrm!,
  ]..sort((a, b) => a.y.compareTo(b.y));
  if (objects.isEmpty) return;
  final output = <Shape>[];
  for (final shape in slide.shapes) {
    final text = shape.text;
    final frame = shape.xfrm;
    if (text == null ||
        frame == null ||
        shape.kind is! ShapeKindShape ||
        shape.style != null ||
        shape.fill != null ||
        !text.paragraphs.any((p) => p.isEmpty)) {
      output.add(shape);
      continue;
    }
    final blocks = <List<TextPara>>[];
    var gap = true;
    for (final p in text.paragraphs) {
      if (p.isEmpty) {
        gap = true;
        continue;
      }
      if (gap) blocks.add([]);
      blocks.last.add(p);
      gap = false;
    }
    final bands = <(double, double)>[];
    for (final obj in objects) {
      if (obj.x < frame.x ||
          obj.x + obj.w > frame.x + frame.w ||
          obj.y <= frame.y ||
          obj.y >= frame.y + frame.h) {
        continue;
      }
      if (bands.isNotEmpty && obj.y - bands.last.$2 < 18) {
        final last = bands.removeLast();
        bands.add((last.$1, math.max(last.$2, obj.y + obj.h)));
      } else {
        bands.add((obj.y, obj.y + obj.h));
      }
    }
    if (blocks.length < 2 ||
        bands.length < blocks.length - 1 ||
        bands.length > blocks.length) {
      output.add(shape);
      continue;
    }
    final sections = <Shape>[];
    for (final (index, block) in blocks.indexed) {
      final top = index == 0 ? frame.y : bands[index - 1].$2;
      final bottom = index < bands.length ? bands[index].$1 : frame.y + frame.h;
      if (bottom - top < 12) break;
      final section = shape.copy()
        ..xfrm = frame.copyWith(y: top, h: bottom - top);
      final body = section.text!;
      body.paragraphs = block;
      body.body.anchor = TextAnchor.top;
      final fit = body.body.autofit;
      final maxSize = (bottom - top - 7.2) / block.length / 1.1;
      for (final paragraph in block) {
        paragraph.props.spaceBefore = const SpacingPts(0);
        paragraph.props.spaceAfter = const SpacingPts(0);
        paragraph.props.lineSpacing = const SpacingPct(1.1);
        for (final run in paragraph.runs) {
          final size = run.props.size;
          if (size != null) {
            run.props.size = math.min(
              size,
              maxSize / (fit is ShrinkAutoFit ? fit.fontScale ?? 1 : 1),
            );
          }
        }
      }
      sections.add(section);
    }
    if (sections.length == blocks.length) {
      output.addAll(sections);
    } else {
      output.add(shape);
    }
  }
  slide.shapes = output;
}

// Run on the UI isolate, where the device's actual fallback fonts are known.
// The slide widget otherwise wraps even explicit non-wrapping labels.
void fitSlideLabels(Slide slide) {
  walk(slide.shapes, (shape, _) {
    final box = shape.xfrm;
    final text = shape.text;
    if (box == null ||
        text == null ||
        text.isEmpty ||
        text.paragraphs.length != 1) {
      return;
    }
    final body = text.body;
    final runs = text.paragraphs.single.runs;
    if (runs.isEmpty || runs.any((r) => r.props.size == null)) return;
    final width = box.w - (body.insetL ?? 7.2) - (body.insetR ?? 7.2);
    final height = box.h - (body.insetT ?? 3.6) - (body.insetB ?? 3.6);
    if (width <= 0 || height <= 0) return;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        children: [
          for (final run in runs)
            TextSpan(
              text: run.text,
              style: TextStyle(
                fontFamily: run.props.font,
                fontSize: run.props.size,
                height: 1.1,
                fontWeight: run.props.bold == true
                    ? FontWeight.bold
                    : FontWeight.normal,
              ),
            ),
        ],
      ),
    );
    try {
      final singleLine =
          (shape.phType == PhType.title &&
              runs.any((r) => 2.5 * r.props.size! > height)) ||
          body.wrap == false ||
          runs.any((r) => 1.5 * r.props.size! > height);
      painter.layout(maxWidth: singleLine ? double.infinity : width);
      final factor = math.min(width / painter.width, height / painter.height);
      if (factor < 1 && factor > 0) {
        for (final run in runs) {
          run.props.size = run.props.size! * factor * 0.98;
        }
      }
    } finally {
      painter.dispose();
    }
  });
}
