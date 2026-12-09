import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';

import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'page_browser.dart';
import '../../platform/file_share.dart';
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
  bool _showPresets = false;
  bool _showPages = false;
  bool _exporting = false;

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

  void _togglePages() => setState(() {
    _showPages = !_showPages;
    _showPresets = false;
  });

  Future<void> _export(PdfScope scope, Rect origin, EditorLabel label) async {
    final export = controller.exportPdf;
    if (export == null || !controller.canReopen || _exporting) return;
    final current = scope == PdfScope.page;
    final title = current
        ? '${controller.page.title} - ${label('Page', 'עמוד')} ${controller.pageNumber}'
        : controller.page.title;
    setState(() {
      _exporting = true;
      _showPresets = false;
    });
    try {
      final bytes = await export(current ? controller.page.id : null);
      if (mounted) {
        await exportFile(
          type: ExportFileType.pdf,
          title: title,
          origin: origin,
          write: (file) async {
            await file.writeAsBytes(bytes, flush: true);
          },
        );
      }
    } catch (error, stack) {
      developer.log(
        'PDF share failed',
        name: 'rust_note',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              label('Could not share the PDF', 'לא ניתן לשתף את ה-PDF'),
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
          canPop: controller.canReopen && !_exporting && !_showPages,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _showPages && !_exporting) _togglePages();
          },
          child: Scaffold(
            backgroundColor: dark
                ? const Color(0xff202025)
                : const Color(0xffecebf1),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final panelWidth = _showPages
                      ? (bounds.maxWidth * .55).clamp(0.0, 264.0)
                      : 0.0;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      AbsorbPointer(
                        absorbing: _exporting || _showPages,
                        child: WritingCanvas(
                          key: ValueKey(controller.page.id),
                          controller: controller,
                          label: label,
                          onContact: _closePresets,
                          accessibilityLabel: label(
                            'Writing canvas, page $pageNumber',
                            'אזור כתיבה, עמוד $pageNumber',
                          ),
                        ),
                      ),
                      PositionedDirectional(
                        top: 10,
                        start: 10,
                        end:
                            panelWidth +
                            (bounds.maxWidth - panelWidth < 600 ? 62 : 10),
                        child: EditorToolbar(
                          controller: controller,
                          label: label,
                          showLibrary: widget.showLibrary,
                          showPresets: _showPresets,
                          onToolTap: _tapTool,
                          onShapeSelected: (kind) {
                            _closePresets();
                            controller.selectShape(kind);
                          },
                        ),
                      ),
                      PositionedDirectional(
                        top: 10,
                        bottom: 10,
                        end: panelWidth + 10,
                        child: SingleChildScrollView(
                          primary: false,
                          child: EditorActions(
                            controller: controller,
                            label: label,
                            showPages: _showPages,
                            onTogglePages: _togglePages,
                            exporting: _exporting,
                            onExport: (scope, rect) =>
                                _export(scope, rect, label),
                          ),
                        ),
                      ),
                      if (_showPages)
                        PositionedDirectional(
                          top: 0,
                          bottom: 0,
                          end: 0,
                          width: panelWidth,
                          child: PageBrowser(
                            controller: controller,
                            label: label,
                            onClose: _togglePages,
                            onSelect: (number) {
                              if (_exporting) return;
                              _togglePages();
                              controller.goToPage(number);
                            },
                          ),
                        ),
                      Positioned(
                        left: he ? panelWidth + 10 : 10,
                        right: he ? 10 : panelWidth + 10,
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
                            EditorPalette(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (controller.loadPage != null)
                                    IconButton(
                                      tooltip: label(
                                        'Previous page',
                                        'העמוד הקודם',
                                      ),
                                      onPressed:
                                          !_exporting &&
                                              controller.canReopen &&
                                              pageNumber > 1
                                          ? () => controller.goToPage(
                                              pageNumber - 1,
                                            )
                                          : null,
                                      icon: Icon(
                                        he
                                            ? Icons.chevron_right
                                            : Icons.chevron_left,
                                      ),
                                    ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: Text(
                                      label(
                                        'Page $pageNumber of $pageCount',
                                        'עמוד $pageNumber מתוך $pageCount',
                                      ),
                                    ),
                                  ),
                                  if (controller.loadPage != null)
                                    IconButton(
                                      tooltip: label('Next page', 'העמוד הבא'),
                                      onPressed:
                                          !_exporting &&
                                              controller.canReopen &&
                                              pageNumber < pageCount
                                          ? () => controller.goToPage(
                                              pageNumber + 1,
                                            )
                                          : null,
                                      icon: Icon(
                                        he
                                            ? Icons.chevron_left
                                            : Icons.chevron_right,
                                      ),
                                    ),
                                  if (controller.addPage != null)
                                    IconButton(
                                      tooltip: label('Add page', 'הוספת עמוד'),
                                      onPressed:
                                          !_exporting && controller.canReopen
                                          ? controller.createPage
                                          : null,
                                      icon: const Icon(Icons.note_add_outlined),
                                    ),
                                ],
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
