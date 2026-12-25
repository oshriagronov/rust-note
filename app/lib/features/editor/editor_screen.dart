import 'dart:async';

import 'package:flutter/services.dart';

import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;

import '../../rendering/ink_path.dart';

import 'package:material_ui/material_ui.dart';

import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'page_browser.dart';
import '../../platform/file_share.dart';
import '../../platform/photo_picker.dart';
import '../text_size.dart';
import '../../rendering/page_image.dart';
import 'share_sheet.dart';
import 'stroke_capture.dart';
import 'writing_canvas.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    required this.controller,
    this.showLibrary = false,
    super.key,
  });

  final EditorController controller;
  final bool showLibrary;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const _noteView = MethodChannel('org.rustnote/note_view');

  late final _pagePreviews = PageBrowserPreviews(controller);
  Timer? _warmup;
  Timer? _pageCounterTimer;
  bool _pageCounterVisible = false;
  bool _pagesOpen = false;

  void _onPageScroll() {
    _pageCounterTimer?.cancel();
    if (!_pageCounterVisible) setState(() => _pageCounterVisible = true);
    _pageCounterTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _pageCounterVisible = false);
    });
  }

  void _onArtworkChanged() {
    _pagePreviews.invalidateCurrent();
    _scheduleWarmup();
  }

  void _scheduleWarmup() {
    _warmup?.cancel();
    if (controller.loadPagePreview == null ||
        controller.infiniteCanvas ||
        _pagesOpen) {
      return;
    }
    _warmup = Timer(const Duration(milliseconds: 400), () {
      bool idle() {
        if (!mounted ||
            _pagesOpen ||
            !controller.canReopen ||
            ModalRoute.isCurrentOf(context) != true) {
          return false;
        }
        // Recheck between thumbnails too. Resume the unfinished warmup
        // after navigation without evicting any ready previews.
        if (_canvas.currentState?.isNavigating == true) {
          _scheduleWarmup();
          return false;
        }
        return true;
      }

      if (idle()) unawaited(_pagePreviews.prepare(context, idle));
    });
  }

  @override
  void initState() {
    super.initState();
    controller.artworkEdits.addListener(_onArtworkChanged);
    _scheduleWarmup();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_configureNoteView(active: true));
    });
  }

  @override
  void dispose() {
    _warmup?.cancel();
    _pageCounterTimer?.cancel();
    controller.artworkEdits.removeListener(_onArtworkChanged);
    unawaited(_configureNoteView(active: false));
    super.dispose();
  }

  Future<void> _configureNoteView({required bool active}) async {
    final defaults = controller.editorDefaults;
    if (defaults == null ||
        !(defaults.keepDeviceAwake ||
            defaults.hideStatusBar ||
            defaults.hideNavigationBar)) {
      return;
    }
    try {
      await _noteView.invokeMethod<void>('configure', {
        'awake': active && defaults.keepDeviceAwake,
        'status': active && defaults.hideStatusBar,
        'navigation': active && defaults.hideNavigationBar,
      });
    } on MissingPluginException {
      // Host previews have no mobile system bars.
    } on PlatformException catch (error, stack) {
      developer.log(
        'Could not update note view',
        error: error,
        stackTrace: stack,
      );
    }
  }

  // Invert luminance in the live canvas while retaining hue where possible.
  static const _darkContent = ColorFilter.matrix([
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

  final _canvas = GlobalKey<WritingCanvasState>();
  final _surface = GlobalKey();
  Future<int?> _sample(Offset global) async {
    final boundary =
        _surface.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final point = boundary.globalToLocal(global);
    if (!(Offset.zero & boundary.size).contains(point)) return null;
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return bytes == null
          ? null
          : bytes.getUint32(
                  4 * (point.dy.floor() * image.width + point.dx.floor()),
                ) >>
                8;
    } finally {
      image.dispose();
    }
  }

  bool _focus = false;
  bool _showPresets = false;
  bool _exporting = false;
  bool _inserting = false;

  EditorController get controller => widget.controller;

  void _tapTool(WritingTool tool) {
    final alreadySelected = controller.tool == tool;
    setState(
      () => _showPresets = alreadySelected && tool.hasPresets && !_showPresets,
    );
    if (!alreadySelected) controller.selectTool(tool);
  }

  void _closePresets() {
    if (_showPresets) setState(() => _showPresets = false);
  }

  Future<void> _openPages(EditorLabel label) async {
    if (_pagesOpen || !controller.canReopen || _exporting || _inserting) return;
    _closePresets();
    _warmup?.cancel();
    _pagesOpen = true;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final prepared = _pagePreviews.prepare(
      context,
      () => mounted && _pagesOpen,
    );
    final number = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 140),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation.drive(
          CurveTween(curve: const Interval(0, .55, curve: Curves.easeOutCubic)),
        ),
        child: child,
      ),
      pageBuilder: (context, _, _) => SafeArea(
        child: FutureBuilder<void>(
          future: prepared,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox.shrink();
            }
            return TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              builder: (_, progress, child) => Opacity(
                opacity: (progress * 1.25).clamp(0, 1),
                child: Transform.scale(
                  scale: .96 + .04 * progress,
                  child: child,
                ),
              ),
              child: _pagesDialog(context, label),
            );
          },
        ),
      ),
    ).whenComplete(() => _pagesOpen = false);
    if (mounted && number != null) await controller.goToPage(number);
  }

  Widget _pagesDialog(BuildContext context, EditorLabel label) => Dialog(
    insetPadding: const EdgeInsets.all(20),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    clipBehavior: Clip.antiAlias,
    child: FractionallySizedBox(
      heightFactor: .78,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => PopScope(
            canPop: controller.canReopen,
            child: PageBrowser(
              controller: controller,
              previews: _pagePreviews,
              label: label,
              onClose: () => Navigator.pop(context),
              onSelect: (number) => Navigator.pop(context, number),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> _enterText(Offset position, EditorLabel label) async {
    if (_inserting || _exporting || !controller.canReopen) return;
    setState(() => _inserting = true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TextEntry(
          initialSize: NoteTextSize.nearest(
            controller.editorDefaults?.fontSize ?? NoteTextSize.small.points,
          ),
          label: label,
          insert: (text, size) => controller.insertText(position, text, size),
        ),
      );
    } finally {
      if (mounted) setState(() => _inserting = false);
    }
  }

  Future<void> _addPhoto(PhotoSource source, EditorLabel label) async {
    if (_inserting || _exporting || !controller.canReopen) return;
    final placement = _canvas.currentState?.photoPlacement;
    if (placement == null || !controller.activatePage(placement.pageId)) return;
    setState(() {
      _inserting = true;
      _showPresets = false;
    });
    try {
      final bytes = await pickPhoto(source);
      if (bytes != null &&
          mounted &&
          controller.activatePage(placement.pageId)) {
        await controller.insertImage(placement.center, bytes);
      }
    } catch (error, stack) {
      developer.log(
        'Photo import failed',
        name: 'rust_note',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(switch (source) {
              PhotoSource.camera => label(
                'Could not take a picture',
                'לא ניתן לצלם תמונה',
              ),
              PhotoSource.files || PhotoSource.gallery => label(
                'Could not open the selected photo',
                'לא ניתן לפתוח את התמונה שנבחרה',
              ),
            }),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _inserting = false);
    }
  }

  Future<void> _export(Rect origin, EditorLabel label) async {
    final export = controller.exportPdf;
    if (export == null || !controller.canReopen || _exporting) return;
    final choice = await showModalBottomSheet<ShareChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => ShareSheet(
        controller: controller,
        title: controller.page.title,
        canvas: controller.infiniteCanvas,
        allowNote: controller.exportNote != null,
        label: label,
      ),
    );
    if (!mounted || choice == null || !controller.canReopen) return;
    final numbers = choice.numbers;
    final ids = [for (final n in numbers) controller.pageIdAt(n - 1)];
    final images =
        choice.type == ExportFileType.jpg || choice.type == ExportFileType.png;
    final title = !images && numbers.length == 1 && controller.pageCount > 1
        ? '${controller.page.title} - ${label('Page', 'עמוד')} ${numbers.single}'
        : controller.page.title;
    Future<void> image(File file, int number) async {
      final id = controller.pageIdAt(number - 1);
      final snapshot = id == controller.page.id
          ? null
          : await controller.loadPage!(id);
      final bytes = await renderPageImage(
        size: controller.pageSizeAt(number - 1),
        paperRgb: snapshot?.paperRgb ?? controller.page.paperRgb,
        paper: snapshot?.paper ?? controller.paper,
        marks:
            snapshot?.strokes.map(InkPath.committed).toList() ??
            controller.committed.value,
        infiniteCanvas: controller.infiniteCanvas,
        jpeg: choice.type == ExportFileType.jpg,
      );
      await file.writeAsBytes(bytes, flush: true);
    }

    setState(() {
      _exporting = true;
      _showPresets = false;
    });
    try {
      await exportFile(
        type: choice.type,
        title: title,
        origin: origin,
        suffixes: images && !controller.infiniteCanvas
            ? [for (final n in numbers) " - ${label('Page', 'עמוד')} $n"]
            : const [''],
        write: (file, index) async {
          if (images) return image(file, numbers[index]);
          if (choice.type == ExportFileType.backup) {
            return controller.exportNote!(file.path, ids);
          }
          final bytes = ids.length == controller.pageCount
              ? await export(null)
              : await controller.sharePdf!(ids);
          await file.writeAsBytes(bytes, flush: true);
        },
      );
    } catch (error, stack) {
      developer.log(
        'File share failed',
        name: 'rust_note',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              label('Could not share the file', 'לא ניתן לשתף את הקובץ'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final matchContent =
        dark && (controller.editorDefaults?.contentMatchesTheme ?? false);
    final he = Localizations.localeOf(context).languageCode == 'he';
    String label(String english, String hebrew) => he ? hebrew : english;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final saveError = controller.saveError;
        final reopenError = controller.reopenError;
        final pageError = controller.pageError;
        final editError = controller.editError;
        final pageNumber = controller.pageNumber;
        final pageCount = controller.pageCount;
        final storageError = saveError ?? reopenError ?? pageError ?? editError;
        return PopScope(
          canPop: controller.canReopen && !_exporting && !_inserting,
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: dark
                ? const Color(0xff202025)
                : const Color(0xffecebf1),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final railOnLeft = controller.leftHanded;
                  final narrow = bounds.maxWidth < 600;
                  final railSharesLeadingSide = railOnLeft != he;
                  final symmetricInset = !narrow && railSharesLeadingSide;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      AbsorbPointer(
                        absorbing: _exporting || _inserting,
                        child: _contentTheme(
                          matchContent,
                          RepaintBoundary(
                            key: _surface,
                            child: WritingCanvas(
                              key: _canvas,
                              controller: controller,
                              label: label,
                              onContact: _closePresets,
                              onPageScroll: _onPageScroll,
                              onFocus: () => setState(() => _focus = !_focus),
                              onOptions: () {
                                if (!controller.tool.hasPresets) return;
                                setState(() {
                                  _showPresets = _focus || !_showPresets;
                                  _focus = false;
                                });
                              },
                              onAddPage:
                                  controller.addPage != null &&
                                      controller.canReopen &&
                                      !_exporting &&
                                      !_inserting
                                  ? controller.createPage
                                  : null,
                              onInsertText: (position) =>
                                  _enterText(position, label),
                              accessibilityLabel: controller.infiniteCanvas
                                  ? label('Infinite canvas', 'קנבס אינסופי')
                                  : label(
                                      'Writing canvas, page $pageNumber',
                                      'אזור כתיבה, עמוד $pageNumber',
                                    ),
                            ),
                          ),
                        ),
                      ),
                      if (!_focus)
                        Positioned(
                          top: 10,
                          left: symmetricInset || narrow && railOnLeft
                              ? 62
                              : 10,
                          right: symmetricInset || narrow && !railOnLeft
                              ? 62
                              : 10,
                          child: AbsorbPointer(
                            absorbing: _inserting,
                            child: EditorToolbar(
                              sample: _sample,
                              controller: controller,
                              label: label,
                              showLibrary: widget.showLibrary,
                              showPresets: _showPresets,
                              onToolTap: _tapTool,
                              onPhotoSelected: _exporting || _inserting
                                  ? null
                                  : (source) => _addPhoto(source, label),
                            ),
                          ),
                        ),
                      if (!_focus)
                        Positioned(
                          top: 10,
                          bottom: 10,
                          left: railOnLeft ? 10 : null,
                          right: railOnLeft ? null : 10,
                          child: SingleChildScrollView(
                            primary: false,
                            child: EditorActions(
                              controller: controller,
                              label: label,
                              onFitCanvas: () =>
                                  _canvas.currentState?.fitCanvas(),
                              onOpenPages: () => _openPages(label),
                              exporting: _exporting,
                              inserting: _inserting,
                              onExport: (rect) => _export(rect, label),
                            ),
                          ),
                        ),
                      if (_focus)
                        PositionedDirectional(
                          top: 10,
                          end: 10,
                          child: IconButton.filledTonal(
                            tooltip: label(
                              'Exit focus mode',
                              'יציאה ממצב ריכוז',
                            ),
                            onPressed: () => setState(() => _focus = false),
                            icon: const Icon(Icons.fullscreen_exit),
                          ),
                        ),
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 10,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: controller.leftHanded
                              ? (he
                                    ? CrossAxisAlignment.end
                                    : CrossAxisAlignment.start)
                              : (he
                                    ? CrossAxisAlignment.start
                                    : CrossAxisAlignment.end),
                          children: [
                            IgnorePointer(
                              child: ExcludeSemantics(
                                excluding:
                                    controller.tool != WritingTool.text &&
                                    !controller.infiniteCanvas &&
                                    !_pageCounterVisible,
                                child: AnimatedOpacity(
                                  opacity:
                                      controller.tool == WritingTool.text ||
                                          controller.infiniteCanvas ||
                                          _pageCounterVisible
                                      ? 1
                                      : 0,
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 160),
                                  child: EditorPalette(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      child: switch (controller.tool) {
                                        WritingTool.text => Text(
                                          label(
                                            'Tap the page to add text',
                                            'יש להקיש על הדף להוספת טקסט',
                                          ),
                                        ),
                                        _ when controller.infiniteCanvas =>
                                          Text(
                                            label(
                                              'Infinite canvas',
                                              'קנבס אינסופי',
                                            ),
                                          ),
                                        _ => Text(
                                          label(
                                            '$pageNumber of $pageCount',
                                            '$pageNumber מתוך $pageCount',
                                          ),
                                          semanticsLabel: label(
                                            'Page $pageNumber of $pageCount',
                                            'עמוד $pageNumber מתוך $pageCount',
                                          ),
                                        ),
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (storageError != null ||
                                controller.durabilityWarning ||
                                controller.pageDurabilityWarning)
                              _StorageMessage(
                                error: storageError,
                                message: label(
                                  'The change is visible. Storage could not confirm it will survive a restart.',
                                  'השינוי מוצג. לא ניתן לאמת שהוא יישמר לאחר הפעלה מחדש.',
                                ),
                                retryLabel: label('Retry', 'ניסיון חוזר'),
                                discardLabel: label(
                                  'Discard stroke',
                                  'מחיקת הקו',
                                ),
                                retry: saveError != null
                                    ? controller.retrySave
                                    : reopenError != null
                                    ? controller.reopen
                                    : null,
                                discard: saveError != null
                                    ? controller.discardFailedStroke
                                    : null,
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StorageMessage extends StatelessWidget {
  const _StorageMessage({
    required this.error,
    required this.message,
    required this.retryLabel,
    required this.discardLabel,
    this.retry,
    this.discard,
  });

  final Object? error;
  final String message;
  final String retryLabel;
  final String discardLabel;
  final VoidCallback? retry;
  final VoidCallback? discard;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(22, 4, 12, 4),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: colors.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error?.toString() ?? message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ),
            ),
            if (discard != null)
              TextButton(onPressed: discard, child: Text(discardLabel)),
            if (retry != null)
              TextButton(onPressed: retry, child: Text(retryLabel)),
          ],
        ),
      ),
    );
  }
}

class _TextEntry extends StatefulWidget {
  const _TextEntry({
    required this.label,
    required this.insert,
    required this.initialSize,
  });
  final NoteTextSize initialSize;

  final EditorLabel label;
  final Future<bool> Function(String, double) insert;

  @override
  State<_TextEntry> createState() => _TextEntryState();
}

class _TextEntryState extends State<_TextEntry> {
  final _text = TextEditingController();
  late NoteTextSize _size = widget.initialSize;
  bool _busy = false;
  bool _failed = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    final saved = await widget.insert(_text.text, _size.points.toDouble());
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final firstStrong = RegExp(r'[A-Za-z\u0590-\u08FF]')
        .firstMatch(_text.text)
        ?.group(0);
    final direction = firstStrong == null
        ? Directionality.of(context)
        : firstStrong.codeUnitAt(0) >= 0x590
        ? TextDirection.rtl
        : TextDirection.ltr;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(label('Add text', 'הוספת טקסט')),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                autofocus: true,
                controller: _text,
                textDirection: direction,
                minLines: 3,
                maxLines: 6,
                maxLength: 1024,
                readOnly: _busy,
                onChanged: (_) => setState(() => _failed = false),
                decoration: InputDecoration(
                  labelText: label('Text', 'טקסט'),
                  errorText: _failed
                      ? label(
                          'Could not save the text. Check the length and try again.',
                          'לא ניתן לשמור את הטקסט. יש לבדוק את האורך ולנסות שוב.',
                        )
                      : null,
                ),
              ),
              TextSizeChoice(
                value: _size,
                onChanged: _busy
                    ? null
                    : (size) => setState(() => _size = size),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: !_busy && _text.text.trim().isNotEmpty ? _submit : null,
            child: Text(label('Insert text', 'הכנסת טקסט')),
          ),
        ],
      ),
    );
  }
}
