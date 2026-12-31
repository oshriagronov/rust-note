import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../bridge/generated/api.dart';
import 'editor_controller.dart';

/// Small pictures of every page, painted by Rust away from the UI thread.
///
/// Full thumbnails take too long to keep up with a fast scroll through dense
/// pages, so the Pages grid shows these until it settles. A notebook has at
/// most 256 pages, which keeps the whole set under about 50 MiB.
class PageDrafts extends ChangeNotifier {
  PageDrafts(this.controller);

  final EditorController controller;

  static const _edge = 224;

  final _images = <int, ui.Image>{};
  final _stamps = <int, (int, int)>{};
  final _edits = <int, int>{};
  final _running = <int>{};
  static bool _never() => false;
  bool Function() _active = _never;
  int _workers = 0;
  bool _disposed = false;
  int _center = 0;

  /// An outdated picture stays until its replacement is ready.
  ui.Image? operator [](int id) => _images[id];

  (int, int) _stamp(int id) => (controller.paperRevision, _edits[id] ?? 0);

  void invalidate(int id) => _edits[id] = (_edits[id] ?? 0) + 1;

  /// Paint missing and outdated pages for as long as [active] allows. Leave
  /// cores free for the UI thread and for saving ink.
  void start(bool Function() active, {int workers = 3}) {
    _active = active;
    _workers = workers;
    _center = 0;
    refresh();
  }

  void stop() => _active = _never;

  /// Continue from the pages on screen, then work outwards.
  void moveTo(int index) => _center = index;

  void refresh() {
    final ids = {
      for (var i = 0; i < controller.pageCount; i++) controller.pageIdAt(i),
    };
    for (final id in _images.keys.where((id) => !ids.contains(id)).toList()) {
      _images.remove(id)!.dispose();
      _stamps.remove(id);
    }
    _fill();
  }

  void _fill() {
    final load = controller.loadPageDraft;
    if (load == null) return;
    while (!_disposed && _running.length < _workers && _active()) {
      final id = _next();
      if (id == null) return;
      _running.add(id);
      unawaited(_paint(id, load));
    }
  }

  int? _next() {
    final count = controller.pageCount;
    final center = math.min(_center, count - 1);
    for (var distance = 0; distance < count; distance++) {
      for (final index in {center + distance, center - distance}) {
        if (index < 0 || index >= count) continue;
        final id = controller.pageIdAt(index);
        if (!_running.contains(id) && _stamps[id] != _stamp(id)) return id;
      }
    }
    return null;
  }

  Future<void> _paint(int id, Future<PageDraft> Function(int, int) load) async {
    // Changes made from here on leave the picture outdated.
    final stamp = _stamp(id);
    ui.Image? image;
    try {
      final draft = await load(id, _edge);
      final decoded = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        draft.rgba,
        draft.width,
        draft.height,
        ui.PixelFormat.rgba8888,
        decoded.complete,
      );
      image = await decoded.future;
    } catch (error, stack) {
      // The full thumbnail retries and reports a page that cannot be read.
      developer.log(
        'Unable to paint page draft',
        name: 'rust_note',
        error: error,
        stackTrace: stack,
      );
    }
    _running.remove(id);
    if (_disposed) {
      image?.dispose();
      return;
    }
    _stamps[id] = stamp;
    if (image != null) {
      _images.remove(id)?.dispose();
      _images[id] = image;
      notifyListeners();
    }
    _fill();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    super.dispose();
  }
}

/// Tells drafts apart from full thumbnails in the grid.
class PageDraftImage extends StatelessWidget {
  const PageDraftImage({required this.image, super.key});

  final ui.Image image;

  @override
  Widget build(BuildContext context) => RawImage(
    image: image,
    fit: BoxFit.fill,
    filterQuality: FilterQuality.medium,
  );
}
