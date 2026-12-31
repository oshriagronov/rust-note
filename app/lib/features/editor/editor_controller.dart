import 'dart:typed_data' show Uint8List, Uint32List;
import 'dart:async';
import 'dart:collection';
import 'dart:developer';

import 'dart:ui' show Offset, Size;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'eraser_preview.dart';
import 'scribble_sensitivity.dart';
import 'stroke_capture.dart';
import 'shape_correction.dart';
import 'text_line_snap.dart';
import '../../platform/zoom_haptics.dart';

typedef PageArtwork = ({int? paperRgb, PagePaper paper, List<InkPath> ink});
typedef _CachedPage = ({PageDetails details, PageArtwork artwork});

typedef PageDetails = ({
  String title,
  int id,
  Size size,
  int maxStrokeSamples,
  int? paperRgb,
});

class EditorController extends ChangeNotifier {
  EditorController({
    required PageSnapshot page,
    required this.commitStroke,
    required this.reopenPage,
    List<PageSize>? pages,
    this.loadPage,
    this.loadPagePreview,
    this.loadPageDraft,
    this.exportPdf,
    this.exportNote,
    this.sharePdf,
    this.erase,
    this.eraseScribble,
    this.hitTestLasso,
    this.transformSelection,
    this.editableOutline,
    this.reshape,
    this.transferSelection,
    this.deleteSelection,
    this.copySelection,
    this.pasteSelection,
    this.hasSelectionClipboard = false,
    this.commitShape,
    this.commitText,
    this.commitImage,
    this.setPaper,
    this.stepHistory,
    this.addPage,
    this.managePage,
    this.movePages,
    this.deletePages,
    this.loadSizes,
    this.leftHanded = false,
    this.fingerDrawing = false,
    this.editorDefaults,
    this.scribbleSensitivity = ScribbleSensitivity.medium,
    List<ToolPresets> presets = const [],
    List<ToolSelection> toolSelections = const [],
    this.onToolPreferencesChanged,
  }) : _presets = {for (final p in presets) p.tool: p},
       _toolSelections = {for (final s in toolSelections) s.tool: s},
       infiniteCanvas = page.infiniteCanvas,
       _pages = [
         ...(pages ??
             [
               PageSize(
                 id: page.pageId,
                 width: page.width,
                 height: page.height,
               ),
             ]),
       ],
       page = _pageDetails(page),
       paper = page.paper,
       canUndo = page.canUndo,
       canRedo = page.canRedo,
       committed = ValueNotifier(page.strokes.map(InkPath.committed).toList());

  final Future<StrokeUpdate> Function(StrokeInput) commitStroke;
  final Future<PageSnapshot> Function() reopenPage;
  final Future<PageSnapshot> Function(int)? loadPage;
  final Future<PagePreview> Function(int)? loadPagePreview;

  /// A small picture of a page with its longest side at the given pixels.
  final Future<PageDraft> Function(int id, int edge)? loadPageDraft;
  final Future<Uint8List> Function(int?)? exportPdf;
  final Future<void> Function(String, List<int>)? exportNote;
  final Future<Uint8List> Function(List<int>)? sharePdf;

  final Future<AddedPage> Function()? addPage;
  final Future<List<PageSize>> Function()? loadSizes;
  final Future<bool> Function({
    required int pageId,
    required PageAction action,
    int? destination,
    PagePaper? paper,
  })?
  managePage;
  final Future<bool> Function(List<int>, int)? movePages;
  final Future<bool> Function(List<int>)? deletePages;
  int layoutRevision = 0;
  final Future<EditorUpdate> Function(List<EraserPoint>, double, bool)? erase;
  final Future<EditorUpdate> Function(List<EraserPoint>)? eraseScribble;
  final Future<List<int>> Function(List<EraserPoint>)? hitTestLasso;
  final Future<EditorUpdate> Function(List<int>, SelectionTransform)?
  transformSelection;
  final Future<EditableOutline?> Function(int)? editableOutline;
  final Future<EditorUpdate> Function(int, List<EraserPoint>)? reshape;
  final Future<EditorUpdate> Function(List<int>, int, EraserPoint)?
  transferSelection;
  final Future<EditorUpdate> Function(List<int>)? deleteSelection;
  final Future<EditorUpdate?> Function(List<int>, bool)? copySelection;
  final Future<EditorUpdate> Function(EraserPoint)? pasteSelection;
  bool hasSelectionClipboard;
  final Future<EditorUpdate> Function(ShapeInput)? commitShape;
  final Future<EditorUpdate> Function(
    EraserPoint,
    String,
    double,
    int,
    FontFormat?,
    int?,
  )?
  commitText;
  final Future<EditorUpdate> Function(EraserPoint, Uint8List)? commitImage;
  bool get canLasso => hitTestLasso != null && transformSelection != null;

