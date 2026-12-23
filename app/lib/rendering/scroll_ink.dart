import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'ink_path.dart';

typedef ScrollInk = ({ui.Image image, int start, int end});

// Keys are immutable committed lists, shared across active-page changes.
// Keep just three sheets, each at most 2048² RGBA pixels.
class ScrollInkCache {
  final _pages = <List<InkPath>, ScrollInk?>{};
  final _pending = <List<InkPath>, ui.Size>{};
  Timer? _timer;

  ScrollInk? operator [](List<InkPath> marks) => _pages[marks];

  void prepare(Map<List<InkPath>, ui.Size> nearby) {
    _pages.removeWhere((marks, entry) {
      if (nearby.containsKey(marks)) return false;
      entry?.image.dispose();
      return true;
    });
    _pending.removeWhere((marks, _) => !nearby.containsKey(marks));
    if (_pending.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
    for (final marks in nearby.keys) {
      if (!_pages.containsKey(marks)) _pending[marks] = nearby[marks]!;
    }
    if (_pending.isNotEmpty) {
      _timer ??= Timer(const Duration(milliseconds: 150), _warm);
    }
  }

  void _warm() {
    _timer = null;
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
    final scale = 2048 / size.longestSide;
    final width = math.max(1, (size.width * scale).round());
    final height = math.max(1, (size.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..scale(width / size.width, height / size.height);
    for (var i = start; i < end; i++) {
      marks[i].draw(canvas, const {});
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
