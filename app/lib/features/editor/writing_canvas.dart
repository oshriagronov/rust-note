import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import 'history_gestures.dart';
import '../../platform/zoom_haptics.dart';
import '../../rendering/artwork_images.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import '../../rendering/scroll_ink.dart';
import 'document_view.dart';
import 'editor_controller.dart';
import '../../popup_menu.dart';
import 'editor_toolbar.dart';
import 'eraser_preview.dart';
import 'laser.dart';
import 'selection_overlay.dart';
import 'stroke_capture.dart';
import 'shape_controls.dart';

export 'selection_overlay.dart' show lassoSelectionKey, SelectionHandle;

const writingSurfaceKey = ValueKey('writing-surface');

enum _StylusHold { squeeze, barrel, hover, contact }

// In the persisted order of Settings → Notebook editor → Gestures.
enum _StylusAction { eraser, previous, undo, options, none }

enum _LassoAction { copy, cut, delete, paste }

typedef _LassoTap = ({
  Offset position,
  Duration time,
  PointerDeviceKind kind,
  bool inside,
});

typedef _SelectionTap = ({
  PointerDownEvent down,
  DocumentView document,
  WritingTool tool,
  int? pastePageIndex,
  ({int pageIndex, InkPath mark})? hit,
});

class WritingCanvas extends StatefulWidget {
  const WritingCanvas({
    required this.controller,
    required this.label,
    required this.accessibilityLabel,
    required this.topInset,
    required this.onContact,
    this.onFocus,
    this.onOptions,
    this.onAddPage,
    this.onPageScroll,
    required this.onInsertText,
    this.editingTextId,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final String accessibilityLabel;
  final double topInset;
  final VoidCallback onContact;
  final VoidCallback? onFocus, onOptions;

  /// Appends a page. Null while the notebook cannot take one.
  final Future<void> Function()? onAddPage;
  final VoidCallback? onPageScroll;
  final int? editingTextId;
  final void Function(Offset, PaperViewport, InkPath?) onInsertText;

  @override
  State<WritingCanvas> createState() => WritingCanvasState();
}

class WritingCanvasState extends State<WritingCanvas>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _stylus = MethodChannel('org.rustnote/stylus');
  _StylusHold? _hold;
  final _gestures = HistoryGestures();
  _StylusAction get _stylusAction =>
      _StylusAction.values[_controller.editorDefaults?.stylusAction ?? 0];

  void _shortcut(CanvasShortcut? action) {
    if (_ink != null) return;
    switch (action) {
      case CanvasShortcut.undo:
        if (_controller.canReopen && _controller.canUndo) {
          unawaited(_controller.editHistory(PageEdit.undo));
        }
      case CanvasShortcut.redo:
        if (_controller.canReopen && _controller.canRedo) {
          unawaited(_controller.editHistory(PageEdit.redo));
        }
      case CanvasShortcut.focus:
        widget.onFocus?.call();
      case null:
        return;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointerRemoved);
    _stylus.setMethodCallHandler((call) async {
      if (call.method == 'hoverExit') {
        _endHover();
        return;
      }
      if (call.arguments != false &&
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      switch (call.method) {
        case 'barrel':
          _setHold(call.arguments == true ? _StylusHold.barrel : null);
        case 'squeeze':
          _setHold(call.arguments == true ? _StylusHold.squeeze : null);
        case 'toggleEraser':
          if (_ink == null && _hold == null) _runStylusAction();
        case 'penButtonTap':
          // A Redmi button tap can arrive mid-stroke. Finish that stroke
          // before switching, and start the new tool on the next contact.
          if (_hold == null) _runStylusAction();
      }
    });
  }

  void _runStylusAction() {
    if (_stylusAction == _StylusAction.none) return;
    final ink = _ink;
    if (ink != null) {
      if (ink.kind != PointerDeviceKind.stylus) return;
      // A side press can first arrive after tip down. Drop a stationary
      // contact so Undo targets the previous edit and options leave no dot.
      if (!_controller.hasStrokeMovement) {
        _cancelInk();
      } else if (_stylusAction == _StylusAction.undo) {
        // The current stroke is the edit the user is undoing.
        _cancelInk();
        return;
      } else {
        _finishInkForShortcut(ink);
      }
    }
    switch (_stylusAction) {
      case _StylusAction.eraser:
        _controller.toggleEraser();
      case _StylusAction.previous:
        widget.onContact();
        _controller.selectTool(_controller.previousTool);
      case _StylusAction.undo:
        _shortcut(CanvasShortcut.undo);
      case _StylusAction.options:
        widget.onOptions?.call();
      case _StylusAction.none:
        return;
    }
  }

  void _readButtons(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus ||
        _hold == _StylusHold.squeeze) {
      return;
    }
    // Android can report a button only in the contact mask. A standalone
    // press can span multiple contacts, but a clear mask also ends a lost press.
    if (event.buttons & kPrimaryStylusButton == 0) {
      _setHold(null);
    } else if (_hold == null) {
      _setHold(
        event is PointerHoverEvent ? _StylusHold.hover : _StylusHold.contact,
      );
    }
  }

  void _setHold(_StylusHold? value) {
    if (_hold == value) return;
    final first = _hold == null;
    _hold = value;
    if (_stylusAction != _StylusAction.eraser) {
      if (first && (value != _StylusHold.squeeze || _ink == null)) {
        _runStylusAction();
      }
      return;
    }
    _eraserTip.value = null;
    final held = value != null;
    final ink = _ink;
    final next = held ? WritingTool.eraser : _controller.selectedTool;
    if (ink != null && _inkTool != next) {
      _finishInkForShortcut(ink);
    }
    _controller.setTemporaryEraser(held);
  }

  void _finishInkForShortcut(PointerDownEvent ink) {
    if (_dragging || !_inkTool!.usesStrokeCapture) {
      _cancelInk();
      return;
    }
    _controller.finishCapture(ink.pointer);
    _ink = null;
    _eraserTip.value = null;
    _inkView = null;
    _inkTool = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    _motion.stop();
    _swipe = null;
    _dropPull();
    _eraserTip.value = null;
    if (_ink != null) _cancelInk();
    _hold = null;
    _gestures.cancel();
    _controller.setTemporaryEraser(false);
  }

  final _eraserTip = ValueNotifier<Offset?>(null);

  // Pointer removal bypasses hit testing. Android also reports hover exit
  // just before contact, so a late exit must not clear an active stroke.
  void _pointerRemoved(PointerEvent event) {
    if (event is PointerRemovedEvent &&
        event.kind == PointerDeviceKind.stylus) {
      _endHover();
    }
  }

  void _endHover() {
    if (_ink == null) _eraserTip.value = null;
  }

  void _hover(PointerHoverEvent event) {
    if (_ink != null || event.kind != PointerDeviceKind.stylus) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _readButtons(event);
    _eraserTip.value = _controller.tool == WritingTool.eraser
        ? event.localPosition
        : null;
  }

  late final _laser = LaserTrail(this);

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointerRemoved);
    WidgetsBinding.instance.removeObserver(this);
    _stylus.setMethodCallHandler(null);
    _zoomPause?.cancel();
    _singleTap?.cancel();
    _zoomBadge?.cancel();
    _motion.dispose();
    _pullPause?.cancel();
    _pull.dispose();
    _eraserTip.dispose();
    _laser.dispose();
    _scrollEnd?.cancel();
    _dragScroll?.cancel();
    _scrollInk.dispose();
    super.dispose();
  }

  final _fingers = <int, Offset>{};
  DocumentView? _document;
  DocumentView? _reported;
  int _lastJump = 0;
  int _layoutRevision = 0;
  PaperViewport? _inkView;
  PointerDownEvent? _ink;
  Timer? _singleTap;
  _SelectionTap? _selectionTap;
  bool _navigating = false;

  EditorController get _controller => widget.controller;

  static const _maxLassoPoints = 256;
  Set<int> _selection = const {};
  List<Offset> _outline = [];
  ShapeControls? _controls;
  InkPath? _shapeTarget;
  ({int index, Offset origin})? _control;
  bool get _dragging => _drag != null || _control != null;
  List<Offset>? _deformed;
  InkPath? _deformedInk;
  _SelectionDrag? _drag;
  Offset? _dragPointer;
  DocumentView? _dragStartView;
  Timer? _dragScroll;
  List<InkPath>? _carriedMarks;
  SelectionTransform _transform = identityTransform;
  List<InkPath>? _selectionSource;
  WritingTool? _selectionTool;
  bool _selecting = false;
  bool _lassoMoved = false;
  _LassoTap? _lastLassoTap;
  Offset? _lassoMenu;
  WritingTool? _inkTool;

  bool get _usingLasso => _controller.tool == WritingTool.lasso;
  bool get _selectionToolActive =>
      (_selectionTool ?? WritingTool.lasso) == _controller.tool;
  bool get _textTool => _controller.tool == WritingTool.text;
  bool get _fingerEdits =>
      !_usingLasso && (_controller.fingerDrawing || _textTool);

  ({int pageId, Offset center})? get photoPlacement {
    final document = _document;
    if (document == null || _ink != null || _selecting) return null;
    final index = document.primary;
    final view = document.pageAt(index);
    final area = document.layout.writingArea(document.viewport);
    final visible = (view.toPage(area.topLeft) & (area.size / view.scale))
        .intersect(Offset.zero & view.page);
    if (visible.isEmpty) return null;
    return (pageId: _controller.pageIdAt(index), center: visible.center);
  }

  List<InkPath>? _measuredMarks;
  Rect? _measuredBounds;
  Rect? get _canvasContent {
    final marks = _controller.committed.value;
    if (identical(_measuredMarks, marks)) return _measuredBounds;
    _measuredMarks = marks;
    Rect? bounds;
    for (final mark in marks) {
      bounds = bounds?.expandToInclude(mark.bounds) ?? mark.bounds;
    }
    return _measuredBounds = bounds;
  }

  VelocityTracker? _swipe;
  late DocumentView _startView;
  late DocumentView _targetView;
  late final AnimationController _motion =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 240),
      )..addListener(() {
        if (_momentum != null && !_controller.infiniteCanvas) {
          widget.onPageScroll?.call();
        }
        final t = _curve.transform(_motion.value);
        setState(() {
          _document = t == 1
              ? _targetView
              : DocumentView(
                  _startView.layout,
                  _startView.viewport,
                  ui.lerpDouble(_startView.scale, _targetView.scale, t)!,
                  Offset.lerp(_startView.offset, _targetView.offset, t)!,
                  content: _targetView.content,
                );
        });
      });

  Curve _curve = Curves.easeOutCubic;

  // Momentum of the running page flick, kept so a quick follow-up flick in
  // the same direction speeds up instead of starting over.
  _Momentum? _momentum;
  double _carry = 0;
  Duration? _carryFrom;

  // Finger travel in logical pixels past the end of the last page. The page
  // layers shift by [pullStretch] of it while the document stays clamped.
  late final _pull = AnimationController.unbounded(vsync: this);
  bool _pullArmed = false;
  Timer? _pullPause;

  /// Takes the part of a single-finger drag that belongs to the stretch and
  /// returns the vertical travel left for scrolling.
  double _relaxPull(double dy) {
    if (dy <= 0 || _pull.value == 0) return dy;
    final used = math.min(dy, _pull.value);
    _pull.value -= used;
    return dy - used;
  }

  void _extendPull(double excess) {
    // Ignore rounding left over from ordinary scrolling.
    if (excess > .01 &&
        widget.onAddPage != null &&
        !_controller.infiniteCanvas) {
      _pull.value += excess;
    }
    _updatePullCue();
  }

  /// A page is added only when the finger has slowed below flick speed, so
  /// a flick that runs into the end of the notebook just stretches it.
  bool get _pullReady {
    final swipe = _swipe;
    return swipe != null &&
        widget.onAddPage != null &&
        _pull.value >= pullThreshold &&
        swipe.getVelocity().pixelsPerSecond.distance <= _flickSpeed;
  }

  void _updatePullCue() {
    _pullPause?.cancel();
    _pullPause = null;
    final armed = _pullReady;
    if (armed != _pullArmed) setState(() => _pullArmed = armed);
    // A finger that stops sends no more moves, so check again once the
    // velocity tracker treats it as still.
    if (!armed && _swipe != null && _pull.value >= pullThreshold) {
      _pullPause = Timer(const Duration(milliseconds: 60), _updatePullCue);
    }
  }

  void _dropPull() {
    _pullPause?.cancel();
    _pullPause = null;
    _pull.value = 0;
    if (_pullArmed) setState(() => _pullArmed = false);
  }

  void _springBack() {
    if (_pull.value == 0) return;
    if (MediaQuery.disableAnimationsOf(context)) return _dropPull();
    _pullPause?.cancel();
    _pullPause = null;
    if (_pullArmed) setState(() => _pullArmed = false);
    _pull.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _addPulledPage(Future<void> Function() add) async {
    _pullPause?.cancel();
    _pullPause = null;
    final count = _controller.pageCount;
    await add();
    if (!mounted) return;
    if (_controller.pageCount != count + 1) return _springBack();
    // Wait for the layout that includes the new page, then turn the stretch
    // into scroll travel so the view moves on without a jump.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final view = _document!;
    if (view.layout.pages.length != count + 1) return _springBack();
    final shift = pullStretch(_pull.value);
    _dropPull();
    if (_ink != null || _selecting || _fingers.isNotEmpty) return;
    _document = view.zoomAndPan(Offset.zero, Offset(0, -shift), 1, count);
    _settle(_document!.jumpTo(count));
  }

  void _settle(
    DocumentView target, {
    int milliseconds = 240,
    Curve curve = Curves.easeOutCubic,
  }) {
    if (_ink != null || _selecting || _fingers.isNotEmpty) return;
    _motion.stop();
    _momentum = null;
    _curve = curve;
    _lastLassoTap = null;
    _lassoMenu = null;
    _startView = _document!;
    _targetView = target;
    if (MediaQuery.disableAnimationsOf(context) ||
        (_startView.offset == target.offset &&
            _startView.scale == target.scale)) {
      setState(() => _document = target);
    } else {
      _motion.duration = Duration(milliseconds: milliseconds);
      _motion.forward(from: 0);
    }
  }

  void _scroll(DocumentView view, Offset delta) {
    _settle(view.zoomAndPan(Offset.zero, delta, 1, _controller.pageNumber - 1));
  }

  void _glide(DocumentView view, Offset velocity, {double carry = 0}) {
    final speed = velocity.distance;
    if (speed <= 250) return;
    final delta = velocity * math.min(.085, 640 / speed);
    final vertical = velocity.dy.abs();
    if (view.layout.infiniteCanvas ||
        view.layout.pages.length < 2 ||
        vertical <= velocity.dx.abs() ||
        vertical <= _flickSpeed) {
      _scroll(view, delta);
      return;
    }

    // A flick keeps moving after release and slows down with friction, so
    // fast flicks pass several pages. Direct drags and pinch anchors stay 1:1.
    final dy = velocity.dy + (carry.sign == velocity.dy.sign ? carry : 0);
    final travel = Offset(
      delta.dx,
      dy.sign * flickDistance(dy.abs(), view.viewport.height),
    );
    final target = view.zoomAndPan(Offset.zero, travel, 1, view.primary);
    final distance = (target.offset - view.offset).distance;
    if (distance < 1) return;
    // Start at the release speed and decay exponentially to rest at the
    // target. A clamped target at either end of the notebook just brakes
    // harder, so the glide never stops abruptly.
    final rate = dy.abs() / distance;
    final seconds = (math.log(dy.abs() / 15) / rate).clamp(.24, 3.0);
    final momentum = _Momentum(dy, rate * seconds);
    _settle(target, milliseconds: (seconds * 1000).round(), curve: momentum);
    if (_motion.isAnimating) _momentum = momentum;
  }

  Rect? get _selectionBounds {
    if (_selection.isEmpty || _selectionSource != _controller.committed.value) {
      return null;
    }
    Rect? bounds;
    for (final ink in _controller.committed.value) {
      if (!_selection.contains(ink.id)) continue;
      final pathBounds = ink.bounds;
      bounds = bounds?.expandToInclude(pathBounds) ?? pathBounds;
    }
    return bounds;
  }

  List<int> get _selectedIds => _selection.toList()..sort();

  Rect _frameBounds(Rect ink, PaperViewport view) => Rect.fromCenter(
    center: ink.center,
    width: math.max(28 / view.scale, ink.width + 10 / view.scale),
    height: math.max(28 / view.scale, ink.height + 10 / view.scale),
  );

  SelectionFrame _frame(
    Rect bounds,
    PaperViewport view,
    SelectionTransform transform,
  ) => SelectionFrame(
    rectCorners(_frameBounds(bounds, view))
        .map((p) => view.toScreen(transform.apply(p)))
        .toList(),
    view.viewport,
  );

  List<Offset> _controlPositions(PaperViewport view) {
    final controls = _controls;
    if (controls == null) return const [];
    final points = _deformed ?? controls.points;
    return [
      for (final i in controls.handles)
        view.toScreen(points[controls.indices[i]]),
    ];
  }

  bool _startLassoTrace(Offset position, PaperViewport view) {
    if (!_controller.canReopen || !_controller.canLasso || _selecting) {
      return false;
    }
    setState(() {
      _lassoMenu = null;
      if (_shapeTarget != null ||
          _selectionSource != _controller.committed.value) {
        _resetSelection();
      }
      _selectionSource = _controller.committed.value;
      _outline = [_clampToPage(position, view.page)];
    });
    return true;
  }

  bool get _canCarrySelection =>
      _drag != null &&
      _drag!.handle == null &&
      _controller.transferSelection != null &&
      _controller.pageCount > 1;

  int? _pageUnder(DocumentView document, Offset position) => document.visible
      .where((index) => document.pageAt(index).screenRect.contains(position))
      .firstOrNull;

  void _carrySelection(Offset pointer, PaperViewport view) {
    _dragStartView ??= _document;
    _dragPointer = pointer;
    final offset = view.toPage(pointer) - _drag!.origin;
    setState(() {
      _carriedMarks ??= _controller.committed.value
          .where((mark) => _selection.contains(mark.id))
          .toList();
      _transform = SelectionTransform(a: 1, b: 0, tx: offset.dx, ty: offset.dy);
    });
    if (_dragScroll != null) return;
    var previousTick = 0;
    _dragScroll = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      // A busy frame can skip timer callbacks. Limit catch-up after a stall.
      final ticks = (timer.tick - previousTick).clamp(1, 6);
      previousTick = timer.tick;
      _scrollCarriedSelection(ticks);
    });
  }

  void _scrollCarriedSelection(int ticks) {
    final document = _document;
    final pointer = _dragPointer;
    if (_ink == null || document == null || pointer == null) return;
    final edge = math.min(56.0, document.viewport.height / 4);
    final down = ((pointer.dy - document.viewport.height + edge) / edge).clamp(
      0.0,
      1.0,
    );
    final up = ((edge - pointer.dy) / edge).clamp(0.0, 1.0);
    if (down == up) return;
    final index = _controller.pageNumber - 1;
    final next = document.zoomAndPan(
      Offset.zero,
      Offset(0, 15 * ticks * (up - down)),
      1,
      index,
    );
    if (next == document) return;
    _document = next;
    _inkView = next.pageAt(index);
    _carrySelection(pointer, _inkView!);
  }

  void _updateSelectionGesture(Offset position, PaperViewport view) {
    if (_control case final control?) {
      final controls = _controls!;
      final points = controls.drag(
        control.index,
        position - control.origin,
        view.page,
      );
      setState(() {
        _deformed =
            identical(points, controls.points) || position == control.origin
            ? null
            : points;
        _deformedInk = _deformed == null
            ? null
            : controls.preview(_shapeTarget!, points);
      });
    } else if (_drag case final drag?) {
      final transform = drag.transform(position, view.page);
      if (transform != null && transform != _transform) {
        setState(() => _transform = transform);
      }
    } else if (_outline.isNotEmpty && _controller.boxSelection) {
      final start = _outline.first;
      final end = _clampToPage(position, view.page);
      setState(() {
        _outline = start.dx == end.dx || start.dy == end.dy
            ? [start]
            : [
                start,
                Offset(end.dx, start.dy),
                end,
                Offset(start.dx, end.dy),
                start,
              ];
      });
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

  bool _handleLassoTap(
    PointerDownEvent down,
    PointerUpEvent up,
    PaperViewport view,
  ) {
    _trackLassoMovement(down, up);
    if (_lassoMoved ||
        _drag?.handle != null ||
        up.timeStamp - down.timeStamp > kDoubleTapTimeout ||
        _selectionSource != _controller.committed.value) {
      _lastLassoTap = null;
      return false;
    }
    final inside = _drag != null;
    // A group tap belongs to the whole selection, including the first
    // half of the double tap that opens Copy, Cut and Delete.
    final touched =
        inside && _selection.length == 1 && down.kind == PointerDeviceKind.touch
        ? _tapTarget(_controller.pageNumber - 1, view, down.localPosition)
        : null;
    setState(() {
      if (!inside) {
        _resetSelection();
      } else if (touched != null &&
          _selection.contains(touched.id) &&
          touched.media == null) {
        _showShapePoints(touched);
        _resetSelectionGesture();
        return;
      }
      _resetSelectionGesture();
      _recordLassoTap(up, inside: inside);
    });
    return true;
  }

  void _recordLassoTap(PointerUpEvent up, {required bool inside}) {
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
    _lastLassoTap = doubleTap ? null : tap;
    if (doubleTap && (inside || _controller.hasSelectionClipboard)) {
      _lassoMenu = tap.position;
    }
  }

  Future<void> _finishSelectionGesture(
    DocumentView document,
    Offset pointer,
  ) async {
    if (_selectionSource != _controller.committed.value ||
        !_selectionToolActive) {
      setState(_resetSelectionGesture);
      return;
    }
    if (!_dragging && _outline.length < 3) {
      setState(() {
        _resetSelection();
        _resetSelectionGesture();
      });
      return;
    }
    final outline = _outline;
    final current = _controller.pageNumber - 1;
    final carried = _carriedMarks != null;
    final destination = carried ? _pageUnder(document, pointer) : current;
    setState(() => _selecting = true);
    try {
      if (_control != null) {
        final target = _shapeTarget!;
        if (_deformed case final points?) {
          await _controller.reshapeInk(target.id!, points);
          if (mounted &&
              _selectionToolActive &&
              identical(target, _shapeTarget)) {
            final edited = _controller.committed.value
                .where((mark) => mark.id == target.id)
                .firstOrNull;
            if (edited != null) _showShapePoints(edited);
          }
        }
      } else if (carried && destination != null && destination != current) {
        final controller = _controller;
        final destinationId = controller.pageIdAt(destination);
        final view = document.pageAt(current);
        final center = view.toScreen(_transform.apply(_drag!.bounds.center));
        final target = document.pageAt(destination);
        final moved = await controller.transferLasso(
          _selectedIds,
          destinationId,
          _clampToPage(target.toPage(center), target.page),
        );
        if (mounted && controller == _controller && moved.isNotEmpty) {
          await controller.goToPage(destination + 1, jump: false);
          if (mounted &&
              controller.page.id == destinationId &&
              _selectionToolActive) {
            _reported = document;
            _selectElements(moved);
          }
        }
      } else if (_drag case final drag? when destination == current) {
        final view = document.pageAt(current);
        final transform = carried
            ? drag.transform(view.toPage(pointer), view.page)
            : _transform;
        if (transform != null && transform != identityTransform) {
          await _controller.transformLasso(_selectedIds, transform);
        }
        if (mounted && _selectionToolActive) {
          _selectElements(_selection);
        }
      } else if (_drag == null) {
        final selected = await _controller.selectLasso(outline);
        if (mounted &&
            _usingLasso &&
            _selectionSource == _controller.committed.value) {
          _selectElements(selected);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _selecting = false;
          _resetSelectionGesture();
        });
      }
    }
  }

  void _resetSelectionGesture() {
    _outline = [];
    _dragScroll?.cancel();
    _dragScroll = null;
    _dragPointer = null;
    _dragStartView = null;
    _carriedMarks = null;
    _drag = null;
    _control = null;
    _deformed = null;
    _deformedInk = null;
    _transform = identityTransform;
    _lassoMoved = false;
  }

  void _selectElements(Iterable<int> ids) {
    _resetSelection();
    _selection = ids.toSet();
    _selectionSource = _controller.committed.value;
    _selectionTool = _controller.tool;
  }

  void _showShapePoints(InkPath target) {
    _resetSelection();
    _lastLassoTap = null;
    _shapeTarget = target;
    _selectionSource = _controller.committed.value;
    _selectionTool = _controller.tool;
    final load = _controller.editableOutline;
    if (load != null && _controller.reshape != null) {
      unawaited(_loadControls(load, target));
    }
  }

  Future<void> _loadControls(
    Future<EditableOutline?> Function(int) load,
    InkPath target,
  ) async {
    try {
      final outline = await load(target.id!);
      if (mounted &&
          identical(target, _shapeTarget) &&
          _outline.isEmpty &&
          outline != null &&
          outline.points.length >= 2) {
        final controls = ShapeControls(outline);
        if (controls.handles.length >= 2) setState(() => _controls = controls);
      }
    } catch (error) {
      debugPrint('Could not load shape controls: $error');
    }
  }

  void _resetSelection() {
    _selection = const {};
    _shapeTarget = null;
    _controls = null;
    _selectionSource = null;
    _selectionTool = null;
    _lassoMenu = null;
  }

  Future<void> _runSelectionAction(
    _LassoAction action,
    PaperViewport view,
  ) async {
    if (!_selectionToolActive || !_controller.canReopen) return;
    final anchor = _lassoMenu;
    final tool = _controller.tool;
    final pageId = _controller.page.id;
    setState(() => _lassoMenu = null);
    if (action == _LassoAction.paste) {
      if (anchor == null || !_controller.hasSelectionClipboard) return;
      final ids = await _controller.pasteLasso(
        _clampToPage(view.toPage(anchor), view.page),
      );
      if (mounted &&
          tool == _controller.tool &&
          pageId == _controller.page.id &&
          ids.isNotEmpty) {
        setState(() => _selectElements(ids));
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
        tool == _controller.tool &&
        pageId == _controller.page.id &&
        _controller.editError == null &&
        action != _LassoAction.copy) {
      setState(_resetSelection);
    }
  }

  Widget _buildLassoMenu(
    Offset anchor,
    SelectionFrame? frame,
    PaperViewport view,
  ) {
    final label = widget.label;
    final items = frame == null
        ? [(_LassoAction.paste, label('Paste', 'הדבקה'))]
        : [
            (_LassoAction.copy, label('Copy', 'העתקה')),
            (_LassoAction.cut, label('Cut', 'גזירה')),
            (_LassoAction.delete, label('Delete', 'מחיקה')),
          ];
    final style = Theme.of(context).popupMenuTheme.labelTextStyle?.resolve({});
    final size = Size(
      math.min(
        84.0 * items.length + 8,
        math.max(
          0.0,
          view.viewport.width - (view.viewport.width >= 300 ? 120 : 16),
        ),
      ),
      72,
    );
    final rect =
        frame?.menuRect(view.viewport, size) ??
        (Offset(
              (anchor.dx - size.width / 2).clamp(
                0,
                view.viewport.width - size.width,
              ),
              (anchor.dy >= size.height + 80
                      ? anchor.dy - size.height - 12
                      : anchor.dy + 12)
                  .clamp(0, math.max(0, view.viewport.height - size.height)),
            ) &
            size);
    return Positioned.fromRect(
      rect: rect,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: popupDuration(context),
        curve: Curves.easeOutCubic,
        builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
        child: PopupSurface(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (action, title) in items)
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.all(4),
                        foregroundColor: action == _LassoAction.delete
                            ? Theme.of(context).colorScheme.error
                            : style?.color,
                        textStyle: style?.copyWith(fontSize: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: () => _runSelectionAction(action, view),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          switch (action) {
                            _LassoAction.copy => const Icon(
                              AppIcons.copy,
                              size: 22,
                            ),
                            _LassoAction.cut => const Icon(
                              AppIcons.scissors,
                              size: 22,
                            ),
                            _LassoAction.delete => const Icon(
                              AppIcons.trash2,
                              size: 22,
                            ),
                            _LassoAction.paste => MenuActionIcon(
                              MenuGlyph.paste,
                              style?.color ??
                                  Theme.of(context).colorScheme.onSurface,
                            ),
                          },
                          const SizedBox(height: 4),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(title),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _down(PointerDownEvent event, DocumentView document) {
    final momentum = _momentum;
    _carry =
        event.kind == PointerDeviceKind.touch &&
            momentum != null &&
            _motion.isAnimating
        ? momentum.velocityAt(_motion.value)
        : 0;
    _carryFrom = event.timeStamp;
    _motion.stop();
    _momentum = null;
    _swipe = null;
    if (event.kind == PointerDeviceKind.touch && _fingers.isNotEmpty) {
      _springBack();
    } else {
      _dropPull();
    }
    if (_ink == null) _eraserTip.value = null;
    // The native barrel message or a hover sample may precede the same
    // press on the tip. Keep options open and consume that contact once.
    _readButtons(event);
    if (event.kind == PointerDeviceKind.stylus &&
        _hold != null &&
        _hold != _StylusHold.squeeze &&
        _stylusAction != _StylusAction.eraser &&
        _stylusAction != _StylusAction.none) {
      _gestures.cancel();
      return;
    }
    widget.onContact();
    if (event.kind == PointerDeviceKind.touch) {
      if (_fingers.isEmpty && !_fingerEdits && _ink == null) {
        _swipe = VelocityTracker.withKind(event.kind)
          ..addPosition(event.timeStamp, event.localPosition);
      }
      _gestures.down(event, first: _fingers.isEmpty);
      if (_ink?.kind == PointerDeviceKind.stylus) _gestures.cancel();
      _fingers[event.pointer] = event.localPosition;
      if (_fingers.length > 1) {
        _selectionTap = null;
        _lastLassoTap = null;
        _singleTap?.cancel();
        _navigating = true;
        if (_ink?.kind == PointerDeviceKind.touch) _cancelInk();
      }
      if (_navigating) return;
    } else if (event.kind == PointerDeviceKind.stylus) {
      _gestures.cancel();
      _selectionTap = null;
      if (_ink?.kind == PointerDeviceKind.touch) {
        _cancelInk();
        _navigating = true;
      }
    }

    if (_ink != null) return;
    if (_lassoMenu != null) setState(() => _lassoMenu = null);
    final current = _controller.pageNumber - 1;
    final penOrTouch =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus;
    final canSelect =
        penOrTouch &&
        _selectionToolActive &&
        _controller.canReopen &&
        _controller.canLasso &&
        !_selecting;
    final bounds = canSelect ? _selectionBounds : null;
    final currentView = document.pageAt(current);
    final selectionFrame = bounds == null
        ? null
        : _frame(bounds, currentView, identityTransform);
    final control =
        canSelect &&
            _shapeTarget != null &&
            _selectionSource == _controller.committed.value
        ? ShapeControlOverlay.hit(
            _controlPositions(currentView),
            event.localPosition,
          )
        : null;
    final handle = selectionFrame?.hit(event.localPosition);
    final index = handle != null || control != null
        ? current
        : document.visible
              .where(
                (index) => document
                    .pageAt(index)
                    .screenRect
                    .contains(event.localPosition),
              )
              .firstOrNull;
    if (index == null) {
      _navigating = event.kind == PointerDeviceKind.touch;
      if (_navigating && (bounds != null || _shapeTarget != null)) {
        _trackSelectionTap(event, document, null, canDismiss: true);
      }
      return;
    }
    final view = document.pageAt(index);
    final position = view.toPage(event.localPosition);
    final tool = _controller.tool;
    final frame = bounds != null && index == current
        ? _frameBounds(bounds, view)
        : null;
    final drag =
        control != null ||
        frame != null &&
            (handle != null ||
                (event.kind == PointerDeviceKind.touch || _usingLasso) &&
                    frame.contains(position));
    if (event.kind == PointerDeviceKind.touch && !drag) {
      if (tool != WritingTool.laser || _controller.hasSelectionClipboard) {
        _trackSelectionTap(
          event,
          document,
          index,
          canDismiss: bounds != null || _shapeTarget != null,
        );
      }
      if (!_fingerEdits ||
          (_hold != null && _stylusAction == _StylusAction.eraser)) {
        return;
      }
    }
    if (!_controller.activatePage(_controller.pageIdAt(index))) return;
    final isPage = (Offset.zero & view.page).contains(position);
    if (drag) {
      setState(() {
        if (control != null) {
          _control = (index: control, origin: position);
        } else {
          _drag = _SelectionDrag(position, bounds!, frame!, handle);
        }
      });
    }
    final editing =
        drag ||
        switch (tool) {
          WritingTool.laser =>
            isPage &&
                penOrTouch &&
                _laser.start(
                  _controller.page.id,
                  position,
                  color: Color(0xff000000 | _controller.color),
                  width: _controller.width,
                  tail: _controller.laserTail,
                ),
          WritingTool.lasso =>
            event.kind == PointerDeviceKind.stylus &&
                isPage &&
                _startLassoTrace(position, view),
          WritingTool.text => isPage && penOrTouch && _controller.canReopen,
          _ => isPage && _controller.start(event, position, scale: view.scale),
        };
    if (editing) {
      _ink = event;
      _inkView = view;
      _inkTool = tool;
      if (tool == WritingTool.eraser) _eraserTip.value = event.localPosition;
    }
  }

  InkPath? _tapTarget(int index, PaperViewport view, Offset local) {
    final p = view.toPage(local);
    final slop = 9 / view.scale;
    // Use painted ink, including the actual line radius and fragment gaps.
    // A hollow center stays available for moving or navigating.
    for (final mark in _pageMarks(index).reversed) {
      if (mark.hitsEditableMedia(p)) return mark;
      if (mark.id != null &&
          mark.media == null &&
          _controller.editableOutline != null &&
          !_textTool &&
          _controller.tool != WritingTool.eraser &&
          mark.bounds.inflate(slop).contains(p) &&
          mark.touches(p, p, slop)) {
        return mark;
      }
    }
    return null;
  }

  void _trackSelectionTap(
    PointerDownEvent event,
    DocumentView document,
    int? index, {
    required bool canDismiss,
  }) {
    if (!_controller.canReopen || !_controller.canLasso || _selecting) return;
    final mark = index == null || _controller.tool == WritingTool.laser
        ? null
        : _tapTarget(index, document.pageAt(index), event.localPosition);
    // Preserve the lasso's outside-tap dismissal, even over other ink.
    final hit =
        mark == null ||
            (_selection.isNotEmpty && _usingLasso && mark.media == null)
        ? null
        : (pageIndex: index!, mark: mark);
    final pastePageIndex = _controller.hasSelectionClipboard ? index : null;
    if (hit == null && !canDismiss && pastePageIndex == null) return;
    _selectionTap = (
      down: event,
      document: document,
      tool: _controller.tool,
      pastePageIndex: pastePageIndex,
      hit: hit,
    );
  }

  List<InkPath> _pageMarks(int index) => index == _controller.pageNumber - 1
      ? _controller.committed.value
      : _controller.artworkAt(_controller.pageIdAt(index))?.ink ?? const [];

  void _move(PointerMoveEvent event, DocumentView document) {
    if (event.kind == PointerDeviceKind.touch) {
      final mode = _controller.editorDefaults?.historyGesture ?? 3;
      _gestures.move(event, mode);
      if (_gestures.trackingSwipe(mode)) return;
    }
    _readButtons(event);
    if (_selectionTap case final tap? when tap.down.pointer == event.pointer) {
      if ((event.localPosition - tap.down.localPosition).distance >
          kTouchSlop) {
        _selectionTap = null;
      } else if (_ink == null) {
        return;
      }
    }
    final view = document.pageAt(_controller.pageNumber - 1);
    if (event.pointer == _ink?.pointer) {
      if (_fingers.containsKey(event.pointer)) {
        _fingers[event.pointer] = event.localPosition;
      }
      if (_inkView != view || _inkTool != _controller.tool) {
        _cancelInk();
      } else {
        final position = view.toPage(event.localPosition);
        if (!_dragging &&
            _textTool &&
            (event.localPosition - _ink!.localPosition).distance > 12) {
          _cancelInk();
          _navigating = true;
        }
        switch (_inkTool) {
          case _ when _dragging:
          case WritingTool.lasso:
            _trackLassoMovement(_ink!, event);
            if (_canCarrySelection && _lassoMoved) {
              _carrySelection(event.localPosition, view);
            } else {
              _updateSelectionGesture(position, view);
            }
          case WritingTool.text:
          case null:
            break;
          case WritingTool.laser:
            _laser.move(position);
          default:
            if (_inkTool == WritingTool.eraser) {
              _eraserTip.value = event.localPosition;
            }
            _controller.move(event, position);
        }
      }
      return;
    }
    if (!_fingers.containsKey(event.pointer)) return;

    _swipe?.addPosition(event.timeStamp, event.localPosition);
    final old = _touchMetrics();
    _fingers[event.pointer] = event.localPosition;
    if (_ink != null || (_fingerEdits && !_navigating)) return;
    final next = _touchMetrics();
    if (_swipe != null) {
      final dy = _relaxPull(next.center.dy - old.center.dy);
      final to = Offset(next.center.dx, old.center.dy + dy);
      _navigate(document, old.center, to, 1);
      _extendPull(_document!.offset.dy - document.offset.dy - dy);
      return;
    }
    final factor = old.span >= 1 ? next.span / old.span : 1.0;
    _navigate(
      document,
      old.center,
      next.center,
      _pinchFactor(document, factor),
    );
  }

  Timer? _zoomPause;
  Timer? _zoomBadge;

  void _indicateFullScale() {
    _zoomPause?.cancel();
    _zoomPause = Timer(
      const Duration(milliseconds: 150),
      () => _zoomPause = null,
    );
    _zoomBadge?.cancel();
    _zoomBadge = Timer(const Duration(milliseconds: 800), () {
      setState(() => _zoomBadge = null);
    });
    if (_controller.editorDefaults?.canvasHaptics ?? true) {
      unawaited(vibrateZoomStop());
    }
  }

  bool _snapArmed = false;
  double? _heldPinch;

  double _pinchFactor(DocumentView view, double factor) {
    if (_fingers.length < 2 || factor == 1) return factor;
    if (_heldPinch case final held?) {
      // Absorb small movements at 100%. Only apply the excess once the
      // user deliberately pinches through the stop in either direction.
      final total = held * factor;
      const release = 1.18;
      // Discard excess travel during the pause so a fast pinch cannot
      // jump several zoom levels on the first frame after the stop.
      if (_zoomPause != null || (total >= 1 / release && total <= release)) {
        _heldPinch = total.clamp(1 / release, release);
        return 1;
      }
      _heldPinch = null;
      return total > 1 ? total / release : total * release;
    }
    final target = view.layout.fullScale(
      view.viewport,
      _controller.pageNumber - 1,
    );
    final ratio = target / view.scale;
    // A two-finger pan delivers its contacts separately. Ignore tiny
    // alternating span changes when the gesture begins at full scale.
    if ((ratio - 1).abs() > .03) _snapArmed = true;
    if (_snapArmed &&
        ((ratio > 1 && factor >= ratio - 1e-9) ||
            (ratio < 1 && factor <= ratio + 1e-9))) {
      _snapArmed = false;
      _heldPinch = 1;
      _indicateFullScale();
      return ratio;
    }
    return factor;
  }

  ({Offset center, double span}) _touchMetrics() {
    final first = _fingers.values.first;
    if (_fingers.length == 1) return (center: first, span: 0);
    final second = _fingers.values.elementAt(1);
    return (center: (first + second) / 2, span: (first - second).distance);
  }

  void _end(PointerEvent event, DocumentView document) {
    final swipe = _swipe;
    final touch = event.kind == PointerDeviceKind.touch;
    final pulled = touch && _pull.value > 0;
    final add = event is PointerUpEvent && touch && _pullReady
        ? widget.onAddPage
        : null;
    _swipe = null;
    _finishPointer(event, document);
    if (event.kind == PointerDeviceKind.touch &&
        _controller.editorDefaults != null) {
      _shortcut(
        _gestures.end(
          event,
          _controller.editorDefaults!,
          last: _fingers.isEmpty,
        ),
      );
    }
    if (add != null) {
      unawaited(_addPulledPage(add));
    } else if (pulled) {
      _springBack();
    } else if (swipe != null &&
        event is PointerUpEvent &&
        event.kind == PointerDeviceKind.touch &&
        !MediaQuery.disableAnimationsOf(context)) {
      swipe.addPosition(event.timeStamp, event.localPosition);
      final from = _carryFrom;
      final quick =
          from != null &&
          event.timeStamp - from < const Duration(milliseconds: 300);
      _glide(
        document,
        swipe.getVelocity().pixelsPerSecond,
        carry: quick ? _carry : 0,
      );
      _carry = 0;
    }
    if (event.kind == PointerDeviceKind.stylus &&
        (event is PointerCancelEvent || _hold == _StylusHold.contact)) {
      _setHold(null);
    }
  }

  void _finishPointer(PointerEvent event, DocumentView document) {
    _fingers.remove(event.pointer);
    if (_fingers.length < 2) {
      _zoomPause?.cancel();
      _zoomPause = null;
      _heldPinch = null;
      _snapArmed = false;
    }
    if (_fingers.isEmpty) _navigating = false;
    if (_selectionTap case final tap? when tap.down.pointer == event.pointer) {
      _selectionTap = null;
      if (event is PointerUpEvent &&
          _finishSelectionTap(tap, event, document)) {
        return;
      }
    }
    final down = _ink;
    if (down == null || event.pointer != down.pointer) return;
    final view = document.pageAt(_controller.pageNumber - 1);
    if (event is PointerUpEvent &&
        _inkView == view &&
        _inkTool == _controller.tool) {
      _ink = null;
      _eraserTip.value = null;
      _inkView = null;
      final position = view.toPage(event.localPosition);
      switch (_inkTool) {
        case _ when _dragging:
        case WritingTool.lasso:
          if (_control != null || !_handleLassoTap(down, event, view)) {
            if (_canCarrySelection && _lassoMoved) {
              _carrySelection(event.localPosition, view);
            } else {
              _updateSelectionGesture(position, view);
            }
            _dragScroll?.cancel();
            unawaited(_finishSelectionGesture(document, event.localPosition));
          }
        case WritingTool.laser:
          _laser.finish(position);
        case WritingTool.text:
          _insertTextAt(position, view);
        default:
          _controller.end(event, position);
      }
      _inkTool = null;
    } else {
      _cancelInk();
    }
  }

  void _insertTextAt(Offset position, PaperViewport view) {
    widget.onInsertText(
      _controller.editorDefaults?.tapAnywhere == false &&
              !_controller.infiniteCanvas
          ? Offset(32, position.dy)
          : position,
      view,
      null,
    );
  }

  void _deferSingleTap(_SelectionTap tap, PointerUpEvent event, int index) {
    // Give a second tap a chance to claim the gesture before inserting
    // text, committing a dot or erasing the tapped point.
    final document = tap.document;
    final view = document.pageAt(index);
    _singleTap = Timer(kDoubleTapTimeout, () {
      if (!mounted ||
          _document != document ||
          _controller.tool != tap.tool ||
          _controller.pageNumber != index + 1 ||
          !_controller.canReopen ||
          _fingers.isNotEmpty ||
          _ink != null) {
        return;
      }
      _lastLassoTap = null;
      final position = view.toPage(event.localPosition);
      if (_textTool) {
        _insertTextAt(position, view);
      } else if (_controller.start(
        tap.down,
        view.toPage(tap.down.localPosition),
        scale: view.scale,
      )) {
        _controller.end(event, position);
      }
    });
  }

  bool _finishSelectionTap(
    _SelectionTap tap,
    PointerUpEvent event,
    DocumentView document,
  ) {
    if (_selecting ||
        _drag != null ||
        tap.tool != _controller.tool ||
        tap.document != document ||
        (event.localPosition - tap.down.localPosition).distance > kTouchSlop) {
      return false;
    }
    final hit = tap.hit;
    if (hit != null && !_pageMarks(hit.pageIndex).contains(hit.mark)) {
      return false;
    }
    final editing = _ink?.pointer == tap.down.pointer;
    if (editing &&
        hit == null &&
        event.timeStamp - tap.down.timeStamp > kDoubleTapTimeout) {
      return false;
    }
    if (editing) _cancelInk();
    if (hit == null) {
      final index = tap.pastePageIndex;
      final pasteTap =
          index != null &&
          event.timeStamp - tap.down.timeStamp <= kDoubleTapTimeout &&
          _controller.canReopen &&
          _controller.activatePage(_controller.pageIdAt(index));
      setState(() {
        _resetSelection();
        if (pasteTap) {
          _selectionTool = tap.tool;
          _recordLassoTap(event, inside: false);
          _singleTap?.cancel();
          if (_lassoMenu == null && editing && tap.tool != WritingTool.laser) {
            _deferSingleTap(tap, event, index);
          }
        } else {
          _lastLassoTap = null;
        }
      });
      return true;
    }
    if (!_controller.canReopen ||
        !_controller.activatePage(_controller.pageIdAt(hit.pageIndex))) {
      return false;
    }
    if (_textTool && hit.mark.media?.label != null) {
      setState(_resetSelection);
      widget.onInsertText(
        hit.mark.bounds.topLeft,
        document.pageAt(hit.pageIndex),
        hit.mark,
      );
      return true;
    }
    setState(() {
      _lastLassoTap = null;
      if (hit.mark.media == null) {
        _showShapePoints(hit.mark);
        return;
      }
      _selectElements([hit.mark.id!]);
      if (event.timeStamp - tap.down.timeStamp <= kDoubleTapTimeout) {
        _recordLassoTap(event, inside: true);
      }
    });
    return true;
  }

  void _cancelInk() {
    final ink = _ink!;
    _ink = null;
    _eraserTip.value = null;
    _inkView = null;
    switch (_inkTool) {
      case _ when _dragging:
      case WritingTool.lasso:
        setState(() {
          _lastLassoTap = null;
          if (_dragStartView case final start?) _document = start;
          _resetSelectionGesture();
        });
      case WritingTool.laser:
        _laser.cancel();
      case WritingTool.text:
        break;
      default:
        _controller.cancel(ink.pointer);
    }
    _inkTool = null;
  }

  void _navigate(DocumentView document, Offset from, Offset to, double factor) {
    if (_ink != null) return;
    _motion.stop();
    final updated = document.zoomAndPan(
      from,
      to,
      factor,
      _controller.pageNumber - 1,
    );
    if (updated != document) {
      if (!_controller.infiniteCanvas &&
          factor == 1 &&
          updated.offset.dy != document.offset.dy) {
        widget.onPageScroll?.call();
      }
      setState(() {
        _document = updated;
        if (_heldPinch == null && updated.scale != document.scale) {
          _zoomBadge?.cancel();
          _zoomBadge = null;
        }
        _lastLassoTap = null;
        _lassoMenu = null;
      });
    }
  }

  final _scrollInk = ScrollInkCache();
  Timer? _scrollEnd;
  bool get isNavigating => _scrollEnd != null || _motion.isAnimating;

  bool _whiteInk(int index, bool matchContent) {
    final rgb = index == _controller.pageNumber - 1
        ? _controller.page.paperRgb
        : _controller.artworkAt(_controller.pageIdAt(index))?.paperRgb;
    return useWhiteInk(rgb, _pageMarks(index), inverted: matchContent);
  }

  void _prepareScrollInk(
    DocumentView document,
    int primary,
    bool matchContent,
  ) {
    final white = <List<InkPath>>{};
    if (document.layout.infiniteCanvas) return;
    final nearby = <List<InkPath>, Size>{};
    for (final i in document.inkWindow(primary)) {
      final marks = _pageMarks(i);
      if (marks.length >= 48) {
        final ordered = inkPaintOrder(marks);
        nearby[ordered] = document.layout.pages[i];
        if (_whiteInk(i, matchContent)) white.add(ordered);
      }
    }
    if (_reported != document && _reported != null) {
      _scrollEnd?.cancel();
      _scrollEnd = Timer(const Duration(milliseconds: 110), () {
        setState(() => _scrollEnd = null);
      });
    }
    _scrollInk.prepare(nearby, whiteInk: white, scrolling: _scrollEnd != null);
  }

  void _reportViewport(DocumentView document, int primary) {
    if (_reported == document) {
      if (!_controller.pageReady && _controller.canReopen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _ink == null) _controller.followViewport();
        });
      }
      return;
    }
    _reported = document;
    final visible = document.visible.toList();
    final nearby = {
      for (final index in visible) _controller.pageIdAt(index),
      for (final index in document.inkWindow(primary))
        _controller.pageIdAt(index),
      if (visible.firstOrNull case final first? when first > 0)
        _controller.pageIdAt(first - 1),
      if (visible.lastOrNull case final last?
          when last + 1 < _controller.pageCount)
        _controller.pageIdAt(last + 1),
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _reported != document) return;
      if (_ink != null && _carriedMarks != null) {
        _controller.syncViewport(nearby, _controller.page.id);
      } else if (_ink == null && !_selecting) {
        _controller.syncViewport(nearby, _controller.pageIdAt(primary));
      } else {
        _reported = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller.nearbyArtwork,
    builder: (context, _) => _buildCanvas(context),
  );

  Widget _buildCanvas(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.biggest.isEmpty) return const SizedBox.shrink();
        final viewport = bounds.biggest;
        final index = _controller.pageNumber - 1;
        var previous = _document;
        if (_controller.infiniteCanvas && _ink == null && previous != null) {
          previous = previous.withContent(_canvasContent);
        }
        final revised =
            _layoutRevision != _controller.layoutRevision ||
            previous?.layout.topInset != widget.topInset;
        _layoutRevision = _controller.layoutRevision;
        final changedPages =
            revised || previous?.layout.pages.length != _controller.pageCount;
        final layout = changedPages
            ? DocumentLayout(
                List.generate(_controller.pageCount, _controller.pageSizeAt),
                infiniteCanvas: _controller.infiniteCanvas,
                topInset: widget.topInset,
              )
            : previous!.layout;
        final reset = revised || previous?.viewport != viewport;
        final jumped = _lastJump != _controller.pageJump;
        _lastJump = _controller.pageJump;
        final moved = reset || jumped || changedPages || previous != _document;
        if (moved || MediaQuery.disableAnimationsOf(context)) _motion.stop();
        if (moved && _swipe != null) {
          _swipe = null;
          _pullArmed = false;
        }
        final document = _document = reset
            ? layout.infiniteCanvas && previous != null
                  ? previous.resizeCanvas(viewport, updated: layout)
                  : DocumentView.open(
                      layout,
                      viewport,
                      index,
                      content: layout.infiniteCanvas ? _canvasContent : null,
                    )
            : jumped
            ? previous!.jumpTo(index)
            : changedPages
            ? previous!.withLayout(layout)
            : previous!;
        final view = document.pageAt(index);
        if (_controller.tool != WritingTool.eraser || reset || jumped) {
          _eraserTip.value = null;
        }
        if (reset || jumped) {
          _lastLassoTap = null;
          _lassoMenu = null;
        }
        final primary = reset || jumped || changedPages
            ? index
            : document.primary;
        final matchContent =
            Theme.of(context).brightness == Brightness.dark &&
            (_controller.editorDefaults?.contentMatchesTheme ?? false);
        final whiteInk = _whiteInk(index, matchContent);
        _prepareScrollInk(document, primary, matchContent);
        _reportViewport(document, primary);
        if (!_selectionToolActive) _singleTap?.cancel();
        if (!_selectionToolActive ||
            (_ink == null &&
                !_selecting &&
                _selectionSource != null &&
                _selectionSource != _controller.committed.value)) {
          _resetSelection();
          _lastLassoTap = null;
        }

        final selectionBounds = _outline.isEmpty ? _selectionBounds : null;
        final frame =
            selectionBounds == null ||
                (_carriedMarks == null && !document.visible.contains(index))
            ? null
            : _frame(_drag?.bounds ?? selectionBounds, view, _transform);
        final ink = _ink;
        if (ink != null && (_inkView != view || _inkTool != _controller.tool)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _ink == ink) _cancelInk();
          });
        }
        return Semantics(
          label: widget.accessibilityLabel,
          onScrollUp:
              document.offset.dy < (layout.infiniteCanvas ? 0 : layout.topInset)
              ? () => _scroll(document, Offset(0, viewport.height * .8))
              : null,
          onScrollDown:
              document.offset.dy +
                      document.layout.size.height * document.scale >
                  viewport.height
              ? () => _scroll(document, Offset(0, -viewport.height * .8))
              : null,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  key: writingSurfaceKey,
                  behavior: HitTestBehavior.opaque,
                  onPointerHover: _hover,
                  onPointerDown: (event) => _down(event, _document!),
                  onPointerMove: (event) => _move(event, _document!),
                  onPointerUp: (event) => _end(event, _document!),
                  onPointerCancel: (event) => _end(event, _document!),
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      _navigate(_document!, Offset.zero, -event.scrollDelta, 1);
                    }
                  },
                  onPointerPanZoomUpdate: (event) => _navigate(
                    _document!,
                    event.localPosition,
                    event.localPosition + event.panDelta,
                    1,
                  ),
                  child: AnimatedBuilder(
                    animation: _pull,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, -pullStretch(_pull.value)),
                      child: child,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final visibleIndex in document.visible)
                          _pageLayer(
                            document,
                            visibleIndex,
                            matchContent: matchContent,
                            active: visibleIndex == index,
                            selecting: frame != null,
                          ),
                        if (_carriedMarks case final marks?)
                          ArtworkImages(
                            marks: marks,
                            builder: (images) => CustomPaint(
                              painter: _InkPainter(
                                view,
                                whiteInk: whiteInk,
                                marks: inkPaintOrder(marks),
                                end: marks.length,
                                images: images,
                                moving: _selection,
                                transform: _transform,
                                clipToPage: false,
                              ),
                              willChange: true,
                            ),
                          ),
                        if (document.visible.contains(index))
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: _InkPainter(
                                view,
                                whiteInk: whiteInk,
                                preview: _controller.preview,
                              ),
                              willChange: true,
                            ),
                          ),
                        if (_controller.tool == WritingTool.eraser)
                          MouseRegion(
                            opaque: false,
                            onExit: (_) => _endHover(),
                            child: RepaintBoundary(
                              child: CustomPaint(
                                key: const ValueKey('eraser-tip'),
                                painter: _EraserTipPainter(
                                  _eraserTip,
                                  _controller.width * document.scale,
                                ),
                              ),
                            ),
                          ),
                        if (_controller.tool == WritingTool.laser)
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: LaserPainter(
                                _laser,
                                _controller.page.id,
                                view,
                              ),
                            ),
                          ),
                        if (_controls != null &&
                            _outline.isEmpty &&
                            document.visible.contains(index))
                          ShapeControlOverlay(
                            _controlPositions(view),
                            invertedCanvas: false,
                          )
                        else if ((_usingLasso && _outline.isNotEmpty) ||
                            frame != null)
                          LassoOverlay(
                            invertedCanvas: false,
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
                ),
                IgnorePointer(
                  child: _PullCue(
                    pull: _pull,
                    armed: _pullArmed,
                    text: _pullArmed
                        ? widget.label(
                            'Release to add a page',
                            'שחררו להוספת עמוד',
                          )
                        : widget.label(
                            'Pull to add a page',
                            'משכו להוספת עמוד',
                          ),
                  ),
                ),
                IgnorePointer(
                  child: Align(
                    alignment: const Alignment(0, -.65),
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 150),
                      reverseDuration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 190),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInOut,
                      child: _zoomBadge == null
                          ? null
                          : const DecoratedBox(
                              decoration: ShapeDecoration(
                                shape: StadiumBorder(),
                                color: Color(0xb5262626),
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                child: Text(
                                  '100%',
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                    ),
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

  _PageLayer _pageLayer(
    DocumentView document,
    int index, {
    required bool active,
    required bool matchContent,
    required bool selecting,
  }) {
    final id = _controller.pageIdAt(index);
    final cached = active ? null : _controller.artworkAt(id);
    return _PageLayer(
      whiteInk: _whiteInk(index, matchContent),
      adapt:
          matchContent &&
          !hasSourcePage(
            active ? _controller.committed.value : cached?.ink ?? const [],
          ),
      key: ValueKey(id),
      scrollInk: _scrollEnd == null ? null : _scrollInk,
      view: document.pageAt(index),
      paperRgb: active ? _controller.page.paperRgb : cached?.paperRgb,
      paper: active ? _controller.paper : cached?.paper ?? PagePaper.blank,
      marks: cached?.ink ?? const [],
      eraser:
          active &&
              (_controller.tool == WritingTool.eraser ||
                  _controller.eraserPreview.active)
          ? _controller.eraserPreview
          : null,
      activeMarks: active ? _controller.committed : null,
      replacement: active ? _deformedInk : null,
      moving: active && widget.editingTextId != null
          ? {widget.editingTextId!}
          : active && selecting
          ? _selection
          : const {},
      hideMoving:
          active && (widget.editingTextId != null || _carriedMarks != null),
      transform: active && selecting ? _transform : identityTransform,
    );
  }
}

// Invert luminance in the live canvas while retaining hue where possible.
const _darkContent = ColorFilter.matrix([
  .5748,
  -1.4304,
  -.1444,
  0,
  255,
  -.4252,
  -.4304,
  -.1444,
  0,
  255,
  -.4252,
  -1.4304,
  .8556,
  0,
  255,
  0,
  0,
  0,
  1,
  0,
]);

Widget _contentTheme(bool dark, Widget child) =>
    dark ? ColorFiltered(colorFilter: _darkContent, child: child) : child;

class _PageLayer extends StatelessWidget {
  final bool adapt;
  final bool whiteInk;
  final ScrollInkCache? scrollInk;
  const _PageLayer({
    required this.adapt,
    required this.whiteInk,
    required this.scrollInk,
    required this.view,
    required this.paper,
    this.paperRgb,
    required this.marks,
    this.activeMarks,
    this.replacement,
    this.eraser,
    this.moving = const {},
    this.hideMoving = false,
    this.transform = identityTransform,
    super.key,
  });

  final PaperViewport view;
  final PagePaper paper;
  final int? paperRgb;
  final List<InkPath> marks;
  final EraserPreview? eraser;
  final ValueListenable<List<InkPath>>? activeMarks;
  static final _idle = Listenable.merge(const []);
  final Set<int> moving;
  final bool hideMoving;
  final InkPath? replacement;
  final SelectionTransform transform;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      RepaintBoundary(
        child: _contentTheme(
          adapt,
          CustomPaint(painter: _PaperPainter(paper, view, paperRgb)),
        ),
      ),
      ListenableBuilder(
        listenable: activeMarks ?? _idle,
        builder: (context, _) {
          final ordered = inkPaintOrder(activeMarks?.value ?? marks);
          final ink = replacement == null
              ? ordered
              : [
                  for (final mark in ordered)
                    mark.id == replacement!.id ? replacement! : mark,
                ];
          final size = view.page * view.scale;
          final cached =
              eraser == null && moving.isEmpty && size.longestSide <= 3072
              ? (scrollInk?[ink])
              : null;
          Widget positionInk(ui.Image image) => Positioned(
            left: view.offset.dx,
            top: view.offset.dy,
            width: size.width,
            height: size.height,
            child: RawImage(
              image: image,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.low,
            ),
          );
          // A handwriting-only sheet needs no media indexing on re-entry.
          if (cached != null && cached.start == 0 && cached.end == ink.length) {
            return Stack(children: [positionInk(cached.image)]);
          }
          return ArtworkImages(
            marks: ink,
            visible: moving.isEmpty ? view.visiblePage : null,
            builder: (images) {
              // Move retained ink with the sheet. Limit the layer size at
              // high zoom and keep editing overlays in viewport coordinates.
              final retain =
                  ink.length >= 128 &&
                  eraser == null &&
                  moving.isEmpty &&
                  size.width <= view.viewport.width * 2 &&
                  size.height <= view.viewport.height * 3 &&
                  size.width * size.height <=
                      4 * view.viewport.width * view.viewport.height;
              final inkView = retain
                  ? (
                      page: view.page,
                      viewport: size,
                      scale: view.scale,
                      offset: Offset.zero,
                    )
                  : view;
              Widget layer(int start, int end) {
                final boundary = RepaintBoundary(
                  child: CustomPaint(
                    painter: _InkPainter(
                      inkView,
                      whiteInk: whiteInk,
                      marks: ink,
                      eraser: eraser,
                      start: start,
                      end: end,
                      images: images,
                      moving: moving,
                      hideMoving: hideMoving,
                      transform: transform,
                    ),
                  ),
                );
                if (!retain) return boundary;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: view.offset.dx,
                      top: view.offset.dy,
                      width: size.width,
                      height: size.height,
                      child: boundary,
                    ),
                  ],
                );
              }

              if (cached != null) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (cached.start > 0) layer(0, cached.start),
                    positionInk(cached.image),
                    if (cached.end < ink.length) layer(cached.end, ink.length),
                  ],
                );
              }

              // While erasing, only repaint groups touched by this sample.
              if (eraser case final sweep?) {
                final size = sweep.groupSize(ink.length);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    for (var i = 0; i < ink.length; i += size)
                      layer(i, math.min(i + size, ink.length)),
                  ],
                );
              }
              // Keep at most two ink layers. Appends usually repaint only
              // the newest marks, without changing their compositing order.
              if (activeMarks == null || ink.length < 128) {
                return layer(0, ink.length);
              }
              final split = ink.length ~/ 64 * 64;
              return Stack(
                fit: StackFit.expand,
                children: [layer(0, split), layer(split, ink.length)],
              );
            },
          );
        },
      ),
    ],
  );
}