  final Future<EditorUpdate> Function(PagePaper)? setPaper;
  final Future<EditorUpdate> Function(PageEdit)? stepHistory;
  final bool leftHanded;
  final List<PageSize> _pages;
  final _cachedPages = <int, _CachedPage>{};
  Set<int> _nearby = const {};
  final _failedPages = <int>{};
  bool _loadingNearby = false;
  int? _viewportTarget;
  int pageJump = 0;
  final eraserPreview = EraserPreview();
  final ValueNotifier<List<InkPath>> committed;

  // The canvas also receives committed lists when the viewport changes pages.
  // Only actual edits should invalidate the Pages thumbnail.
  final _artworkEdits = ValueNotifier(0);
  Listenable get artworkEdits => _artworkEdits;

  void _commitArtwork(List<InkPath> ink) {
    committed.value = ink;
    _artworkEdits.value++;
  }

  final ValueNotifier<List<InkPath>> preview = ValueNotifier(const []);
  final Queue<StrokeCapture> _pending = Queue();
  StrokeCapture? _active;
  bool get hasStrokeMovement => _active?.hasMovement ?? false;
  PageDetails page;
  WritingTool _selectedTool = WritingTool.pen;
  WritingTool _lastNonEraser = WritingTool.pen;
  bool _temporaryEraser = false;
  WritingTool get selectedTool => _selectedTool;
  WritingTool get tool => _temporaryEraser ? WritingTool.eraser : _selectedTool;

  void setTemporaryEraser(bool held) {
    if (_temporaryEraser == held) return;
    _temporaryEraser = held;
    notifyListeners();
  }

  void toggleEraser() {
    if (_temporaryEraser) return;
    selectTool(
      tool == WritingTool.eraser ? _lastNonEraser : WritingTool.eraser,
    );
  }

  final Map<WritingTool, double> _widths = {};
  final void Function(ToolSelection, ToolPresets?)? onToolPreferencesChanged;
  final Map<String, ToolPresets> _presets;
  final Map<String, ToolSelection> _toolSelections;

  void applyToolPreferences(ToolSelection selection, ToolPresets? preset) {
    _toolSelections[selection.tool] = selection;
    if (preset != null) _presets[preset.tool] = preset;
    notifyListeners();
  }

  ToolSelection? get _selection => _toolSelections[tool.name];
  int get widthSlot =>
      _selection?.widthSlot ?? (tool == WritingTool.pencil ? 2 : 1);
  static double _toolWidth(double value) =>
      value.clamp(WritingTool.minWidth, WritingTool.maxWidth);

  List<double> get widths =>
      _presets[tool.name]?.widthsTenths
          .map((w) => _toolWidth(w / 10))
          .toList() ??
      switch (tool) {
        WritingTool.eraser => [4, 8, 12],
        WritingTool.highlighter => [6, 9, 12],
        WritingTool.laser => [2, 3, 5],
        _ => [1.6, 3.2, 6],
      };
  List<int> get swatches {
    final saved = _presets[tool.name]?.colors;
    if (!tool.supportsAutoInk) {
      return saved ??
          (tool == WritingTool.laser
              ? [tool.rgb, 0x2089df, 0x439f49, 0xffd635]
              : [tool.rgb, 0x3364c2, 0xc04968]);
    }
    // Preserve older palettes, including those reduced to one color.
    final basic = [
      if (tool == WritingTool.text &&
          editorDefaults != null &&
          editorDefaults!.fontRgb != autoInk)
        editorDefaults!.fontRgb,
      tool.rgb,
      0x3364c2,
      0xc04968,
    ];
    if (saved != null && saved.length >= 2) return saved;
    return {...?saved, ...basic}.take(2).toList();
  }

  int get minimumColors => tool.supportsAutoInk ? 2 : 1;

  void _updatePresets({
    List<double>? sizes,
    List<int>? colors,
    Uint8List? opacities,
  }) {
    _presets[tool.name] = ToolPresets(
      tool: tool.name,
      widthsTenths: Uint32List.fromList(
        (sizes ?? widths).map((w) => (w * 10).round()).toList(),
      ),
      colors: Uint32List.fromList(colors ?? swatches),
      opacityPercents: opacities ?? _presets[tool.name]?.opacityPercents,
    );
  }

  void _changeToolSelection(
    WritingTool target, {
    int? widthSlot,
    int? opacityPercent,
    int? color,
    StrokeLine? line,
    bool? alternateMode,
  }) {
    final old = _toolSelections[target.name];
    final selection = ToolSelection(
      tool: target.name,
      widthSlot: widthSlot ?? old?.widthSlot,
      opacityPercent: opacityPercent ?? old?.opacityPercent,
      color: color ?? old?.color,
      line: line ?? old?.line,
      alternateMode: alternateMode ?? old?.alternateMode,
    );
    _toolSelections[target.name] = selection;
    onToolPreferencesChanged?.call(selection, _presets[target.name]);
    notifyListeners();
  }

  void customizeWidth(int index, double size) {
    _updatePresets(sizes: widths.toList()..[index] = _toolWidth(size));
    selectSlot(index);
  }

  int get markerOpacity => opacityFor(highlighterOpacity);

  int opacityFor(HighlighterOpacity slot) =>
      _presets[WritingTool.highlighter.name]?.opacityPercents?[slot.index] ??
      slot.defaultPercent;

