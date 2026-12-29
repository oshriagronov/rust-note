// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' hide LayoutId, Placeholder;
import 'package:flutter_office/src/drawingml/text.dart'
    show TextAnchor, ShrinkAutoFit;
import 'package:flutter_office/src/drawingml/chart.dart';
import 'package:flutter_office/src/pptx/model.dart';
import 'package:flutter_office/src/pptx/write.dart';
import 'package:flutter_office/src/xml/xml.dart';
import 'package:flutter_office/src/zip/zip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/platform/document_import.dart';
import 'package:rust_note/platform/slide_import.dart';

void main() {
  testWidgets('auto-fit keeps short titles at the bottom of their frame', (
    tester,
  ) async {
    final text = TxBody.fromText('Title');
    text.body.autofit = const ShrinkAutoFit();
    text.body.anchor = TextAnchor.bottom;
    final slide = Slide(
      shapes: [Shape(text: text, xfrm: const Xfrm.box(40, 20, 300, 180))],
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ImportSlideView(
          presentation: Presentation(slides: [slide]),
          slide: slide,
        ),
      ),
    );
    expect(tester.getBottomRight(find.byType(RichText)).dy, closeTo(196, 5));
  });

  test('auto-fit reserves a small overlap with the master footer', () {
    final layout = Layout(id: LayoutId(1));
    final master = Master(id: MasterId(1), layouts: [layout]);
    final body = Shape(
      id: ShapeId(4),
      ph: Placeholder(idx: 1),
      text: TxBody.fromText('Body'),
    );
    body.text!.body.autofit = const ShrinkAutoFit();
    final slide = Slide(id: SlideId(256), layout: layout.id, shapes: [body]);
    final deck = Presentation(masters: [master], slides: [slide]);
    final size = deck.slideSize;
    master.shapes.add(
      Shape(
        id: ShapeId(3),
        xfrm: Xfrm.box(0, size.height - 40, size.width, 40),
      ),
    );
    body.xfrm = Xfrm.box(10, 50, 300, size.height - 80);
    final content = readSlides(writePptx(deck)).slides.single.shapes.last;
    expect(content.text!.body.insetB, closeTo(13.6, .1));
    expect(content.xfrm!.h, closeTo(size.height - 80, .1));
  });
  testWidgets('keeps overflowing RTL text inside the anchored box', (
    tester,
  ) async {
    final text = TxBody.fromText('כותרת\nשורה שנייה\nשורה שלישית\nסוף');
    text.body.autofit = const ShrinkAutoFit();
    for (final p in text.paragraphs) {
      p.props.rtl = true;
      p.runs.single.props.size = 26;
    }
    final slide = Slide(
      shapes: [Shape(text: text, xfrm: const Xfrm.box(40, 60, 220, 65))],
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ImportSlideView(
          presentation: Presentation(slides: [slide]),
          slide: slide,
        ),
      ),
    );
    final last = find.byType(RichText).last;
    expect(Directionality.of(tester.element(last)), TextDirection.rtl);
    expect(tester.getBottomRight(last).dy, lessThanOrEqualTo(125));
    expect(tester.getTopLeft(last).dy, greaterThan(60));
    expect(tester.getBottomRight(last).dx, closeTo(256, 5));
  });

  test(
    'inherits master anchors and layout insets but keeps slide overrides',
    () {
      Shape title(int id, String label) => Shape(
        id: ShapeId(id),
        ph: Placeholder(kind: PhType.title),
        text: TxBody.fromText(label),
      );
      final base = title(2, 'Master')..xfrm = const Xfrm.box(35, 30, 600, 100);
      base.text!.body.anchor = TextAnchor.bottom;
      final local = title(3, 'Layout');
      local.text!.body.insetR = 21;
      final heading = title(4, 'כותרת');
      heading.text!.body.insetL = 8;
      final layout = Layout(id: LayoutId(1), shapes: [local]);
      final master = Master(id: MasterId(1), shapes: [base], layouts: [layout]);
      final slide = Slide(
        id: SlideId(256),
        layout: layout.id,
        shapes: [heading],
      );
      final deck = readSlides(
        writePptx(Presentation(masters: [master], slides: [slide])),
      );
      final shape = deck.slides.single.shapes.single;
      expect(shape.xfrm!.y, 30);
      expect(shape.text!.body.anchor, TextAnchor.bottom);
      expect(shape.text!.body.insetR, 21);
      expect(shape.text!.body.insetL, 8);
    },
  );

  testWidgets('each crop stays inside its own picture frame', (tester) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 20, 20),
      ui.Paint()..color = const ui.Color(0xffff0000),
    );
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 20, 20, 20),
      ui.Paint()..color = const ui.Color(0xff0000ff),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(20, 40);
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.png),
    );
    picture.dispose();
    image.dispose();
    final media = MediaItem(
      id: MediaId(1),
      name: 'squares.png',
      contentType: 'image/png',
      data: bytes!.buffer.asUint8List(),
    );
    final slide = Slide(
      shapes: [
        for (final i in [0, 1])
          Shape(
            xfrm: Xfrm.box(20 + 100.0 * i, 20, 80, 80),
            kind: ShapeKindPicture(
              PictureFill(
                media: media.id,
                crop: (0, i * 0.5, 0, (1 - i) * 0.5),
              ),
            ),
          ),
      ],
    );
    final deck = Presentation(slides: [slide], media: [media]);
    const key = ValueKey('crop');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: key,
          child: ImportSlideView(presentation: deck, slide: slide),
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(media.data),
        tester.element(find.byKey(key)),
      ),
    );
    await tester.pumpAndSettle();
    final result = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(key))
        .toImageSync();
    final pixels = await tester.runAsync(() => result.toByteData());
    int color(int x, int y) => pixels!.getUint32((y * result.width + x) * 4);
    expect(color(60, 85), 0xff0000ff);
    expect(color(160, 35), 0x0000ffff);
    expect(color(110, 60), 0xffffffff);
    result.dispose();
  });

  test('maps inherited symbol bullets and mirrors diagram braces', () {
    final master = parseXml(
      utf8.encode(
        '<p:bodyStyle><a:lvl1pPr><a:buFont typeface="Wingdings"/>'
        '<a:buChar char="§"/></a:lvl1pPr></p:bodyStyle>',
      ),
    );
    expect(prepareSlide(master), isTrue);
    expect(master.find(const Local('buChar'))!.attr('char'), isNot('§'));
    final slide = Slide(
      id: SlideId(256),
      shapes: [
        for (final left in [true, false])
          Shape(
            id: ShapeId(left ? 2 : 3),
            geom: PresetGeom(left ? 'leftBrace' : 'rightBrace'),
            xfrm: const Xfrm.box(10, 20, 24, 90),
          ),
      ],
    );
    final shapes = readSlides(writePptx(Presentation(slides: [slide])))
        .slides
        .single
        .shapes;
    expect(
      (shapes.first.geom as CustomGeom).paths.single.d,
      startsWith('M 24.0 0 Q'),
    );
    expect(
      (shapes.last.geom as CustomGeom).paths.single.d,
      startsWith('M 0.0 0 Q'),
    );
  });

  test('maps legacy bullets and preserves mathematical indices', () {
    final root = parseXml(
      utf8.encode(
        '<a:p><a:pPr><a:buFont typeface="Wingdings"/><a:buChar char="q"/></a:pPr></a:p>',
      ),
    );
    expect(prepareSlide(root), isTrue);
    expect(root.find(const Local('buChar'))!.attr('char'), isNot('q'));
    final body = TxBody.fromText('w');
    body.paragraphs.single.runs.add(
      TextRun('ji', props: TextRunProps(baseline: -0.25)),
    );
    final slide = Slide(
      id: SlideId(256),
      shapes: [Shape(id: ShapeId(2), text: body)],
    );
    final parsed = readSlides(writePptx(Presentation(slides: [slide])));
    expect(parsed.slides.single.shapes.single.text!.text(), 'wⱼᵢ');
  });

  testWidgets('fits a non-wrapping graph label inside its source box', (
    tester,
  ) async {
    final text = TxBody.fromText('Optimize last layer weights');
    text.body.wrap = false;
    final run = text.paragraphs.single.runs.single;
    run.props.size = 24;
    final slide = Slide(
      shapes: [Shape(xfrm: const Xfrm.box(10, 20, 150, 36), text: text)],
    );
    fitSlideLabels(slide);
    expect(run.props.size, inExclusiveRange(0, 24));
    expect(run.text, 'Optimize last layer weights');
  });

  test('keeps grouped nodes, theme strokes and flipped connectors visible', () {
    final node = Shape(
      id: ShapeId(3),
      geom: PresetGeom('ellipse'),
      xfrm: const Xfrm.box(0.1, 0.1, 0.1, 0.1),
      style: ShapeStyle.accent(SchemeSlot.accent1),
    );
    final group = Shape(
      id: ShapeId(2),
      xfrm: const Xfrm.box(10, 20, 300, 100),
      kind: ShapeKindGroup(
        child: const Xfrm.box(0, 0, 0.3, 0.1),
        children: [node],
      ),
    );
    final connector = Shape(
      id: ShapeId(4),
      kind: ShapeKindConnector(),
      xfrm: const Xfrm(x: 20, y: 10, w: 100, h: 60, flipV: true),
      style: ShapeStyle.line(SchemeSlot.accent1),
    );
    final slide = Slide(id: SlideId(256), shapes: [group, connector]);
    final shapes = readSlides(writePptx(Presentation(slides: [slide])))
        .slides
        .single
        .shapes;
    final circle = shapes.first.children.single;
    expect(circle.xfrm!.w, closeTo(100, 0.1));
    expect(circle.fill, isNotNull);
    expect(shapes.last.line!.fill, isNotNull);
    expect(
      (shapes.last.geom as CustomGeom).paths.single.d,
      startsWith('M 0.0 60.0 L 100.0 0.0'),
    );
  });

  testWidgets('paints graph samples including zero and negative values', (
    tester,
  ) async {
    final chart = Chart(
      categories: ['a', 'b', 'c'],
      series: [
        Series(values: [-1, 0, 2]),
      ],
    );
    final slide = Slide(
      id: SlideId(256),
      shapes: [
        Shape(
          id: ShapeId(2),
          xfrm: const Xfrm.box(10, 10, 400, 300),
          kind: ShapeKindChart(chart),
        ),
      ],
    );
    final parsed = readSlides(writePptx(Presentation(slides: [slide])));
    final graph = parsed.slides.single.shapes.single.kind as ShapeKindChart;
    expect(graph.chart.series.single.values, [-1, 0, 2]);
    const key = ValueKey('rendered slide');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: key,
          child: ImportSlideView(
            presentation: parsed,
            slide: parsed.slides.single,
          ),
        ),
      ),
    );
    final image = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(key))
        .toImageSync();
    final pixels = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    image.dispose();
    // Count colored bar interiors, excluding gray axes and text.
    var colored = 0;
    for (var i = 0; i < pixels!.lengthInBytes; i += 4) {
      if ((pixels.getUint8(i) - pixels.getUint8(i + 2)).abs() > 40) colored++;
    }
    expect(colored, greaterThan(1000));
  });

  test('keeps slide order and rejects a missing picture', () {
    final first = Slide(id: SlideId(256), name: 'Graph');
    final deck = Presentation(
      slides: [
        first,
        Slide(id: SlideId(257), name: 'Photo'),
      ],
    );
    expect(readSlides(writePptx(deck)).slides.map((s) => s.name), [
      'Graph',
      'Photo',
    ]);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    deck.media.add(
      MediaItem(
        id: MediaId(1),
        name: 'photo.png',
        contentType: 'image/png',
        data: png,
      ),
    );
    first.shapes.add(
      Shape(
        id: ShapeId(2),
        kind: ShapeKindPicture(PictureFill(media: MediaId(1))),
      ),
    );
    final zip = ZipArchive.open(
      writePptx(deck),
      const ZipLimits(maxEntries: 100, maxTotalBytes: 1000000),
    );
    final broken = ZipWriter();
    final complete = ZipWriter();
    for (final name in zip.names) {
      var bytes = zip.read(name, 1000000)!;
      if (name == 'ppt/slides/slide1.xml') {
        bytes = utf8.encode(
          utf8
              .decode(bytes)
              .replaceFirst(
                '<p:pic>',
                '<mc:AlternateContent><mc:Choice Requires="a14"><m:oMath/></mc:Choice><mc:Fallback><p:pic>',
              )
              .replaceFirst(
                '</p:pic>',
                '</p:pic></mc:Fallback></mc:AlternateContent>',
              ),
        );
      }
      complete.add(name, bytes, ZipCompression.stored);
      if (!name.startsWith('ppt/media/')) {
        broken.add(name, bytes, ZipCompression.stored);
      }
    }
    final restored = readSlides(complete.finish());
    expect(restored.slides.first.shapes.single.kind, isA<ShapeKindPicture>());
    expect(restored.media.single.data, png);
    expect(() => readSlides(broken.finish()), throwsFormatException);
  });

  test('maps Symbol codes without changing neighboring Latin text', () {
    final root = parseXml(
      utf8.encode('''<p:sp>
<a:r><a:rPr><a:latin typeface="Symbol"/></a:rPr><a:t>ap</a:t></a:r>
<a:r><a:rPr><a:sym typeface="Symbol"/></a:rPr><a:t>a&#xF070;</a:t></a:r>
</p:sp>'''),
    );
    expect(prepareSlide(root), isTrue);
    expect(root.findAll(const Local('t')).map((e) => e.text), ['απ', 'aπ']);
  });

  test('uses the equation picture and refuses a missing fallback', () {
    El slide(String preview) => parseXml(
      utf8.encode('''<p:spTree>
<mc:AlternateContent><mc:Choice Requires="a14"><m:oMath/></mc:Choice>
<mc:Fallback>$preview</mc:Fallback></mc:AlternateContent></p:spTree>'''),
    );
    final root = slide('<p:pic><a:blip r:embed="rId3"/></p:pic>');
    expect(prepareSlide(root), isTrue);
    expect(root.find(const Local('oMath')), isNull);
    expect(root.find(const Local('blip'))!.attr('r:embed'), 'rId3');
    expect(() => prepareSlide(slide('')), throwsFormatException);
  });
}