class _InkPainter extends CustomPainter {
  final bool whiteInk;
  _InkPainter(
    this.view, {
    required this.whiteInk,
    this.marks = const [],
    this.start = 0,
    this.end = 0,
    this.preview,
    this.eraser,
    this.images = const {},
    this.moving = const {},
    this.hideMoving = false,
    this.clipToPage = true,
    this.transform = identityTransform,
  }) : super(
         repaint:
             preview ?? eraser?.layer(start ~/ eraser.groupSize(marks.length)),
       );

  final EraserPreview? eraser;

  final List<InkPath> marks;
  final int start;
  final int end;
  final ValueListenable<List<InkPath>>? preview;
  final Map<int, ui.Image> images;
  final Set<int> moving;
  final bool hideMoving;
  final bool clipToPage;
  final SelectionTransform transform;
  final PaperViewport view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (clipToPage) {
      view.apply(canvas);
    } else {
      canvas.translate(view.offset.dx, view.offset.dy);
      canvas.scale(view.scale);
    }
    final visible = view.visiblePage;

    for (final stroke in preview?.value ?? marks.getRange(start, end)) {
      if (eraser?.hidden(stroke) == true ||
          (hideMoving && moving.contains(stroke.id))) {
        continue;
      }
      final transforming =
          transform != identityTransform && moving.contains(stroke.id);
      if (clipToPage && !transforming && !visible.overlaps(stroke.bounds)) {
        continue;
      }
      if (eraser?.cut(stroke) case final mask?) {
        final bounds = visible.intersect(stroke.bounds);
        if (bounds.isEmpty) continue;
        // Isolate the cut so overlapping media and other strokes stay intact.
        canvas.saveLayer(bounds, Paint());
        stroke.drawOn(canvas, images, whiteInk);
        canvas.drawPath(mask, Paint()..blendMode = BlendMode.clear);
        canvas.restore();
      } else if (transforming) {
        canvas.save();
        if (stroke.media == null &&
            (transform.a * transform.a + transform.b * transform.b - 1).abs() >
                1e-8) {
          stroke.resized(transform).drawOn(canvas, images, whiteInk);
        } else {
          transform.applyTo(canvas);
          stroke.drawOn(canvas, images, whiteInk);
        }
        canvas.restore();
      } else {
        stroke.drawOn(canvas, images, whiteInk);
      }
    }
    canvas.restore();
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (_) => [
        for (final mark in marks.getRange(start, end))
          if (mark.media?.label case final text?
              when clipToPage &&
                  !(hideMoving && moving.contains(mark.id)) &&
                  view.visiblePage.overlaps(mark.bounds))
            CustomPainterSemantics(
              rect: Rect.fromPoints(
                view.toScreen(mark.bounds.topLeft),
                view.toScreen(mark.bounds.bottomRight),
              ).intersect(Offset.zero & view.viewport),
              properties: SemanticsProperties(
                label: text,
                textDirection: TextDirection.ltr,
              ),
            ),
      ];