  void customizeOpacity(HighlighterOpacity slot, int percent) {
    if (tool != WritingTool.highlighter || percent < 1 || percent > 100) return;
    final values = Uint8List.fromList([
      for (final level in HighlighterOpacity.values) opacityFor(level),
    ]);
    values[slot.index] = percent;
    _updatePresets(opacities: values);
    selectHighlighterOpacity(slot);
  }

  HighlighterOpacity get highlighterOpacity {
    final percent =
        _toolSelections[WritingTool.highlighter.name]?.opacityPercent;
    return HighlighterOpacity.values.firstWhere(
      (level) => level.defaultPercent == percent,
      orElse: () => HighlighterOpacity.medium,
    );
  }

  void selectHighlighterOpacity(HighlighterOpacity level) =>
      _changeToolSelection(
        WritingTool.highlighter,
        opacityPercent: level.defaultPercent,
      );

  void selectSlot(int index) {
    _widths.remove(tool);
    _changeToolSelection(tool, widthSlot: index);
  }

  void addColor(int rgb) {
    if (rgb == autoInk) return;
    if (!swatches.contains(rgb)) _updatePresets(colors: [...swatches, rgb]);
    selectColor(rgb);
  }

  void replaceColor(int original, int rgb) {
    if (original == autoInk || rgb == autoInk) return;
    final next = swatches.toList();
    final index = next.indexOf(original);
    if (index < 0 || original == rgb) return;
    // Swap existing colors to keep every slot and avoid duplicate swatches.
    final other = next.indexOf(rgb);
    if (other >= 0) next[other] = original;
    next[index] = rgb;
    _updatePresets(colors: next);
    selectColor(rgb);
  }

  void removeColor(int rgb) {
    if (rgb == autoInk || swatches.length <= minimumColors) return;
    final next = swatches.toList()..remove(rgb);
    final selected = color;
    _updatePresets(colors: next);
    selectColor(selected == rgb ? next.first : selected);
  }

  bool _alternateMode(WritingTool target) =>
      _toolSelections[target.name]?.alternateMode ?? false;
  bool get laserTail => !_alternateMode(WritingTool.laser);
  bool get boxSelection => _alternateMode(WritingTool.lasso);
  bool get partialEraser => _alternateMode(WritingTool.eraser);

  void selectLaserTail(bool enabled) =>
      _changeToolSelection(WritingTool.laser, alternateMode: !enabled);
  void selectBox(bool box) =>
      _changeToolSelection(WritingTool.lasso, alternateMode: box);
  void selectEraserMode({required bool partial}) =>
      _changeToolSelection(WritingTool.eraser, alternateMode: partial);

  StrokeLine get line =>
      _selection?.line ??
      ((tool == WritingTool.pen ||
              tool == WritingTool.fountain ||
              tool == WritingTool.pencil)
          ? StrokeLine.variable
          : StrokeLine.fixed);

  void selectLine(StrokeLine value) => _changeToolSelection(tool, line: value);

  int get color => tool == WritingTool.text
      ? textColor
      : _selection?.color ?? (tool.supportsAutoInk ? autoInk : swatches.first);
  int displayColor(bool dark) {
    if (color != autoInk) return color;
    return useWhiteInk(
          page.paperRgb,
          committed.value,
          inverted: dark && (editorDefaults?.contentMatchesTheme ?? false),
        )
        ? 0xffffff
        : 0;
  }

  double get width =>
      _widths[tool] ??
      (tool.hasPresets && tool != WritingTool.lasso
          ? widths[widthSlot]
          : tool.width);
  int get textColor =>
      _toolSelections['text']?.color ?? editorDefaults?.fontRgb ?? autoInk;

  final recentColors = <int>[];
  void selectColor(int value) {
    if (value == autoInk) {
      if (tool.supportsAutoInk) _changeToolSelection(tool, color: value);
      return;
    }
    recentColors.remove(value);
    recentColors.insert(0, value);
    if (recentColors.length > 6) recentColors.removeLast();
    _changeToolSelection(tool, color: value);
  }

  void selectWidth(double value) {
    _widths[tool] = _toolWidth(value);
    notifyListeners();
  }

  PagePaper paper;
  bool canUndo;
  bool canRedo;
  bool editing = false;
  Object? editError;
  final bool fingerDrawing;
  final EditorDefaults? editorDefaults;
  final ScribbleSensitivity scribbleSensitivity;
  bool pageDurabilityWarning = false;
  bool saving = false;
  bool reopening = false;
  bool durabilityWarning = false;
  bool _disposed = false;
  Object? saveError;
  Object? reopenError;
  Object? pageError;

