import 'dart:async';
import 'dart:collection';
import 'dart:developer';

import 'dart:ui' show Size;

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
    this.addPage,
    this.onFingerDrawingChanged,
    this.leftHanded = false,
    this.fingerDrawing = false,
  }) : _pageIds = [
         ...(pageIds ?? [page.pageId]),
       ],
       page = _pageDetails(page),
       committed = ValueNotifier(page.strokes.map(InkPath.committed).toList());

  final Future<StrokeUpdate> Function(StrokeInput) commitStroke;
  final Future<PageSnapshot> Function() reopenPage;
  final Future<PageSnapshot> Function(int)? loadPage;
  final Future<AddedPage> Function()? addPage;
  final Future<void> Function(bool)? onFingerDrawingChanged;
  final bool leftHanded;
  final List<int> _pageIds;
  final ValueNotifier<List<InkPath>> committed;
  final ValueNotifier<List<InkPath>> preview = ValueNotifier(const []);
  final Queue<StrokeCapture> _pending = Queue();
  StrokeCapture? _active;
  PageDetails page;
  WritingTool tool = WritingTool.pen;
  bool fingerDrawing;
  bool savingPreference = false;
  Object? preferenceError;
  bool addingPage = false;
  bool pageDurabilityWarning = false;
  bool saving = false;
  bool reopening = false;
  bool reopened = false;
  bool durabilityWarning = false;
  bool strokeLimitReached = false;
  bool _disposed = false;
  Object? saveError;
  Object? reopenError;
  Object? pageError;

  bool get canReopen => _active == null && _pending.isEmpty && !reopening;
  bool get canLeave => canReopen && !savingPreference;
  int get pageNumber => _pageIds.indexOf(page.id) + 1;
  int get pageCount => _pageIds.length;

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
    addingPage = true;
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

  Future<void> toggleFingerDrawing() async {
    if (savingPreference) return;
    final update = onFingerDrawingChanged;
    final enabled = !fingerDrawing;
    preferenceError = null;
    if (update == null) {
      fingerDrawing = enabled;
      notifyListeners();
      return;
    }
    savingPreference = true;
    notifyListeners();
    try {
      await update(enabled);
      fingerDrawing = enabled;
    } catch (error) {
      preferenceError = error;
    } finally {
      savingPreference = false;
      if (!_disposed) notifyListeners();
    }
  }

  void start(PointerDownEvent event, Size size) {
    if (_active != null || reopening || saveError != null) return;
    if (event.kind != PointerDeviceKind.stylus &&
        !(fingerDrawing && event.kind == PointerDeviceKind.touch)) {
      return;
    }
    if (_pending.length >= 32) return;
    strokeLimitReached = false;
    reopened = false;
    reopenError = null;
    pageError = null;
    _active = StrokeCapture(
      event,
      surface: size,
      pageSize: page.size,
      maxSamples: page.maxStrokeSamples,
      tool: tool,
    );
    _updatePreview();
    notifyListeners();
  }

  void move(PointerMoveEvent event, Size size) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    if (stroke.surface != size) {
      cancel(event);
      return;
    }
    if (!stroke.add(event) && !strokeLimitReached) {
      strokeLimitReached = true;
      notifyListeners();
    }
    _updatePreview();
  }

  void end(PointerUpEvent event, Size size) {
    final stroke = _active;
    if (stroke == null || event.pointer != stroke.pointer) return;
    if (stroke.surface != size) {
      cancel(event);
      return;
    }
    if (!stroke.add(event)) strokeLimitReached = true;
    _pending.addLast(stroke);
    _active = null;
    _updatePreview();
    unawaited(_savePending());
  }

  void cancel(PointerEvent event) {
    if (_active?.pointer != event.pointer) return;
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
    reopened = false;
    reopenError = null;
    pageError = null;
    notifyListeners();
    try {
      final snapshot = await load();
      if (_disposed) return;
      page = _pageDetails(snapshot);
      committed.value = snapshot.strokes.map(InkPath.committed).toList();
      reopened = fromDisk;
      strokeLimitReached = false;
      if (fromDisk) pageDurabilityWarning = false;
    } catch (error) {
      if (fromDisk) {
        reopenError = error;
      } else {
        pageError = error;
      }
    } finally {
      reopening = false;
      addingPage = false;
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
