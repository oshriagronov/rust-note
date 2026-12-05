import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'editor_controller.dart';
import 'stroke_capture.dart';

const writingSurfaceKey = ValueKey('writing-surface');
const lassoSelectionKey = ValueKey('lasso-selection');

class WritingCanvas extends StatefulWidget {
  const WritingCanvas({
    required this.controller,
    required this.accessibilityLabel,
    required this.onContact,
    super.key,
  });

  final EditorController controller;
  final String accessibilityLabel;
  final VoidCallback onContact;

  @override
  State<WritingCanvas> createState() => _WritingCanvasState();
}

class _WritingCanvasState extends State<WritingCanvas> {
  final _fingers = <int, Offset>{};
  _PageView? _gestureView;
  _PageView? _inkView;
  PointerDownEvent? _ink;
  bool _navigating = false;

  EditorController get _controller => widget.controller;

  static const _maxLassoPoints = 256;
  Set<int> _selection = const {};
  List<Offset> _outline = [];
  Offset? _dragOrigin;
  Rect? _dragBounds;
  Offset _dragDelta = Offset.zero;
  List<InkPath>? _selectionSource;
  bool _selecting = false;
  bool _lassoGesture = false;

  bool get _usingLasso => _controller.tool == WritingTool.lasso;
  bool get _fingerEdits => _controller.fingerDrawing || _usingLasso;

  Rect? get _selectionBounds {
    Rect? bounds;
    for (final ink in _controller.committed.value) {
      if (!_selection.contains(ink.id)) continue;
      final pathBounds = ink.path.getBounds();
      bounds = bounds?.expandToInclude(pathBounds) ?? pathBounds;
    }
    return bounds;
  }

  bool _startLasso(Offset position, _PageView view) {
    if (!_controller.canReopen || !_controller.canLasso || _selecting) {
      return false;
    }
    final bounds = _selectionBounds;
    setState(() {
      _lassoGesture = true;
      _selectionSource = _controller.committed.value;
      if (bounds != null &&
          bounds.inflate(10 / view.scale).contains(position)) {
        _dragOrigin = position;
        _dragBounds = bounds;
      } else {
        _selection = const {};
        _outline = [position];
      }
    });
    return true;
  }

  void _updateLasso(Offset position, _PageView view) {
    final origin = _dragOrigin;
    final bounds = _dragBounds;
    if (origin != null && bounds != null) {
      final delta = position - origin;
      final clamped = Offset(
        delta.dx.clamp(
          math.min(0.0, -bounds.left),
          math.max(0.0, view.page.width - bounds.right),
        ),
        delta.dy.clamp(
          math.min(0.0, -bounds.top),
          math.max(0.0, view.page.height - bounds.bottom),
        ),
      );
      if (clamped != _dragDelta) setState(() => _dragDelta = clamped);
    } else if (_outline.isNotEmpty &&
        (position - _outline.last).distance * view.scale >= 2) {
      final clamped = Offset(
        position.dx.clamp(0.0, view.page.width),
        position.dy.clamp(0.0, view.page.height),
      );
      if (clamped != _outline.last) {
        setState(() {
          if (_outline.length == _maxLassoPoints) {
            _outline = [
              for (var i = 0; i < _outline.length; i += 2) _outline[i],
              _outline.last,
            ];
          }
          _outline.add(clamped);
        });
      }
    }
  }