  bool get canReopen =>
      _active == null && _pending.isEmpty && !reopening && !editing;
  bool get pageReady => _viewportTarget == null || _viewportTarget == page.id;
  int get viewedPageId => _viewportTarget ?? page.id;
  late final _pageNumbers = <int, int>{
    for (final (index, item) in _pages.indexed) item.id: index + 1,
  };
  int get pageNumber => _pageNumbers[page.id] ?? 0;
  final bool infiniteCanvas;
  int get pageCount => _pages.length;
  int pageIdAt(int index) => _pages[index].id;
  Size pageSizeAt(int index) => Size(_pages[index].width, _pages[index].height);
  // Keep template updates separate from the ink cache so a pending page
  // load cannot replace newer paper with an older snapshot.
  final _papers = <int, PagePaper>{};
  int paperRevision = 0;
  int _artworkRevision = 0;

  PageArtwork? artworkAt(int id) {
    final artwork = _cachedPages[id]?.artwork;
    if (artwork == null) return null;
    return (
      paperRgb: artwork.paperRgb,
      paper: _papers[id] ?? artwork.paper,
      ink: artwork.ink,
    );
  }

  // Background page loads only change what the canvas can paint.
  final _nearbyRevision = ValueNotifier(0);
  Listenable get nearbyArtwork => _nearbyRevision;

  void syncViewport(Set<int> nearby, int primary) {
    if (_viewportTarget == primary && setEquals(_nearby, nearby)) {
      _activateViewportPage();
      return;
    }
    final wasReady = pageReady;
    _nearby = nearby;
    _viewportTarget = primary;
    _cachedPages.removeWhere((id, _) => !nearby.contains(id));
    _failedPages.retainAll(nearby);
    if (!_activateViewportPage() && wasReady != pageReady) notifyListeners();
    unawaited(_loadNearby());
  }

  bool activatePage(int id) {
    if (id == page.id) {
      _viewportTarget = id;
      return true;
    }
    final cached = _cachedPages[id];
    if (!canReopen || cached == null) return false;
    if (_nearby.contains(page.id)) _cachedPages[page.id] = _currentPage();
    _viewportTarget = id;
    _usePage(cached);
    _cachedPages.remove(id);
    notifyListeners();
    return true;
  }

  bool _activateViewportPage() {
    final target = _viewportTarget;
    return target != null && target != page.id && activatePage(target);
  }

  Future<void> _loadNearby() async {
    final load = loadPage;
    if (_loadingNearby || load == null) return;
    _loadingNearby = true;
    try {
      while (!_disposed) {
        final next = [_viewportTarget, ..._nearby]
            .whereType<int>()
            .where(
              (id) =>
                  id != page.id &&
                  !_cachedPages.containsKey(id) &&
                  !_failedPages.contains(id),
            )
            .firstOrNull;
        if (next == null) return;
        try {
          final revision = layoutRevision;
          final artworkRevision = _artworkRevision;
          final snapshot = await load(next);
          if (revision != layoutRevision ||
              artworkRevision != _artworkRevision) {
            continue;
          }
          if (_disposed) return;
          if (next != page.id && _nearby.contains(next)) {
            // Let navigation and pointer events run between batches of paths.
            final ink = <InkPath>[];
            final slice = Stopwatch()..start();
            bool stale() =>
                _disposed ||
                revision != layoutRevision ||
                artworkRevision != _artworkRevision ||
                next == page.id ||
                !_nearby.contains(next);
            for (final stroke in snapshot.strokes) {
              ink.add(InkPath.committed(stroke));
              if (slice.elapsedMicroseconds >= 1500) {
                await Future<void>.delayed(Duration.zero);
                if (stale()) break;
                slice.reset();
              }
            }
            if (stale()) continue;
            _cachedPages[next] = _cache(snapshot, ink);
            if (!_activateViewportPage()) _nearbyRevision.value++;
          }
        } catch (error) {
          if (_disposed) return;
          _failedPages.add(next);
          if (_viewportTarget == next) {
            pageError = error;
            notifyListeners();
          }
        }
      }
    } finally {
      _loadingNearby = false;
    }
  }

  Future<void> goToPage(int number, {bool jump = true}) async {
    if (!canReopen || number < 1 || number > pageCount) return;
    final id = pageIdAt(number - 1);
    final load = loadPage;
    if (!activatePage(id) && load != null) {
      await _replacePage(() => load(id));
    }
    if (!_disposed && page.id == id && jump) {
      pageJump++;
      notifyListeners();
    }
  }

  Future<void> changePages(
    int id,
    PageAction action, {
    int? destination,
    PagePaper? template,
  }) async {
    final command = managePage;
    if (command == null) return;
    await _updatePageLayout(
      () => command(
        pageId: id,
        action: action,
        destination: destination,
        paper: template,
      ),
    );
  }

  Future<bool> changeSelectedPages(List<int> ids, {int? destination}) async {
    final move = movePages;
    final delete = deletePages;
    if (ids.isEmpty || move == null || delete == null) return false;
    return _updatePageLayout(
      () => destination == null ? delete(ids) : move(ids, destination),
    );
  }