  bool _sameMarks(_InkPainter old) {
    if (old.start != start || old.end != end) return false;
    if (identical(old.marks, marks)) return true;
    // Undo and transforms can replace geometry while retaining stroke IDs.
    for (var i = start; i < end; i++) {
      if (!identical(old.marks[i], marks[i])) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) =>
      whiteInk != oldDelegate.whiteInk ||
      !_sameMarks(oldDelegate) ||
      oldDelegate.eraser != eraser ||
      oldDelegate.preview != preview ||
      oldDelegate.images != images ||
      oldDelegate.view != view ||
      oldDelegate.moving != moving ||
      oldDelegate.hideMoving != hideMoving ||
      oldDelegate.clipToPage != clipToPage ||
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

class _PaperPainter extends CustomPainter {
  _PaperPainter(this.paper, this.view, this.paperRgb);

  final PagePaper paper;
  final int? paperRgb;
  final PaperViewport view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    view.apply(canvas);
    final visible = view.visiblePage;
    paintPaper(canvas, visible, paper, rgb: paperRgb);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) =>
      oldDelegate.paperRgb != paperRgb ||
      oldDelegate.paper != paper ||
      oldDelegate.view != view;
}

/// Release speed in logical pixels per second above which a swipe is a flick.
const _flickSpeed = 600.0;

/// Finger travel past the last page that adds a page on release.
@visibleForTesting
const pullThreshold = 160.0;

/// Screen distance the pages shift for a [pull], with growing resistance.
@visibleForTesting
double pullStretch(double pull) => 160 * (1 - math.exp(-pull / 320));

class _PullCue extends StatelessWidget {
  const _PullCue({required this.pull, required this.armed, required this.text});