  Future<void> _finishLasso() async {
    final ids = _controller.committed.value
        .map((ink) => ink.id!)
        .where(_selection.contains)
        .toList();
    final outline = _outline;
    final move = _dragOrigin != null;
    final delta = _dragDelta;
    if (_selectionSource != _controller.committed.value || !_usingLasso) {
      setState(_resetLassoGesture);
      return;
    }
    setState(() {
      _selecting = true;
      _lassoGesture = false;
    });
    try {
      if (move) {
        await _controller.moveLasso(ids, delta);
      } else if (outline.length >= 3) {
        final selected = await _controller.selectLasso(outline);
        if (mounted &&
            _usingLasso &&
            _selectionSource == _controller.committed.value) {
          _selection = selected.toSet();
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _selecting = false;
          _resetLassoGesture();
        });
      }
    }
  }

  void _resetLassoGesture() {
    _lassoGesture = false;
    _outline = [];
    _dragOrigin = null;
    _dragBounds = null;
    _dragDelta = Offset.zero;
    _selectionSource = null;
  }

  void _down(PointerDownEvent event, _PageView view) {
    widget.onContact();
    if (event.kind == PointerDeviceKind.touch) {
      _fingers[event.pointer] = event.localPosition;
      if (_fingers.length > 1) {
        _navigating = true;
        if (_ink?.kind == PointerDeviceKind.touch) _cancelInk();
      }
      if (_navigating || !_fingerEdits) return;
    } else if (event.kind == PointerDeviceKind.stylus &&
        _ink?.kind == PointerDeviceKind.touch) {
      _cancelInk();
      _navigating = true;
    }

    final position = view.toPage(event.localPosition);
    if (_ink != null || !(Offset.zero & view.page).contains(position)) return;
    final editing = _usingLasso
        ? (event.kind == PointerDeviceKind.touch ||
                  event.kind == PointerDeviceKind.stylus) &&
              _startLasso(position, view)
        : _controller.start(event, position);
    if (editing) {
      _ink = event;
      _inkView = view;
    }
  }

  void _move(PointerMoveEvent event, _PageView layout) {
    final view = _current(layout);
    if (event.pointer == _ink?.pointer) {
      if (_fingers.containsKey(event.pointer)) {
        _fingers[event.pointer] = event.localPosition;
      }
      if (_inkView != view) {
        _cancelInk();
      } else {
        final position = view.toPage(event.localPosition);
        if (_lassoGesture) {
          _updateLasso(position, view);
        } else {
          _controller.move(event, position);
        }
      }
      return;
    }
    if (!_fingers.containsKey(event.pointer)) return;

    final old = _touchMetrics();
    _fingers[event.pointer] = event.localPosition;
    if (_ink != null || (_fingerEdits && !_navigating)) return;
    final next = _touchMetrics();
    final factor = old.span >= 1 ? next.span / old.span : 1.0;
    final updated = view.zoomAndPan(old.center, next.center, factor);
    if (updated != view) setState(() => _gestureView = updated);
  }

  ({Offset center, double span}) _touchMetrics() {
    final first = _fingers.values.first;
    if (_fingers.length == 1) return (center: first, span: 0);
    final second = _fingers.values.elementAt(1);
    return (center: (first + second) / 2, span: (first - second).distance);
  }

  void _end(PointerEvent event, _PageView layout) {
    _fingers.remove(event.pointer);
    if (_fingers.isEmpty) _navigating = false;
    if (event.pointer != _ink?.pointer) return;
    final view = _current(layout);
    if (event is PointerUpEvent && _inkView == view) {
      _ink = null;
      _inkView = null;
      final position = view.toPage(event.localPosition);
      if (_lassoGesture) {
        _updateLasso(position, view);
        unawaited(_finishLasso());
      } else {
        _controller.end(event, position);
      }
    } else {
      _cancelInk();
    }
  }

  void _cancelInk() {
    final ink = _ink!;
    _ink = null;
    _inkView = null;
    if (_lassoGesture) {
      setState(_resetLassoGesture);
    } else {
      _controller.cancel(ink.pointer);
    }
  }

  _PageView _current(_PageView layout) {
    final gesture = _gestureView;
    return gesture != null && gesture.viewport == layout.viewport
        ? gesture
        : layout;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.biggest.isEmpty) return const SizedBox.shrink();
        final page = _controller.page.size;
        final viewport = bounds.biggest;
        final fit = math.max(
          viewport.width / page.width,
          viewport.height / page.height,
        );
        final layout = (
          page: page,
          viewport: viewport,
          scale: fit,
          offset: Offset((viewport.width - page.width * fit) / 2, 0),
        );
        if (_gestureView?.viewport != viewport) _gestureView = null;
        final view = _current(layout);
        if (!_usingLasso) _selection = const {};
        final translate =
            _usingLasso && _selectionSource == _controller.committed.value
            ? _dragDelta
            : Offset.zero;
        final selectionBounds = _usingLasso ? _selectionBounds : null;
        final ink = _ink;
        if (ink != null && _inkView != view) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _ink == ink) _cancelInk();
          });
        }
        return Semantics(
          label: widget.accessibilityLabel,
          child: Listener(
            key: writingSurfaceKey,
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _down(event, _current(layout)),
            onPointerMove: (event) => _move(event, layout),
            onPointerUp: (event) => _end(event, layout),
            onPointerCancel: (event) => _end(event, layout),
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _PaperPainter(_controller.paper, view),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _InkPainter(
                        _controller.committed,
                        view,
                        moving: _selection,
                        delta: translate,
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _InkPainter(_controller.preview, view),
                      willChange: true,
                    ),
                  ),
                  if (_usingLasso &&
                      (_outline.isNotEmpty || selectionBounds != null))
                    RepaintBoundary(
                      child: CustomPaint(
                        key: selectionBounds == null ? null : lassoSelectionKey,
                        painter: _LassoPainter(
                          view,
                          List.of(_outline),
                          selectionBounds?.shift(translate),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

typedef _PageView = ({Size page, Size viewport, double scale, Offset offset});

extension on _PageView {
  Offset toPage(Offset point) => (point - offset) / scale;

  Rect get visiblePage =>
      (toPage(Offset.zero) & (viewport / scale)).intersect(Offset.zero & page);

  void apply(Canvas canvas) {
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);
    canvas.clipRect(Offset.zero & page);
  }

  _PageView zoomAndPan(Offset from, Offset to, double factor) {
    final widthFit = viewport.width / page.width;
    final heightFit = viewport.height / page.height;
    final zoom = (scale * factor)
        .clamp(math.min(widthFit, heightFit), math.max(widthFit, heightFit) * 5)
        .toDouble();
    final proposed = to - toPage(from) * zoom;

    double constrain(double origin, double extent) =>
        extent >= 0 ? extent / 2 : origin.clamp(extent, 0.0);

    return (
      page: page,
      viewport: viewport,
      scale: zoom,
      offset: Offset(
        constrain(proposed.dx, viewport.width - page.width * zoom),
        constrain(proposed.dy, viewport.height - page.height * zoom),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(
    this.ink,
    this.view, {
    this.moving = const {},
    this.delta = Offset.zero,
  }) : super(repaint: ink);

  final ValueListenable<List<InkPath>> ink;
  final Set<int> moving;
  final Offset delta;
  final _PageView view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final visible = view.visiblePage;
    for (final stroke in ink.value) {
      final shift = moving.contains(stroke.id) ? delta : Offset.zero;
      if (!visible.overlaps(stroke.path.getBounds().shift(shift))) continue;
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      canvas.drawPath(stroke.path, stroke.paint);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) =>
      oldDelegate.ink != ink ||
      oldDelegate.view != view ||
      oldDelegate.moving != moving ||
      oldDelegate.delta != delta;
}

class _LassoPainter extends CustomPainter {
  _LassoPainter(this.view, this.outline, this.bounds);

  final _PageView view;
  final List<Offset> outline;
  final Rect? bounds;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final path = Path();
    if (bounds case final selection?) {
      const color = Color(0xff6652aa);
      final rect = selection.inflate(5 / view.scale);
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: .09));
      path.addRect(rect);
    } else if (outline.isNotEmpty) {
      path.addPolygon(outline, outline.length >= 3);
    }
    final paint = Paint()
      ..color = const Color(0xff6652aa)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / view.scale;
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 9 / view.scale) {
        canvas.drawPath(
          metric.extractPath(start, start + 5 / view.scale),
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LassoPainter oldDelegate) =>
      oldDelegate.view != view ||
      oldDelegate.outline != outline ||
      oldDelegate.bounds != bounds;
}

class _PaperPainter extends CustomPainter {
  _PaperPainter(this.paper, this.view);

  final PagePaper paper;
  final _PageView view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final visible = view.visiblePage;
    canvas.drawRect(visible, Paint()..color = const Color(0xfffffefa));
    final line = Paint()
      ..color = const Color(0xffd8dde9)
      ..strokeWidth = 0.9;
    const spacing = 32.0;
    if (paper != PagePaper.blank) {
      for (
        var y = (visible.top / spacing).ceil() * spacing;
        y < visible.bottom;
        y += spacing
      ) {
        canvas.drawLine(
          Offset(visible.left, y),
          Offset(visible.right, y),
          line,
        );
      }
    }
    if (paper == PagePaper.grid) {
      for (
        var x = (visible.left / spacing).ceil() * spacing;
        x < visible.right;
        x += spacing
      ) {
        canvas.drawLine(
          Offset(x, visible.top),
          Offset(x, visible.bottom),
          line,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) =>
      oldDelegate.paper != paper || oldDelegate.view != view;
}