  Future<bool> _updatePageLayout(Future<bool> Function() command) async {
    if (!canReopen || infiniteCanvas) return false;
    editing = true;
    pageError = null;
    notifyListeners();
    try {
      final durable = await command();
      final sizes = await loadSizes!();
      final target = sizes.any((p) => p.id == page.id)
          ? page.id
          : sizes[(pageNumber - 1).clamp(0, sizes.length - 1)].id;
      final snapshot = await loadPage!(target);
      if (_disposed) return false;
      _pages
        ..clear()
        ..addAll(sizes);
      _pageNumbers
        ..clear()
        ..addEntries(
          _pages.indexed.map((entry) => MapEntry(entry.$2.id, entry.$1 + 1)),
        );
      _cachedPages.clear();
      _failedPages.clear();
      _papers.clear();
      _nearby = const {};
      _viewportTarget = target;
      layoutRevision++;
      paperRevision++;
      pageJump++;
      _usePage(_cache(snapshot));
      canUndo = snapshot.canUndo;
      canRedo = snapshot.canRedo;
      pageDurabilityWarning = !durable;
      return true;
    } catch (error) {
      pageError = error;
      return false;
    } finally {
      editing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> createPage() async {
    final create = addPage;
    if (infiniteCanvas || !canReopen || create == null) return;
    editing = true;
    pageError = null;
    notifyListeners();
    try {
      final result = await create();
      if (_disposed) return;
      final added = result.page;
      _pages.add(
        PageSize(id: added.pageId, width: added.width, height: added.height),
      );
      _pageNumbers[added.pageId] = _pages.length;
      pageDurabilityWarning = !result.durable;
    } catch (error) {
      pageError = error;
    } finally {
      editing = false;
      if (!_disposed) notifyListeners();
    }
  }

  WritingTool previousTool = WritingTool.pen;
  void selectTool(WritingTool value) {
    if (value != _selectedTool) previousTool = _selectedTool;
    if (value != WritingTool.eraser) _lastNonEraser = value;
    _selectedTool = value;
    notifyListeners();
  }

  bool start(PointerDownEvent event, Offset pagePosition, {double scale = 1}) {
    if (!tool.usesStrokeCapture ||
        _active != null ||
        reopening ||
        editing ||
        saveError != null) {
      return false;
    }
    if (tool == WritingTool.eraser && (!canReopen || erase == null)) {
      return false;
    }
    if (event.kind != PointerDeviceKind.stylus &&
        !(fingerDrawing && event.kind == PointerDeviceKind.touch)) {
      return false;
    }
    if (_pending.length >= 32) return false;
    final updateControls =
        _pending.isEmpty || reopenError != null || pageError != null;
    reopenError = null;
    pageError = null;
    _scale = scale;
    _anchor = event.localPosition;
    _active = StrokeCapture(
      event,
      pagePosition: pagePosition,
      pageSize: page.size,
      maxSamples: page.maxStrokeSamples,
      tool: tool,
      opacity: tool == WritingTool.highlighter ? markerOpacity / 100 : null,
      width: width,
      rgb: color,
      line: line,
      partialEraser: partialEraser,
    );
    _scheduleHold(_active!, pagePosition);
    if (tool == WritingTool.eraser) {
      _extendEraser(_active!);
    } else {
      _updatePreview();
    }
    // In a burst the controls are already locked by the pending save.
    if (updateControls) notifyListeners();
    return true;
  }

  void _extendEraser(StrokeCapture stroke) {
    final point = stroke.lastSample;
    eraserPreview.extend(
      inkPaintOrder(committed.value),
      Offset(point.x, point.y),
      stroke.width,
      stroke.partialEraser,
    );
  }

  Timer? _hold;
  late Offset _anchor;
  late double _scale;

  bool _moved(PointerEvent event) =>
      (event.localPosition - _anchor).distance > 3;

  void move(PointerMoveEvent event, Offset pagePosition) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    if (stroke.correctedPreview != null) {
      if (stroke.adjustableLine case final line?) {
        if (!stroke.adjustingLine && !_moved(event)) return;
        final tip = Offset(
          pagePosition.dx.clamp(0.0, stroke.pageSize.width),
          pagePosition.dy.clamp(0.0, stroke.pageSize.height),
        );
        if ((tip - Offset(line.start.x, line.start.y)).distance * _scale < 3) {
          return;
        }
        // Ignore hold jitter until the user starts dragging, then follow fine adjustments.
        stroke.adjustingLine = true;
        if (_applyGeometry(stroke, _adjustLine(stroke, line, tip))) {
          _updatePreview();
        }
      }
      return;
    }
    final added = stroke.add(event, pagePosition);
    if (stroke.tool == WritingTool.eraser) {
      if (added) _extendEraser(stroke);
      return;
    }
    if (_moved(event)) {
      _anchor = event.localPosition;
      _recognitionRequest++;
      _hold?.cancel();
      if (added) _scheduleHold(stroke, pagePosition);
    }
    _updatePreview();
  }

  ShapeInput _adjustLine(StrokeCapture stroke, ShapeInput line, Offset tip) {
    final (a, b) = snapLine(
      Offset(line.start.x, line.start.y),
      tip,
      paper,
      stroke.pageSize,
      _scale,
    );
    return ShapeInput(
      kind: ShapeKind.line,
      start: EraserPoint(x: a.dx, y: a.dy),
      end: EraserPoint(x: b.dx, y: b.dy),
      width: line.width,
      brush: line.brush,
      opacity: line.opacity,
      rgb: line.rgb,
    );
  }

  bool _applyGeometry(StrokeCapture stroke, ShapeInput shape) {
    if (stroke.line == StrokeLine.dotted || stroke.line == StrokeLine.dashed) {
      return stroke.correctOutline(shapeOutline(shape), shape.width);
    }
    stroke.correction = shape;
    stroke.correctedPreview = shapePreview(shape);
    return true;
  }

  void _scheduleHold(StrokeCapture stroke, Offset position) {
    if (commitShape == null ||
        !stroke.tool.usesStrokeCapture ||
        stroke.tool == WritingTool.eraser) {
      return;
    }
    final defaults = editorDefaults;
    final lines = defaults?.straightLines ?? defaults?.shapeHold ?? true;
    final shapes = defaults?.shapeHold ?? true;
    final squareRoots = defaults?.squareRoots ?? shapes;
    final smart =
        stroke.tool == WritingTool.highlighter &&
        defaults?.smartHighlighter == true;
    if (!lines && !shapes && !squareRoots && !smart) return;
    _hold?.cancel();
    _hold = Timer(const Duration(milliseconds: 500), () async {
      final input = stroke.finish();
      final capture = ++_recognitionRequest;
      ShapeInput? shape;
      final start = input.samples.first;
      if (smart &&
          (position - Offset(start.x, start.y)).distance * _scale < 12) {
        final artwork = committed.value
            .where(
              (item) =>
                  item.png != null &&
                  item.bounds.topLeft.distance < 1 &&
                  (item.bounds.width - page.size.width).abs() < 1 &&
                  (item.bounds.height - page.size.height).abs() < 1 &&
                  item.bounds.contains(position),
            )
            .firstOrNull;
        if (artwork != null) {
          try {
            final band = await snapDocumentLine(artwork, position);
            if (band != null) {
              shape = ShapeInput(
                kind: ShapeKind.line,
                start: EraserPoint(x: band.left, y: band.center.dy),
                end: EraserPoint(x: band.right, y: band.center.dy),
                width: band.height.clamp(1.0, WritingTool.maxWidth),
                brush: input.brush,
                opacity: input.opacity,
                rgb: input.rgb,
              );
            }
          } catch (_) {
            // Unavailable image data leaves the original freehand stroke intact.
          }
        }
      }
      if (_disposed || _active != stroke || capture != _recognitionRequest) {
        return;
      }
      final fit = shape == null
          ? recognizeShape(
              input,
              _scale,
              lines: lines,
              shapes: shapes,
              squareRoots: squareRoots,
            )
          : GeometryFit(shape);
      switch (fit) {
        case null:
          return;
        case GeometryFit(shape: final geometry):
          var result = geometry;
          // A smart highlight belongs to its PDF text band.
          if (shape == null && geometry.kind == ShapeKind.line) {
            stroke.adjustableLine = geometry;
            result = _adjustLine(
              stroke,
              geometry,
              Offset(geometry.end.x, geometry.end.y),
            );
          }
          if (!_applyGeometry(stroke, result)) return;
        case OutlineFit(:final points, :final width):
          if (!stroke.correctOutline(points, width)) return;
      }
      _updatePreview();
      if (defaults?.canvasHaptics == true) unawaited(vibrateZoomStop());
    });
  }

  int _recognitionRequest = 0;

  void end(PointerUpEvent event, Offset pagePosition) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    if (stroke.correctedPreview == null) stroke.add(event, pagePosition);
    finishCapture(event.pointer);
  }

