import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'ink_path.dart';

typedef ScrollInk = ({ui.Image image, int start, int end});

// Keys are immutable committed lists, shared across active-page changes.
// Five 1536² RGBA sheets use at most 45 MiB of pixel data.
class ScrollInkCache {
  final _pages = <List<InkPath>, ScrollInk?>{};
  final _pending = <List<InkPath>, ui.Size>{};
  Set<List<InkPath>> _whiteInk = {};
  Timer? _timer;
  bool _waitingForIdle = false;

  ScrollInk? operator [](List<InkPath> marks) => _pages[marks];

  void prepare(
    Map<List<InkPath>, ui.Size> nearby, {
    required bool scrolling,
    Set<List<InkPath>> whiteInk = const {},
  }) {
    _pages.removeWhere((marks, entry) {
      if (nearby.containsKey(marks) &&
          whiteInk.contains(marks) == _whiteInk.contains(marks)) {
        return false;
      }
      entry?.image.dispose();
      return true;
    });
    _whiteInk = whiteInk;
    // The viewport supplies nearest-first order. Reprioritize on a reversal.
    final previous = _pending.keys.firstOrNull;
    _pending.clear();
    for (final marks in nearby.keys) {
      if (!_pages.containsKey(marks)) _pending[marks] = nearby[marks]!;
    }
    if (previous != _pending.keys.firstOrNull ||
        (scrolling && _waitingForIdle)) {
      _timer?.cancel();
      _timer = null;
    }
    if (_pending.isNotEmpty && _timer == null) {
      // Debounce edits, but start prefetch immediately during a drag or glide.
      _waitingForIdle = !scrolling;
      _timer = Timer(
        scrolling ? Duration.zero : const Duration(milliseconds: 150),
        _warm,
      );
    }
  }

  void _warm() {
    _timer = null;
    _waitingForIdle = false;
    final marks = _pending.keys.first;
    final size = _pending.remove(marks)!;
    _pages[marks] = _record(marks, size);
    if (_pending.isNotEmpty) {
      _timer = Timer(const Duration(milliseconds: 20), _warm);
    }
  }

  ScrollInk? _record(List<InkPath> marks, ui.Size size) {
    // Keep media live and maintain its exact stacking order.
    int start = 0, end = 0, run = 0;
    for (var i = 0; i < marks.length; i++) {
      if (marks[i].media != null) {
        run = i + 1;
      } else if (i + 1 - run > end - start) {
        start = run;
        end = i + 1;
      }
    }
    if (end - start < 48) return null;
    final scale = 1536 / size.longestSide;
    final width = math.max(1, (size.width * scale).round());
    final height = math.max(1, (size.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..scale(width / size.width, height / size.height);
    final white = _whiteInk.contains(marks);
    for (var i = start; i < end; i++) {
      marks[i].drawOn(canvas, const {}, white);
    }
    final picture = recorder.endRecording();
    try {
      return (
        image: picture.toImageSync(width, height),
        start: start,
        end: end,
      );
    } finally {
      picture.dispose();
    }
  }

  void dispose() {
    _timer?.cancel();
    for (final entry in _pages.values) {
      entry?.image.dispose();
    }
    _pages.clear();
    _pending.clear();
  }
}
