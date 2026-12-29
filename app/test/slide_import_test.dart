// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_office/src/pptx/view.dart' show PptxSlideView;

import 'package:flutter_office/src/drawingml/chart.dart';
import 'package:flutter_office/src/pptx/model.dart';
import 'package:flutter_office/src/pptx/write.dart';
import 'package:flutter_office/src/xml/xml.dart';
import 'package:flutter_office/src/zip/zip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/platform/slide_import.dart';

void main() {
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
          child: PptxSlideView(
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