  // A button transition ends the trace at its last sample, without lift drift.
  void finishCapture(int pointer) {
    final stroke = _active;
    if (stroke == null || pointer != stroke.pointer) return;
    _hold?.cancel();
    if (stroke.tool == WritingTool.eraser) {
      _extendEraser(stroke);
      _active = null;
      final points = stroke
          .finish()
          .samples
          .map((sample) => EraserPoint(x: sample.x, y: sample.y))
          .toList();
      unawaited(
        _applyEdit(() => erase!(points, stroke.width, stroke.partialEraser)),
      );
      return;
    }
    _pending.addLast(stroke);
    _active = null;
    _updatePreview();
    unawaited(_savePending());
  }

  void cancel(int pointer) {
    if (_active?.pointer != pointer) return;
    eraserPreview.clear();
    _hold?.cancel();
    _active = null;
    _updatePreview();
    notifyListeners();
  }

  Future<void> _savePending() async {
    if (saving || saveError != null || _pending.isEmpty) return;
    saving = true;
    try {
      while (_pending.isNotEmpty && !_disposed) {
        final timing = TimelineTask()..start('Commit notebook stroke');
        try {
          final pending = _pending.first;
          if (pending.correction case final shape?) {
            final update = await commitShape!(shape);
            if (_disposed) return;
            _applyUpdate(update);
            _pending.removeFirst();
            _updatePreview();
            continue;
          }
          final input = pending.finish();
          // Resolve the target in save order, including handwriting still
          // pending when this gesture started. A miss is ordinary ink.
          final scribble = eraseScribble;
          final sweep =
              scribble != null &&
                  (editorDefaults?.scribbleToErase ?? true) &&
                  committed.value.isNotEmpty
              ? pending.scribbleSweep(scribbleSensitivity)
              : null;
          if (sweep != null) {
            final update = await scribble!(sweep);
            if (_disposed) return;
            if (update.removed.isNotEmpty) {
              _applyUpdate(update);
              _pending.removeFirst();
              _updatePreview();
              continue;
            }
          }
          final result = await commitStroke(input);
          if (_disposed) return;
          final ink = InkPath.committed(result.stroke);
          _pending.removeFirst();
          // Both layers are updated before the next frame can paint.
          _commitArtwork([...committed.value, ink]);
          _updatePreview();
          durabilityWarning = !result.durable;
          canUndo = true;
          canRedo = false;
        } finally {
          timing.finish();
        }
      }
    } catch (error) {
      saveError = error;
    } finally {
      saving = false;
      if (!_disposed &&
          (_active == null || saveError != null || durabilityWarning)) {
        notifyListeners();
      }
    }
  }

