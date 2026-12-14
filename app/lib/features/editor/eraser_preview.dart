import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../rendering/ink_path.dart';

/// Only the current sweep is speculative. Rust still owns the committed paths.
class EraserPreview extends ChangeNotifier {
  final _remaining = <InkPath, Path>{};
  // Bounds are stable for the duration of one sweep.
  final _bounds = <InkPath, Rect>{};
  Offset? _previous;

  Path? remaining(InkPath mark) => _remaining[mark];

  void extend(List<InkPath> marks, Offset point, double width, bool partial) {
    if (point == _previous) return;
    final start = _previous ?? point;
    _previous = point;
    final radius = width / 2;
    final bounds = Rect.fromPoints(start, point).inflate(radius);
    // Match the round caps of a single segment, including the initial tap.
    final segment = InkPath(rgb: 0, opacity: 1)
      ..add(start, radius)
      ..add(point, radius);
    var changed = false;
    for (final mark in marks) {
      if (mark.media != null) continue;
      final markBounds = _bounds[mark] ??= mark.bounds;
      if (!bounds.overlaps(markBounds)) continue;
      final visible = _remaining[mark] ?? mark.path;
      if (visible.getBounds().isEmpty) continue;
      if (Path.combine(
        PathOperation.intersect,
        visible,
        segment.path,
      ).getBounds().isEmpty) {
        continue;
      }
      _remaining[mark] = partial
          ? Path.combine(PathOperation.difference, visible, segment.path)
          : Path();
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void clear() {
    _previous = null;
    _bounds.clear();
    if (_remaining.isEmpty) return;
    _remaining.clear();
    notifyListeners();
  }
}
