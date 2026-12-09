import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'selection_overlay.dart';
import 'stroke_capture.dart';

export 'selection_overlay.dart' show lassoSelectionKey, SelectionHandle;

const writingSurfaceKey = ValueKey('writing-surface');

enum _LassoAction { copy, cut, delete, paste }

typedef _LassoTap = ({
  Offset position,
  Duration time,
  PointerDeviceKind kind,
  bool inside,
});

class WritingCanvas extends StatefulWidget {
  const WritingCanvas({
    required this.controller,
    required this.label,
    required this.accessibilityLabel,
    required this.onContact,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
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
  _SelectionDrag? _drag;
  SelectionTransform _transform = identityTransform;
  List<InkPath>? _selectionSource;
  bool _selecting = false;
  bool _lassoMoved = false;
  _LassoTap? _lastLassoTap;
  Offset? _lassoMenu;
  WritingTool? _inkTool;
  ShapeInput? _shape;
  List<InkPath>? _shapeSource;

  bool get _usingLasso => _controller.tool == WritingTool.lasso;
  bool get _fingerEdits => _controller.fingerDrawing || _usingLasso;

  Rect? get _selectionBounds {
    if (_selection.isEmpty || _selectionSource != _controller.committed.value) {
      return null;
    }
    Rect? bounds;
    for (final ink in _controller.committed.value) {
      if (!_selection.contains(ink.id)) continue;
      final pathBounds = ink.path.getBounds();
      bounds = bounds?.expandToInclude(pathBounds) ?? pathBounds;
    }
    return bounds;
  }

  List<int> get _selectedIds => _selection.toList()..sort();

  Rect _frameBounds(Rect ink, _PageView view) => Rect.fromCenter(
    center: ink.center,
    width: math.max(28 / view.scale, ink.width + 10 / view.scale),
    height: math.max(28 / view.scale, ink.height + 10 / view.scale),
  );

  SelectionFrame _frame(
    Rect bounds,
    _PageView view,
    SelectionTransform transform,
  ) => SelectionFrame(
    rectCorners(_frameBounds(bounds, view))
        .map((p) => view.toScreen(transform.apply(p)))
        .toList(),
    view.viewport,
  );

  bool _startLasso(Offset position, _PageView view) {
    if (!_controller.canReopen || !_controller.canLasso || _selecting) {
      return false;
    }
    final bounds = _selectionBounds;
    if (bounds != null) {
      final handle = _frame(
        bounds,
        view,
        identityTransform,
      ).hit(view.toScreen(position));
      final frame = _frameBounds(bounds, view);
      if (handle != null || frame.contains(position)) {
        setState(() {
          _lassoMenu = null;
          _drag = _SelectionDrag(position, bounds, frame, handle);
        });
        return true;
      }
    }
    setState(() {
      _lassoMenu = null;
      if (_selectionSource != _controller.committed.value) {
        _selection = const {};
      }
      _selectionSource = _controller.committed.value;
      _outline = [_clampToPage(position, view.page)];
    });
    return true;
  }

  void _updateLasso(Offset position, _PageView view) {
    if (_drag case final drag?) {
      final transform = drag.transform(position, view.page);
      if (transform != null && transform != _transform) {
        setState(() => _transform = transform);
      }
    } else if (_outline.isNotEmpty &&
        (position - _outline.last).distance * view.scale >= 2) {
      final clamped = _clampToPage(position, view.page);
      if (clamped == _outline.last) return;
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

  void _trackLassoMovement(PointerDownEvent down, PointerEvent event) {
    final slop = down.kind == PointerDeviceKind.stylus ? 3.0 : 8.0;
    _lassoMoved |= (event.localPosition - down.localPosition).distance > slop;
  }

  bool _handleLassoTap(PointerDownEvent down, PointerUpEvent up) {
    _trackLassoMovement(down, up);
    if (_lassoMoved ||
        _drag?.handle != null ||
        up.timeStamp - down.timeStamp > kDoubleTapTimeout ||
        _selectionSource != _controller.committed.value) {
      _lastLassoTap = null;
      return false;
    }
    final inside = _drag != null;
    final tap = (
      position: up.localPosition,
      time: up.timeStamp,
      kind: up.kind,
      inside: inside,
    );
    final previous = _lastLassoTap;
    final doubleTap =
        previous != null &&
        previous.inside == inside &&
        previous.kind == tap.kind &&
        tap.time - previous.time <= kDoubleTapTimeout &&
        (tap.position - previous.position).distance <= kDoubleTapSlop;
    setState(() {
      if (!inside) _clearSelection();
      _resetLassoGesture();
      _lastLassoTap = doubleTap ? null : tap;
      if (doubleTap && (inside || _controller.hasSelectionClipboard)) {
        _lassoMenu = tap.position;
      }
    });
    return true;
  }

  Future<void> _finishLasso() async {
    if (_selectionSource != _controller.committed.value || !_usingLasso) {
      setState(_resetLassoGesture);
      return;
    }
    if (_drag == null && _outline.length < 3) {
      setState(() {
        _clearSelection();
        _resetLassoGesture();
      });
      return;
    }
    final outline = _outline;
    final transform = _transform;
    setState(() => _selecting = true);
    try {
      if (_drag != null && transform != identityTransform) {
        await _controller.transformLasso(_selectedIds, transform);
        if (mounted && _usingLasso) {
          _selectionSource = _controller.committed.value;
        }
      } else if (_drag == null) {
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
    _outline = [];
    _drag = null;
    _transform = identityTransform;
    _lassoMoved = false;
  }

  void _clearSelection() {
    _selection = const {};
    _selectionSource = null;
  }

  Future<void> _runLassoAction(_LassoAction action, _PageView view) async {
    final anchor = _lassoMenu;
    if (anchor == null || !_usingLasso || !_controller.canReopen) return;
    setState(() => _lassoMenu = null);
    if (action == _LassoAction.paste) {
      final ids = await _controller.pasteLasso(
        _clampToPage(view.toPage(anchor), view.page),
      );
      if (mounted && _usingLasso && ids.isNotEmpty) {
        setState(() {
          _selection = ids.toSet();
          _selectionSource = _controller.committed.value;
        });
      }
      return;
    }
    if (_selectionSource != _controller.committed.value) return;
    final ids = _selectedIds;
    if (action == _LassoAction.delete) {
      await _controller.deleteLasso(ids);
    } else {
      await _controller.copyLasso(ids, cut: action == _LassoAction.cut);
    }
    if (mounted &&
        _usingLasso &&
        _controller.editError == null &&
        action != _LassoAction.copy) {
      setState(_clearSelection);
      if (action == _LassoAction.delete) {
        _controller.selectTool(WritingTool.pen);
      }
    }
  }

  Widget _buildLassoMenu(Offset anchor, SelectionFrame? frame, _PageView view) {
    final label = widget.label;
    final items = frame == null
        ? [(_LassoAction.paste, Icons.content_paste, label('Paste', 'הדבקה'))]
        : [
            (_LassoAction.copy, Icons.content_copy, label('Copy', 'העתקה')),
            (_LassoAction.cut, Icons.content_cut, label('Cut', 'גזירה')),
            (
              _LassoAction.delete,
              Icons.delete_outline,
              label('Delete', 'מחיקה'),
            ),
          ];
    final size = Size(
      math.min(168, view.viewport.width),
      48.0 * items.length + 4,
    );
    final rect =
        frame?.menuRect(view.viewport, size) ??
        (Offset(
              (anchor.dx - size.width / 2).clamp(
                0,
                view.viewport.width - size.width,
              ),
              (anchor.dy + 12).clamp(
                0,
                math.max(0, view.viewport.height - size.height),
              ),
            ) &
            size);
    return Positioned.fromRect(
      rect: rect,
      child: EditorPalette(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (action, icon, title) in items)
              Expanded(
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  onPressed: () => _runLassoAction(action, view),
                  icon: Icon(icon),
                  label: Text(title),
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool _startShape(Offset position) {
    if (!_controller.canReopen ||
        _controller.commitShape == null ||
        _shape != null) {
      return false;
    }
    final point = EraserPoint(x: position.dx, y: position.dy);
    setState(() {
      _shapeSource = _controller.committed.value;
      _shape = ShapeInput(
        kind: _controller.shape,
        start: point,
        end: point,
        width: _controller.shapeWidth,
        rgb: _controller.shapeColor,
      );
    });
    return true;
  }

  void _updateShape(Offset position, _PageView view) {
    final draft = _shape!;
    final end = _clampToPage(position, view.page);
    setState(
      () => _shape = ShapeInput(
        kind: draft.kind,
        start: draft.start,
        end: EraserPoint(x: end.dx, y: end.dy),
        width: draft.width,
        rgb: draft.rgb,
      ),
    );
  }

  Future<void> _finishShape(double scale) async {
    final shape = _shape!;
    final dx = (shape.start.x - shape.end.x).abs() * scale;
    final dy = (shape.start.y - shape.end.y).abs() * scale;
    try {
      if (_shapeSource == _controller.committed.value &&
          (shape.kind == ShapeKind.line
              ? math.max(dx, dy) >= 3
              : dx >= 3 && dy >= 3)) {
        await _controller.drawShape(shape);
      }
    } finally {
      if (mounted) setState(_resetShape);
    }
  }

  void _resetShape() {
    _shape = null;
    _shapeSource = null;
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
    if (_ink != null) return;
    final tool = _controller.tool;
    final isPage = (Offset.zero & view.page).contains(position);
    final penOrTouch =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus;
    final editing = switch (tool) {
      WritingTool.lasso =>
        penOrTouch &&
            (isPage || _selectionBounds != null) &&
            _startLasso(position, view),
      WritingTool.shape => isPage && penOrTouch && _startShape(position),
      _ => isPage && _controller.start(event, position),
    };
    if (editing) {
      _ink = event;
      _inkView = view;
      _inkTool = tool;
    }
  }

  void _move(PointerMoveEvent event, _PageView layout) {
    final view = _current(layout);
    if (event.pointer == _ink?.pointer) {
      if (_fingers.containsKey(event.pointer)) {
        _fingers[event.pointer] = event.localPosition;
      }
      if (_inkView != view || _inkTool != _controller.tool) {
        _cancelInk();
      } else {
        final position = view.toPage(event.localPosition);
        switch (_inkTool) {
          case WritingTool.lasso:
            _trackLassoMovement(_ink!, event);
            _updateLasso(position, view);
          case WritingTool.shape:
            _updateShape(position, view);
          default:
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
    final down = _ink;
    if (down == null || event.pointer != down.pointer) return;
    final view = _current(layout);
    if (event is PointerUpEvent &&
        _inkView == view &&
        _inkTool == _controller.tool) {
      _ink = null;
      _inkView = null;
      final position = view.toPage(event.localPosition);
      switch (_inkTool) {
        case WritingTool.lasso:
          if (!_handleLassoTap(down, event)) {
            _updateLasso(position, view);
            unawaited(_finishLasso());
          }
        case WritingTool.shape:
          _updateShape(position, view);
          unawaited(_finishShape(view.scale));
        default:
          _controller.end(event, position);
      }
      _inkTool = null;
    } else {
      _cancelInk();
    }
  }

  void _cancelInk() {
    final ink = _ink!;
    _ink = null;
    _inkView = null;
    switch (_inkTool) {
      case WritingTool.lasso:
        setState(() {
          _lastLassoTap = null;
          _resetLassoGesture();
        });
      case WritingTool.shape:
        setState(_resetShape);
      default:
        _controller.cancel(ink.pointer);
    }
    _inkTool = null;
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
        if (!_usingLasso ||
            (_ink == null &&
                !_selecting &&
                _selectionSource != null &&
                _selectionSource != _controller.committed.value)) {
          _clearSelection();
          _lastLassoTap = null;
          _lassoMenu = null;
        }
        final selectionBounds = _usingLasso && _outline.isEmpty
            ? _selectionBounds
            : null;
        final frame = selectionBounds == null
            ? null
            : _frame(_drag?.bounds ?? selectionBounds, view, _transform);
        final shape =
            _controller.tool == WritingTool.shape &&
                _shapeSource == _controller.committed.value
            ? _shape
            : null;
        final ink = _ink;
        if (ink != null && (_inkView != view || _inkTool != _controller.tool)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _ink == ink) _cancelInk();
          });
        }
        return Semantics(
          label: widget.accessibilityLabel,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  key: writingSurfaceKey,
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => _down(event, _current(layout)),
                  onPointerMove: (event) => _move(event, layout),
                  onPointerUp: (event) => _end(event, layout),
                  onPointerCancel: (event) => _end(event, layout),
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
                            moving: frame == null ? const {} : _selection,
                            transform: frame == null
                                ? identityTransform
                                : _transform,
                          ),
                        ),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _InkPainter(_controller.preview, view),
                          willChange: true,
                        ),
                      ),
                      if (shape != null)
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: _ShapePainter(view, shape),
                          ),
                        ),
                      if (_usingLasso && (_outline.isNotEmpty || frame != null))
                        LassoOverlay(
                          trace: _outline.map(view.toScreen).toList(),
                          frame: frame,
                          rotateLabel: widget.label(
                            'Rotate selection',
                            'סיבוב הבחירה',
                          ),
                        ),
                    ],
                  ),
                ),
                if (_lassoMenu case final anchor?
                    when _drag == null && !_selecting && _controller.canReopen)
                  _buildLassoMenu(anchor, frame, view),
              ],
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
  Offset toScreen(Offset point) => point * scale + offset;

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
    this.transform = identityTransform,
  }) : super(repaint: ink);

  final ValueListenable<List<InkPath>> ink;
  final Set<int> moving;
  final SelectionTransform transform;
  final _PageView view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final visible = view.visiblePage;
    for (final stroke in ink.value) {
      if (transform != identityTransform && moving.contains(stroke.id)) {
        canvas.save();
        transform.applyTo(canvas);
        canvas.drawPath(stroke.path, stroke.paint);
        canvas.restore();
      } else if (visible.overlaps(stroke.path.getBounds())) {
        canvas.drawPath(stroke.path, stroke.paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) =>
      oldDelegate.ink != ink ||
      oldDelegate.view != view ||
      oldDelegate.moving != moving ||
      oldDelegate.transform != transform;
}

Offset _clampToPage(Offset position, Size page) => Offset(
  position.dx.clamp(0.0, page.width),
  position.dy.clamp(0.0, page.height),
);

class _SelectionDrag {
  const _SelectionDrag(this.origin, this.bounds, this.frame, this.handle);

  final Offset origin;
  final Rect bounds;
  final Rect frame;
  final SelectionHandle? handle;

  SelectionTransform? transform(Offset position, Size page) {
    final handle = this.handle;
    var a = 1.0;
    var b = 0.0;
    var offset = position - origin;
    if (handle == SelectionHandle.rotate) {
      final center = frame.center;
      final start = origin - center;
      final end = position - center;
      if (end.distanceSquared < 1e-8) return null;
      final angle = end.direction - start.direction;
      a = math.cos(angle);
      b = math.sin(angle);
      offset = _around(center, a, b);
    } else if (handle != null) {
      final corners = rectCorners(frame);
      final anchor = corners[(handle.index + 2) % 4];
      final diagonal = corners[handle.index] - anchor;
      final displaced = diagonal + offset;
      a =
          ((displaced.dx * diagonal.dx + displaced.dy * diagonal.dy) /
                  diagonal.distanceSquared)
              .clamp(.125, 8.0);
      offset = _around(anchor, a, b);
    }

    final proposed = SelectionTransform(
      a: a,
      b: b,
      tx: offset.dx,
      ty: offset.dy,
    );
    final next = boundsOf(rectCorners(bounds).map(proposed.apply).toList());
    // Existing marks may have caps that extend past the paper.
    final left = math.min(0.0, bounds.left);
    final top = math.min(0.0, bounds.top);
    final right = math.max(page.width, bounds.right);
    final bottom = math.max(page.height, bounds.bottom);
    if (next.width > right - left || next.height > bottom - top) return null;
    double correction(double minimum, double maximum) =>
        0.0.clamp(minimum, math.max(minimum, maximum));
    return SelectionTransform(
      a: a,
      b: b,
      tx: offset.dx + correction(left - next.left, right - next.right),
      ty: offset.dy + correction(top - next.top, bottom - next.bottom),
    );
  }

  Offset _around(Offset anchor, double a, double b) =>
      anchor -
      Offset(a * anchor.dx - b * anchor.dy, b * anchor.dx + a * anchor.dy);
}

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.view, this.shape);

  final _PageView view;
  final ShapeInput shape;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final start = Offset(shape.start.x, shape.start.y);
    final end = Offset(shape.end.x, shape.end.y);
    final bounds = Rect.fromPoints(start, end);
    final paint = Paint()
      ..color = Color(0xff000000 | shape.rgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = shape.width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    switch (shape.kind) {
      case ShapeKind.line:
        canvas.drawLine(start, end, paint);
      case ShapeKind.rectangle:
        canvas.drawRect(bounds, paint);
      case ShapeKind.ellipse:
        canvas.drawOval(bounds, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShapePainter oldDelegate) =>
      oldDelegate.shape != shape || oldDelegate.view != view;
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
    paintPaper(canvas, visible, paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) =>
      oldDelegate.paper != paper || oldDelegate.view != view;
}