  Future<List<int>> selectLasso(List<Offset> polygon) async {
    final select = hitTestLasso;
    if (!canReopen || select == null) return const [];
    editError = null;
    try {
      return await select(
        polygon.map((p) => EraserPoint(x: p.dx, y: p.dy)).toList(),
      );
    } catch (error) {
      editError = error;
      if (!_disposed) notifyListeners();
      return const [];
    }
  }

  Future<void> reshapeInk(int id, List<Offset> points) async {
    final apply = reshape;
    if (apply != null) {
      await _applyEdit(
        () =>
            apply(id, [for (final p in points) EraserPoint(x: p.dx, y: p.dy)]),
      );
    }
  }

  Future<void> transformLasso(
    List<int> ids,
    SelectionTransform transform,
  ) async {
    final apply = transformSelection;
    if (apply != null && ids.isNotEmpty) {
      await _applyEdit(() => apply(ids, transform));
    }
  }

  Future<List<int>> transferLasso(
    List<int> ids,
    int destination,
    Offset position,
  ) async {
    final transfer = transferSelection;
    if (transfer == null || ids.isEmpty) return const [];
    final update = await _applyEdit(
      () => transfer(
        ids,
        destination,
        EraserPoint(x: position.dx, y: position.dy),
      ),
    );
    return update?.restored.map((stroke) => stroke.id).toList() ?? const [];
  }

  Future<void> deleteLasso(List<int> ids) async {
    final delete = deleteSelection;
    if (delete != null && ids.isNotEmpty) await _applyEdit(() => delete(ids));
  }

  Future<void> copyLasso(List<int> ids, {required bool cut}) async {
    final copy = copySelection;
    if (copy == null || ids.isEmpty) return;
    await _applyEdit(() async {
      final update = await copy(ids, cut);
      hasSelectionClipboard = true;
      return update;
    });
  }

  Future<List<int>> pasteLasso(Offset position) async {
    final paste = pasteSelection;
    if (paste == null) return const [];
    final update = await _applyEdit(
      () => paste(EraserPoint(x: position.dx, y: position.dy)),
    );
    return update?.restored.map((stroke) => stroke.id).toList() ?? const [];
  }

  Future<bool> insertText(
    Offset position,
    String text,
    double size, {
    int? rgb,
    FontFormat? format,
    int? replaceId,
  }) async {
    final insert = commitText;
    if (!canReopen || insert == null) return false;
    await _applyEdit(
      () => insert(
        EraserPoint(x: position.dx, y: position.dy),
        text,
        size,
        rgb ?? textColor,
        format,
        replaceId,
      ),
    );
    return editError == null;
  }

  Future<void> insertImage(Offset position, Uint8List bytes) async {
    final insert = commitImage;
    if (insert == null) return;
    await _applyEdit(
      () => insert(EraserPoint(x: position.dx, y: position.dy), bytes),
    );
  }

  Future<void> changePaper(PagePaper value) async {
    final command = setPaper;
    if (command != null) {
      await _applyEdit(() => command(value));
    }
  }

  Future<void> editHistory(PageEdit value) async {
    final command = stepHistory;
    if (command != null) await _applyEdit(() => command(value));
  }

  void _applyArtworkUpdate(
    int pageId,
    PagePaper paper,
    List<int> removedIds,
    List<RenderedStroke> restored,
  ) {
    final affectsCurrentPage = pageId == page.id;
    final changesArtwork = removedIds.isNotEmpty || restored.isNotEmpty;
    if (changesArtwork) {
      final removed = removedIds.toSet();
      List<InkPath> applyArtwork(List<InkPath> ink) => [
        ...ink.where((mark) => !removed.contains(mark.id)),
        ...restored.map(InkPath.committed),
      ]..sort((first, second) => first.id!.compareTo(second.id!));

      if (affectsCurrentPage) {
        _commitArtwork(applyArtwork(committed.value));
      } else {
        _artworkRevision++;
        if (_cachedPages[pageId] case final cached?) {
          _cachedPages[pageId] = (
            details: cached.details,
            artwork: (
              paperRgb: cached.artwork.paperRgb,
              paper: paper,
              ink: applyArtwork(cached.artwork.ink),
            ),
          );
        }
        _failedPages.remove(pageId);
      }
    }
  }