  final Animation<double> pull;
  final bool armed;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = armed ? colors.onPrimary : colors.onSurface;
    return AnimatedBuilder(
      animation: pull,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: armed ? colors.primary : colors.surfaceContainerHighest,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.filePlus, size: 20, color: foreground),
              const SizedBox(width: 8),
              Text(text, style: TextStyle(color: foreground)),
            ],
          ),
        ),
      ),
      builder: (context, child) {
        if (pull.value <= 0) return const SizedBox.shrink();
        // Rise with the stretch until centered in the space it opens.
        return Align(
          alignment: Alignment.bottomCenter,
          child: FractionalTranslation(
            translation: const Offset(0, .5),
            child: Transform.translate(
              offset: Offset(0, -pullStretch(pull.value) / 2),
              child: Opacity(
                opacity: (pull.value / pullThreshold).clamp(0.0, 1.0),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Screen distance a vertical page flick travels for a release [speed] in
/// logical pixels per second. Gentle flicks glide a short way; fast flicks
/// pass several pages, up to ten screen heights.
@visibleForTesting
double flickDistance(double speed, double screen) {
  final glide = math.min(speed * .085, 640.0);
  final ramp = ((speed - 600) / 1200).clamp(0.0, 1.0);
  final boost = 1 + ((speed - 1800) / 2200).clamp(0.0, 1.5);
  final momentum = speed / 2 * ramp * boost;
  return math.min(math.max(glide, momentum), screen * 10);
}

/// Exponential decay from the release speed to rest, normalized to the
/// motion controller's 0 to 1 range.
class _Momentum extends Curve {
  const _Momentum(this.speed, this.decay);

  final double speed;
  final double decay;

  @override
  double transformInternal(double t) =>
      (1 - math.exp(-decay * t)) / (1 - math.exp(-decay));

  /// Signed vertical speed in pixels per second at progress [t].
  double velocityAt(double t) =>
      speed * math.exp(-decay * t) / (1 - math.exp(-decay));
}

class _EraserTipPainter extends CustomPainter {
  _EraserTipPainter(this.tip, this.diameter) : super(repaint: tip);
  final ValueListenable<Offset?> tip;
  final double diameter;
  @override
  void paint(Canvas canvas, Size size) {
    final center = tip.value;
    if (center == null) return;
    final outline = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(
      center,
      diameter / 2,
      outline
        ..strokeWidth = 3
        ..color = Colors.white,
    );
    canvas.drawCircle(
      center,
      diameter / 2,
      outline
        ..strokeWidth = 1.5
        ..color = const Color(0xff555555),
    );
  }

  @override
  bool shouldRepaint(_EraserTipPainter old) =>
      old.diameter != diameter || old.tip != tip;
}
