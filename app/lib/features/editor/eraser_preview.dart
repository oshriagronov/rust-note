import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../rendering/ink_path.dart';

/// Only the current sweep is speculative. Rust still owns the committed paths.
class EraserPreview {
  static const _maxLayers = 16;
  static const _cell = 96;
  final _layers = List.generate(_maxLayers, (_) => ValueNotifier(0));
  final _dirty = <int>{};
  final _touched = <int>{};
  final _cells = <(int, int), List<int>>{};
  final _large = <int>[];
  final _candidates = <int>{};
  final _hidden = <InkPath>{};
  final _cuts = <InkPath, InkPath>{};
  Offset? _previous;

  bool get active => _previous != null;
  bool hidden(InkPath mark) => _hidden.contains(mark);
  Path? cut(InkPath mark) => _cuts[mark]?.path;
  int groupSize(int count) =>
      math.max(32, (count + _maxLayers - 1) ~/ _maxLayers);
  Listenable layer(int index) => _layers[index];

  // Cap work for unusually long strokes and jumps across an infinite canvas.
  bool _visit(Rect bounds, void Function((int, int)) visit) {
    final left = (bounds.left / _cell).floor(),
        right = (bounds.right / _cell).floor();
    final top = (bounds.top / _cell).floor(),
        bottom = (bounds.bottom / _cell).floor();
    if ((right - left + 1) * (bottom - top + 1) > 64) return false;
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        visit((x, y));
      }
    }
    return true;
  }

  void _index(List<InkPath> marks) {
    for (var i = 0; i < marks.length; i++) {
      final mark = marks[i];
      if (mark.media != null) continue;
      if (!_visit(mark.bounds, (key) => (_cells[key] ??= []).add(i))) {
        _large.add(i);
      }
    }
  }

  void extend(List<InkPath> marks, Offset point, double width, bool partial) {
    if (point == _previous) return;
    if (_previous == null) _index(marks);
    final start = _previous ?? point;
    _previous = point;
    final radius = width / 2;
    final bounds = Rect.fromPoints(start, point).inflate(radius);
    _candidates
      ..clear()
      ..addAll(_large);
    if (!_visit(bounds, (key) {
      final entries = _cells[key];
      if (entries != null) _candidates.addAll(entries);
    })) {
      _candidates.addAll(Iterable.generate(marks.length));
    }
    final size = groupSize(marks.length);
    for (final i in _candidates) {
      final mark = marks[i];
      if (_hidden.contains(mark) ||
          !bounds.overlaps(mark.bounds) ||
          !mark.touches(start, point, radius)) {
        continue;
      }
      if (partial) {
        // Append only this capsule. Never join across an untouched interval.
        final mask = _cuts[mark] ??= InkPath(rgb: 0, opacity: 1);
        mask
          ..startSegment()
          ..add(start, radius)
          ..add(point, radius);
      } else {
        _hidden.add(mark);
      }
      _dirty.add(i ~/ size);
    }
    for (final index in _dirty) {
      _layers[index].value++;
    }
    _touched.addAll(_dirty);
    _dirty.clear();
  }

  void clear() {
    if (!active) return;
    _previous = null;
    _cells.clear();
    _large.clear();
    _candidates.clear();
    _hidden.clear();
    _cuts.clear();
    for (final index in _touched) {
      _layers[index].value++;
    }
    _touched.clear();
  }

  void dispose() {
    for (final layer in _layers) {
      layer.dispose();
    }
  }
}