  void _applyUpdate(EditorUpdate update) {
    _applyArtworkUpdate(
      update.pageId,
      update.paper,
      update.removed,
      update.restored,
    );
    if (update.otherPage case final other?) {
      _applyArtworkUpdate(
        other.pageId,
        other.paper,
        other.removed,
        other.restored,
      );
    }
    final affectsCurrentPage = update.pageId == page.id;
    if (!affectsCurrentPage || update.otherPage != null) {
      unawaited(_loadNearby());
    }
    if (update.pagePapers case final papers?) {
      for (var i = 0; i < papers.length; i++) {
        _papers[_pages[i].id] = papers[i];
      }
      paperRevision++;
      paper = _papers[page.id] ?? paper;
    } else if (!affectsCurrentPage || update.paper != paper) {
      paperRevision++;
    }
    _papers[update.pageId] = update.paper;
    if (affectsCurrentPage) paper = update.paper;
    canUndo = update.canUndo;
    canRedo = update.canRedo;
    durabilityWarning = !update.durable;
  }

  Future<EditorUpdate?> _applyEdit(
    Future<EditorUpdate?> Function() command,
  ) async {
    if (!canReopen) return null;
    editing = true;
    editError = null;
    preview.value = const [];
    notifyListeners();
    try {
      final update = await command();
      if (_disposed || update == null) return null;
      _applyUpdate(update);
      return update;
    } catch (error) {
      editError = error;
      return null;
    } finally {
      editing = false;
      if (!_disposed) {
        eraserPreview.clear();
        _updatePreview();
        notifyListeners();
      }
    }
  }

  void retrySave() {
    saveError = null;
    notifyListeners();
    unawaited(_savePending());
  }

  void discardFailedStroke() {
    if (saveError == null) return;
    _pending.removeFirst();
    saveError = null;
    _updatePreview();
    notifyListeners();
    unawaited(_savePending());
  }

  Future<void> reopen() async {
    if (!canReopen) return;
    await _replacePage(reopenPage, fromDisk: true);
  }

  Future<void> _replacePage(
    Future<PageSnapshot> Function() load, {
    bool fromDisk = false,
  }) async {
    reopening = true;
    reopenError = null;
    pageError = null;
    editError = null;
    notifyListeners();
    try {
      final snapshot = await load();
      if (_disposed) return;
      if (fromDisk) {
        _papers.clear();
        _cachedPages.clear();
        _failedPages.clear();
        _artworkRevision++;
        paperRevision++;
        unawaited(_loadNearby());
      }
      if (page.id != snapshot.pageId && _nearby.contains(page.id)) {
        _cachedPages[page.id] = _currentPage();
      }
      _viewportTarget = snapshot.pageId;
      _cachedPages.remove(snapshot.pageId);
      _usePage(_cache(snapshot));
      canUndo = snapshot.canUndo;
      canRedo = snapshot.canRedo;
      if (fromDisk) pageDurabilityWarning = false;
    } catch (error) {
      if (fromDisk) {
        reopenError = error;
      } else {
        pageError = error;
      }
    } finally {
      reopening = false;
      if (!_disposed) notifyListeners();
    }
  }

  _CachedPage _currentPage() => (
    details: page,
    artwork: (paperRgb: page.paperRgb, paper: paper, ink: committed.value),
  );

  static _CachedPage _cache(PageSnapshot page, [List<InkPath>? prepared]) => (
    details: _pageDetails(page),
    artwork: (
      paperRgb: page.paperRgb,
      paper: page.paper,
      ink: prepared ?? page.strokes.map(InkPath.committed).toList(),
    ),
  );

  void _usePage(_CachedPage cached) {
    page = cached.details;
    paper = _papers[page.id] ?? cached.artwork.paper;
    committed.value = cached.artwork.ink;
    editError = null;
    pageError = null;
  }

  void followViewport() {
    _activateViewportPage();
  }

  static PageDetails _pageDetails(PageSnapshot page) => (
    paperRgb: page.paperRgb,
    title: page.title,
    id: page.pageId,
    size: Size(page.width, page.height),
    maxStrokeSamples: page.maxStrokeSamples,
  );

  void _updatePreview() {
    preview.value = [
      for (final pending in _pending) pending.visiblePreview,
      if (_active case final active? when active.tool != WritingTool.eraser)
        active.visiblePreview,
    ];
  }

  @override
  void dispose() {
    _hold?.cancel();
    _disposed = true;
    _nearbyRevision.dispose();
    eraserPreview.dispose();
    _artworkEdits.dispose();
    committed.dispose();
    preview.dispose();
    super.dispose();
  }
}
