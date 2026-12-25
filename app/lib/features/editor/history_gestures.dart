import 'package:flutter/gestures.dart';

import '../../bridge/generated/api.dart';

enum CanvasShortcut { undo, redo, focus }

/// Observe the same touches as navigation. Only recognize a chord on final lift.
class HistoryGestures {
  final _starts = <int, Offset>{};
  final _ends = <int, Offset>{};
  Duration _start = Duration.zero;
  (int, Duration, Offset)? _last;
  bool _invalid = false;

  // Keep a swipe out of pan and pinch even as its fingers lift one by one.
  bool trackingSwipe(int mode) => mode == 2 && _starts.length == 3;

  void down(PointerDownEvent event, {required bool first}) {
    if (first) {
      _starts.clear();
      _ends.clear();
      _invalid = false;
      _start = event.timeStamp;
    }
    if (_ends.isNotEmpty ||
        event.timeStamp - _start > const Duration(milliseconds: 180)) {
      cancel();
    }
    _starts[event.pointer] = event.localPosition;
  }

  void cancel() {
    _invalid = true;
    _last = null;
  }

  void move(PointerMoveEvent event, int mode) {
    final start = _starts[event.pointer];
    if (start == null) return;
    final delta = event.localPosition - start;
    if (delta.distance > 14 && !(trackingSwipe(mode) && delta.dy.abs() < 35)) {
      cancel();
    }
  }

  CanvasShortcut? end(
    PointerEvent event,
    EditorDefaults d, {
    required bool last,
  }) {
    if (event is! PointerUpEvent) {
      cancel();
    }
    _ends[event.pointer] = event.localPosition;
    if (!last) return null;
    final previous = _last;
    _last = null;
    final count = _starts.length;
    if (_invalid ||
        count < 2 ||
        count > 4 ||
        event.timeStamp - _start > const Duration(milliseconds: 550) ||
        !_starts.keys.every(_ends.containsKey)) {
      return null;
    }
    final deltas = _starts.entries.map((e) => _ends[e.key]! - e.value);
    if (count == 3 && d.historyGesture == 2) {
      if (deltas.every((v) => v.dx < -55 && v.dy.abs() < 35)) {
        return CanvasShortcut.undo;
      }
      if (deltas.every((v) => v.dx > 55 && v.dy.abs() < 35)) {
        return CanvasShortcut.redo;
      }
      return null;
    }
    if (event.timeStamp - _start > const Duration(milliseconds: 300) ||
        deltas.any((v) => v.distance > 14)) {
      return null;
    }
    if (count == 4) return d.focusTap ? CanvasShortcut.focus : null;
    if (d.historyGesture >= 2) return null;
    if (d.historyGesture == 1) {
      final center = _starts.values.reduce((a, b) => a + b) / count.toDouble();
      if (previous == null ||
          previous.$1 != count ||
          _start - previous.$2 > const Duration(milliseconds: 350) ||
          (previous.$3 - center).distance > 65) {
        _last = (count, event.timeStamp, center);
        return null;
      }
    }
    return count == 2 ? CanvasShortcut.undo : CanvasShortcut.redo;
  }
}
