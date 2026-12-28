import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'ink_path.dart';

typedef ScrollInk = ({ui.Image image, int start, int end});
typedef _Base = ({
  List<InkPath> marks,
  ui.Size size,
  bool white,
  ScrollInk ink,
});

// Keys are immutable committed lists, shared across active-page changes.
// Five 1536² RGBA sheets use at most 45 MiB of pixel data. A sheet waiting for
// appended ink also keeps the image it will extend.
class ScrollInkCache {
  final _pages = <List<InkPath>, ScrollInk?>{};
  final _pending = <List<InkPath>, ui.Size>{};
  final _sizes = <List<InkPath>, ui.Size>{};
  // Superseded images whose marks are an exact prefix of a pending sheet.
  final _bases = <List<InkPath>, _Base>{};
  Set<List<InkPath>> _whiteInk = {};
  Timer? _timer;
  bool _waitingForIdle = false;

  ScrollInk? operator [](List<InkPath> marks) => _pages[marks];

  void prepare(
    Map<List<InkPath>, ui.Size> nearby, {
    required bool scrolling,
    Set<List<InkPath>> whiteInk = const {},
  }) {
    final retired = _bases.values.toList();
    _bases.clear();
    _pages.removeWhere((marks, entry) {
      final white = _whiteInk.contains(marks);
      if (nearby.containsKey(marks) && whiteInk.contains(marks) == white) {
        return false;
      }
      final size = _sizes.remove(marks)!;
      if (entry != null) {
        retired.add((marks: marks, size: size, white: white, ink: entry));
      }
      return true;
    });
    _whiteInk = whiteInk;
    // The viewport supplies nearest-first order. Reprioritize on a reversal.
    final previous = _pending.keys.firstOrNull;
    _pending.clear();
    for (final marks in nearby.keys) {
      if (_pages.containsKey(marks)) continue;
      final size = _pending[marks] = nearby[marks]!;
      final base = retired.indexWhere((old) => _extends(old, marks, size));
      if (base >= 0) _bases[marks] = retired.removeAt(base);
    }
    for (final old in retired) {
      old.ink.image.dispose();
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

  // Appending handwriting leaves every earlier pixel and its order unchanged.
  bool _extends(_Base old, List<InkPath> marks, ui.Size size) {
    final count = old.marks.length;
    if (old.size != size ||
        old.white != _whiteInk.contains(marks) ||
        old.ink.end != count ||
        count > marks.length) {
      return false;
    }
    for (var i = 0; i < count; i++) {
      if (!identical(old.marks[i], marks[i])) return false;
    }
    for (var i = count; i < marks.length; i++) {
      if (marks[i].media != null) return false;
    }
    return true;
  }

  void _warm() {
    _timer = null;
    _waitingForIdle = false;
    final marks = _pending.keys.first;
    final size = _pending.remove(marks)!;
    final base = _bases.remove(marks)?.ink;
    _pages[marks] = _record(marks, size, base);
    _sizes[marks] = size;
    // The recorded picture retains the pixels it still needs.
    base?.image.dispose();
    if (_pending.isNotEmpty) {
      _timer = Timer(const Duration(milliseconds: 20), _warm);
    }
  }

  ScrollInk? _record(List<InkPath> marks, ui.Size size, ScrollInk? base) {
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
    final canvas = ui.Canvas(recorder);
    if (base != null) {
      // Copy pixels one to one so repeated appends never soften older ink.
      canvas.drawImage(base.image, ui.Offset.zero, ui.Paint());
    }
    canvas.scale(width / size.width, height / size.height);
    final white = _whiteInk.contains(marks);
    for (var i = base?.end ?? start; i < end; i++) {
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
    for (final base in _bases.values) {
      base.ink.image.dispose();
    }
    _bases.clear();
    _sizes.clear();
    _pages.clear();
    _pending.clear();
  }
}
