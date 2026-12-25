import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/features/editor/history_gestures.dart';
import 'package:rust_note/features/library/editor_settings.dart';

void main() {
  test(
    'history and focus gestures require the selected touch count and motion',
    () {
      final gestures = HistoryGestures();
      var elapsed = Duration.zero;
      CanvasShortcut? perform(
        int count, {
        int mode = 0,
        double swipe = 0,
        bool pinch = false,
        bool cancel = false,
        bool focus = true,
      }) {
        final defaults = defaultEditor.copyWith(
          historyGesture: mode,
          focusTap: focus,
        );
        Offset start(int i) => Offset(100.0 * i, 200);
        Offset end(int i) =>
            start(i) + Offset(pinch ? (i == 0 ? -30 : 30) : swipe, 0);
        for (var i = 0; i < count; i++) {
          gestures.down(
            PointerDownEvent(
              pointer: i,
              position: start(i),
              timeStamp: elapsed,
            ),
            first: i == 0,
          );
        }
        elapsed += const Duration(milliseconds: 80);
        for (var i = 0; i < count; i++) {
          gestures.move(
            PointerMoveEvent(pointer: i, position: end(i), timeStamp: elapsed),
            mode,
          );
        }
        if (cancel) gestures.cancel();
        CanvasShortcut? result;
        for (var i = 0; i < count; i++) {
          result = gestures.end(
            PointerUpEvent(pointer: i, position: end(i), timeStamp: elapsed),
            defaults,
            last: i == count - 1,
          );
          if (i < count - 1) expect(result, isNull);
        }
        return result;
      }

      expect(perform(1), isNull);
      expect(perform(2), CanvasShortcut.undo);
      expect(perform(3), CanvasShortcut.redo);
      expect(perform(2, pinch: true), isNull);
      expect(perform(2, cancel: true), isNull);
      expect(perform(2, mode: 1), isNull);
      elapsed += const Duration(milliseconds: 400);
      expect(perform(2, mode: 1), isNull);
      expect(perform(2, mode: 1), CanvasShortcut.undo);
      expect(perform(3, mode: 2, swipe: -80), CanvasShortcut.undo);
      expect(perform(3, mode: 2, swipe: 80), CanvasShortcut.redo);
      expect(perform(3, mode: 3), isNull);
      expect(perform(4), CanvasShortcut.focus);
      expect(perform(4, focus: false), isNull);
    },
  );

  test('cancel, late contacts and distant taps break a double tap', () {
    final gestures = HistoryGestures();
    final defaults = defaultEditor.copyWith(historyGesture: 1);
    CanvasShortcut? tap(
      int ms, {
      double x = 0,
      int delay = 0,
      bool cancel = false,
    }) {
      for (final i in [1, 2]) {
        gestures.down(
          PointerDownEvent(
            pointer: i,
            position: Offset(x + 60 * i, 100),
            timeStamp: Duration(milliseconds: ms + (i - 1) * delay),
          ),
          first: i == 1,
        );
      }
      final end = Duration(milliseconds: ms + delay + 30);
      expect(
        gestures.end(
          cancel
              ? PointerCancelEvent(pointer: 1, timeStamp: end)
              : PointerUpEvent(
                  pointer: 1,
                  position: Offset(x + 60, 100),
                  timeStamp: end,
                ),
          defaults,
          last: false,
        ),
        isNull,
      );
      return gestures.end(
        PointerUpEvent(
          pointer: 2,
          position: Offset(x + 120, 100),
          timeStamp: end,
        ),
        defaults,
        last: true,
      );
    }

    expect(tap(0), isNull);
    expect(tap(70, cancel: true), isNull);
    expect(tap(140), isNull);
    expect(tap(210, x: 200), isNull);
    expect(tap(680, x: 200), isNull);
    expect(tap(750, x: 200, delay: 200), isNull);
    expect(tap(1000, x: 200), isNull);
    expect(tap(1100, x: 200), CanvasShortcut.undo);
  });
}
