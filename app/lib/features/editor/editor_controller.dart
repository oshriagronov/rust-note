import 'dart:async';
import 'dart:collection';
import 'dart:developer';

import 'dart:ui' show Offset, Size;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'stroke_capture.dart';

typedef PageDetails = ({String title, int id, Size size, int maxStrokeSamples});

class EditorController extends ChangeNotifier {
  EditorController({
    required PageSnapshot page,
    required this.commitStroke,
    required this.reopenPage,
    List<int>? pageIds,
    this.loadPage,
    this.loadPagePreview,
    this.exportPdf,
    this.erase,
    this.hitTestLasso,
    this.transformSelection,
    this.deleteSelection,
    this.copySelection,
    this.pasteSelection,
    this.hasSelectionClipboard = false,
    this.commitShape,
    this.setPaper,
    this.stepHistory,
    this.addPage,
    this.leftHanded = false,
    this.fingerDrawing = false,
  }) : _pageIds = [
         ...(pageIds ?? [page.pageId]),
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
  final Future<Uint8List> Function(int?)? exportPdf;

  final Future<AddedPage> Function()? addPage;
  final Future<EditorUpdate> Function(List<EraserPoint>, double, bool)? erase;
  final Future<List<int>> Function(List<EraserPoint>)? hitTestLasso;
  final Future<EditorUpdate> Function(List<int>, SelectionTransform)?
  transformSelection;
  final Future<EditorUpdate> Function(List<int>)? deleteSelection;
  final Future<EditorUpdate?> Function(List<int>, bool)? copySelection;
  final Future<EditorUpdate> Function(EraserPoint)? pasteSelection;
  bool hasSelectionClipboard;
  final Future<EditorUpdate> Function(ShapeInput)? commitShape;
  bool get canLasso => hitTestLasso != null && transformSelection != null;

  final Future<EditorUpdate> Function(PagePaper)? setPaper;
  final Future<EditorUpdate> Function(PageEdit)? stepHistory;
  final bool leftHanded;
  final List<int> _pageIds;
  final ValueNotifier<List<InkPath>> committed;
  final ValueNotifier<List<InkPath>> preview = ValueNotifier(const []);
  final Queue<StrokeCapture> _pending = Queue();
  StrokeCapture? _active;
  PageDetails page;
  WritingTool tool = WritingTool.pen;
  ShapeKind shape = ShapeKind.rectangle;
  final Map<WritingTool, int> _colors = {};
  final Map<WritingTool, double> _widths = {};
  final Map<WritingTool, StrokeLine> _lines = {};
  bool partialEraser = false;

  StrokeLine get line =>
      _lines[tool] ??
      (tool == WritingTool.pen ? StrokeLine.variable : StrokeLine.fixed);

  void selectLine(StrokeLine value) {
    _lines[tool] = value;
    notifyListeners();
  }

  void selectEraserMode({required bool partial}) {
    partialEraser = partial;
    notifyListeners();
  }

  int get color => _colors[tool] ?? tool.rgb;
  double get width => _widths[tool] ?? tool.width;
  int get shapeColor => _colors[WritingTool.pen] ?? WritingTool.pen.rgb;
  double get shapeWidth => _widths[WritingTool.pen] ?? WritingTool.pen.width;

  void selectColor(int value) {
    _colors[tool] = value;
    notifyListeners();
  }

  void selectWidth(double value) {
    _widths[tool] = value;
    notifyListeners();
  }

  PagePaper paper;
  bool canUndo;
  bool canRedo;
  bool editing = false;
  Object? editError;
  final bool fingerDrawing;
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
  int get pageNumber => _pageIds.indexOf(page.id) + 1;
  int get pageCount => _pageIds.length;
  int pageIdAt(int index) => _pageIds[index];

  Future<void> goToPage(int number) async {
    if (!canReopen ||
        number < 1 ||
        number > pageCount ||
        number == pageNumber) {
      return;
    }
    final load = loadPage;
    if (load != null) await _replacePage(() => load(_pageIds[number - 1]));
  }

  Future<void> createPage() async {
    final create = addPage;
    if (!canReopen || create == null) return;
    await _replacePage(() async {
      final result = await create();
      _pageIds.add(result.page.pageId);
      pageDurabilityWarning = !result.durable;
      return result.page;
    });
  }

  void selectTool(WritingTool value) {
    tool = value;
    notifyListeners();
  }

  void selectShape(ShapeKind value) {
    shape = value;
    selectTool(WritingTool.shape);
  }

  bool start(PointerDownEvent event, Offset pagePosition) {
    if (tool == WritingTool.lasso ||
        tool == WritingTool.shape ||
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
    reopenError = null;
    pageError = null;
    _active = StrokeCapture(
      event,
      pagePosition: pagePosition,
      pageSize: page.size,
      maxSamples: page.maxStrokeSamples,
      tool: tool,
      width: width,
      rgb: color,
      line: line,
      partialEraser: partialEraser,
    );
    _updatePreview();
    notifyListeners();
    return true;
  }

  void move(PointerMoveEvent event, Offset pagePosition) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    if (stroke.add(event, pagePosition)) _updatePreview();
  }

  void end(PointerUpEvent event, Offset pagePosition) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    stroke.add(event, pagePosition);
    if (stroke.tool == WritingTool.eraser) {
      _active = null;
      final points = stroke
          .finish()
          .samples
          .map((sample) => EraserPoint(x: sample.x, y: sample.y))
          .toList();
      unawaited(
        _applyEdit(
          () => erase!(points, stroke.width, stroke.partialEraser),
          eraserPreview: stroke.preview,
        ),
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
    _active = null;
    _updatePreview();
    notifyListeners();
  }

  Future<void> _savePending() async {
    if (saving || saveError != null || _pending.isEmpty) return;
    saving = true;
    notifyListeners();
    try {
      while (_pending.isNotEmpty && !_disposed) {
        final timing = TimelineTask()..start('Commit notebook stroke');
        try {
          final result = await commitStroke(_pending.first.finish());
          if (_disposed) return;
          final ink = InkPath.committed(result.stroke);
          _pending.removeFirst();
          // Both layers are updated before the next frame can paint.
          committed.value = [...committed.value, ink];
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
      if (!_disposed) notifyListeners();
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

  Future<void> transformLasso(
    List<int> ids,
    SelectionTransform transform,
  ) async {
    final apply = transformSelection;
    if (apply != null && ids.isNotEmpty) {
      await _applyEdit(() => apply(ids, transform));
    }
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

  Future<void> drawShape(ShapeInput input) async {
    final draw = commitShape;
    if (draw != null) await _applyEdit(() => draw(input));
  }

  Future<void> changePaper(PagePaper value) async {
    final command = setPaper;
    if (command != null && value != paper) {
      await _applyEdit(() => command(value));
    }
  }

  Future<void> editHistory(PageEdit value) async {
    final command = stepHistory;
    if (command != null) await _applyEdit(() => command(value));
  }

  Future<EditorUpdate?> _applyEdit(
    Future<EditorUpdate?> Function() command, {
    InkPath? eraserPreview,
  }) async {
    if (!canReopen) return null;
    editing = true;
    editError = null;
    preview.value = [?eraserPreview];
    notifyListeners();
    try {
      final update = await command();
      if (_disposed || update == null) return null;
      if (update.removed.isNotEmpty || update.restored.isNotEmpty) {
        final removed = update.removed.toSet();
        committed.value = [
          ...committed.value.where((ink) => !removed.contains(ink.id)),
          ...update.restored.map(InkPath.committed),
        ]..sort((first, second) => first.id!.compareTo(second.id!));
      }
      paper = update.paper;
      canUndo = update.canUndo;
      canRedo = update.canRedo;
      durabilityWarning = !update.durable;
      return update;
    } catch (error) {
      editError = error;
      return null;
    } finally {
      editing = false;
      if (!_disposed) {
        _updatePreview();
        notifyListeners();
      }
    }
  }

  void retrySave() {
    saveError = null;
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
      page = _pageDetails(snapshot);
      paper = snapshot.paper;
      canUndo = snapshot.canUndo;
      canRedo = snapshot.canRedo;
      committed.value = snapshot.strokes.map(InkPath.committed).toList();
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

  static PageDetails _pageDetails(PageSnapshot page) => (
    title: page.title,
    id: page.pageId,
    size: Size(page.width, page.height),
    maxStrokeSamples: page.maxStrokeSamples,
  );

  void _updatePreview() {
    preview.value = [
      for (final pending in _pending) pending.preview,
      if (_active case final active?) active.preview,
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    committed.dispose();
    preview.dispose();
    super.dispose();
  }
}
