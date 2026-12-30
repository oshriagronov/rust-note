import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../bridge/generated/api.dart';
import 'ink_path.dart';
import 'page_image.dart';
import 'paper.dart';

/// The open page, using the paths already on the canvas instead of transferring
/// and rebuilding every stroke.
class LivePagePreview extends PagePreview {
  const LivePagePreview({
    required super.width,
    required super.height,
    required super.paper,
    super.paperRgb,
    required this.marks,
  }) : super(strokes: const []);

  /// An immutable committed list, so it also identifies the raster.
  final List<InkPath> marks;
}

/// Both grids paint the complete page using the editor's ink and paper paths.
class PageThumbnail extends StatelessWidget {
  const PageThumbnail({
    required this.size,
    required this.paper,
    required this.paperRgb,
    required this.strokes,
    this.marks,
    this.infiniteCanvas = false,
    this.rasterEdge,
    super.key,
  });

  final Size size;
  final PagePaper paper;
  final int? paperRgb;
  final List<RenderedStroke> strokes;
  final List<InkPath>? marks;
  final bool infiniteCanvas;
  final double? rasterEdge;

  factory PageThumbnail.sheet(PagePreview page, double? edge) => PageThumbnail(
    size: Size(page.width, page.height),
    paper: page.paper,
    paperRgb: page.paperRgb,
    strokes: page.strokes,
    marks: page is LivePagePreview ? page.marks : null,
    rasterEdge: edge,
  );

  Future<void> warm() => _TileImageState.warm(this, Size.square(rasterEdge!));

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pixels = rasterEdge == null
            ? constraints.biggest * ratio
            : Size.square(rasterEdge!);
        if (pixels.isEmpty) return const SizedBox.shrink();
        return _TileImage(page: this, pixels: pixels);
      },
    );
  }
}

class _TileImage extends StatefulWidget {
  const _TileImage({required this.page, required this.pixels});
  final PageThumbnail page;
  final Size pixels;

  @override
  State<_TileImage> createState() => _TileImageState();
}

// Use a token so the raster cache never retains source PNGs or stroke lists.
typedef _TileKey = (Object, Size, Size, PagePaper, int?, bool);

class _TileImageState extends State<_TileImage> {
  static final _tokens = Expando<Object>();
  static final _cache = <_TileKey, ui.Image>{};
  static int _bytes = 0;
  static Future<void>? _pending;
  ui.Image? _image;
  _TileKey? _key;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_TileImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  static _TileKey _keyFor(PageThumbnail page, Size pixels) => (
    _tokens[page.marks ?? page.strokes] ??= Object(),
    pixels,
    page.size,
    page.paper,
    page.paperRgb,
    page.infiniteCanvas,
  );

  static Future<void> warm(PageThumbnail page, Size pixels) {
    final key = _keyFor(page, pixels);
    if (_cache.containsKey(key)) return Future.value();
    return _enqueue(page, pixels, key, () => true);
  }

  static Future<void> _enqueue(
    PageThumbnail page,
    Size pixels,
    _TileKey key,
    bool Function() needed,
  ) {
    final task = (_pending ?? Future<void>.value()).then((_) async {
      if (!needed() || _cache.containsKey(key)) return;
      try {
        final image = await _render(page, pixels);
        _cache[key] = image;
        _bytes += image.width * image.height * 4;
        while (_bytes > 24 * 1024 * 1024) {
          final oldest = _cache.remove(_cache.keys.first)!;
          _bytes -= oldest.width * oldest.height * 4;
          oldest.dispose();
        }
      } catch (error, stack) {
        developer.log(
          'Unable to render preview',
          name: 'rust_note',
          error: error,
          stackTrace: stack,
        );
      }
    });
    _pending = task;
    // Start the next idle queue in its own zone, not the last request's.
    unawaited(
      task.then((_) {
        if (identical(_pending, task)) _pending = null;
      }),
    );
    return task;
  }

  void _load() {
    final key = _keyFor(widget.page, widget.pixels);
    if (_key == key) return;
    _key = key;
    _image?.dispose();
    _image = _cached(key);
    if (_image != null) return;
    bool needed() => mounted && key == _key && _image == null;
    _enqueue(widget.page, widget.pixels, key, needed).then((_) {
      if (needed()) setState(() => _image = _cached(key));
    });
  }

  static ui.Image? _cached(_TileKey key) {
    final image = _cache.remove(key);
    if (image == null) return null;
    _cache[key] = image;
    return image.clone();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RawImage(image: _image, fit: BoxFit.contain);
}

Future<ui.Image> _render(PageThumbnail page, Size pixels) async {
  final highlighted =
      page.marks == null &&
      page.strokes.any((s) => s.brush == InkBrush.highlighter);
  final marks =
      page.marks ??
      [
        for (final stroke in page.strokes)
          InkPath.committed(
            stroke,
            trackSamples: highlighted && stroke.brush == InkBrush.pen,
          ),
      ];
  final area = page.infiniteCanvas
      ? drawingBounds(page.size, marks)
      : Offset.zero & page.size;
  final scale = math.min(
    pixels.width / area.width,
    pixels.height / area.height,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(scale)
    ..translate(-area.left, -area.top);
  paintPaper(canvas, area, page.paper, rgb: page.paperRgb);
  final whiteInk = useWhiteInk(page.paperRgb, marks);
  for (final mark in inkPaintOrder(marks)) {
    final media = mark.media;
    final png = mark.png;
    if (media == null || png == null) {
      mark.drawOn(canvas, const {}, whiteInk);
      continue;
    }
    if (!area.overlaps(mark.bounds)) continue;
    final transform = media.transform;
    final factor =
        math.sqrt(transform.a * transform.a + transform.b * transform.b) *
        scale;
    try {
      final image = await _decode(
        png,
        media.width * factor,
        media.height * factor,
      );
      try {
        mark.draw(canvas, {mark.id!: image});
      } finally {
        image.dispose();
      }
    } catch (error, stack) {
      developer.log(
        'Unable to decode preview image',
        name: 'rust_note',
        error: error,
        stackTrace: stack,
      );
    }
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(
      (area.width * scale).ceil(),
      (area.height * scale).ceil(),
    );
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _decode(Uint8List bytes, double width, double height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        math.max(width / descriptor.width, height / descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).ceil()),
        targetHeight: math.max(1, (descriptor.height * scale).ceil()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}
