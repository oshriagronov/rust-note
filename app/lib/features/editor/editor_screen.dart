import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';

import 'editor_controller.dart';
import 'editor_toolbar.dart';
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
  Timer? _tapTimeout;
  WritingTool? _lastToolTap;
  bool _showPresets = false;

  EditorController get controller => widget.controller;

  void _tapTool(WritingTool tool) {
    final doubleTap = _lastToolTap == tool && _tapTimeout?.isActive == true;
    _tapTimeout?.cancel();
    _lastToolTap = tool;
    if (!doubleTap) {
      _tapTimeout = Timer(kDoubleTapTimeout, () => _lastToolTap = null);
    }
    setState(() => _showPresets = doubleTap && tool != WritingTool.eraser);
    controller.selectTool(tool);
  }

  void _closePresets() {
    _tapTimeout?.cancel();
    if (_showPresets) setState(() => _showPresets = false);
  }

  @override
  void dispose() {
    _tapTimeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
        final status = switch (controller) {
          _ when saveError != null => label(
            'Could not save stroke',
            'השמירה נכשלה',
          ),
          _ when controller.addingPage => label('Adding page…', 'מוסיף עמוד…'),
          _ when controller.reopening => label('Loading page…', 'טוען עמוד…'),
          _ when pageError != null => label(
            'Could not change page',
            'לא ניתן לעבור עמוד',
          ),
          _ when reopenError != null => label(
            'Could not reopen notebook',
            'טעינת המחברת נכשלה',
          ),
          _ when editError != null => label(
            'Could not save edit',
            'לא ניתן לשמור את העריכה',
          ),
          _ when controller.saving || controller.editing => label(
            'Saving…',
            'שומר…',
          ),
          _
              when controller.durabilityWarning ||
                  controller.pageDurabilityWarning =>
            label(
              'Could not confirm the write to disk',
              'לא ניתן לאמת את הכתיבה לאחסון',
            ),
          _ when controller.strokeLimitReached => label(
            'Start a new stroke to keep writing',
            'כדי להמשיך, יש להתחיל קו חדש',
          ),
          _ when controller.reopened => label(
            'Reopened from this device',
            'המחברת נטענה מהמכשיר',
          ),
          _ when controller.committed.value.isEmpty => label(
            'Write with your stylus',
            'אפשר לכתוב באמצעות עט המגע',
          ),
          _ => label('Saved on this device', 'נשמר במכשיר'),
        };

        final storageError = saveError ?? reopenError ?? pageError ?? editError;
        return PopScope(
          canPop: controller.canReopen,
          child: Scaffold(
            backgroundColor: dark
                ? const Color(0xff202025)
                : const Color(0xffecebf1),
            body: SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  WritingCanvas(
                    key: ValueKey(controller.page.id),
                    controller: controller,
                    onContact: _closePresets,
                    accessibilityLabel: label(
                      'Writing canvas, page $pageNumber',
                      'אזור כתיבה, עמוד $pageNumber',
                    ),
                  ),
                  Positioned(
                    top: 10,
                    left: 10,
                    right: 10,
                    child: EditorToolbar(
                      controller: controller,
                      label: label,
                      showLibrary: widget.showLibrary,
                      showPresets: _showPresets,
                      onToolTap: _tapTool,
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
                        EditorPalette(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Semantics(
                              liveRegion: storageError != null,
                              child: Text(
                                status,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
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
                                      controller.canReopen && pageNumber > 1
                                      ? () =>
                                            controller.goToPage(pageNumber - 1)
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
                                      controller.canReopen &&
                                          pageNumber < pageCount
                                      ? () =>
                                            controller.goToPage(pageNumber + 1)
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
                                  onPressed: controller.canReopen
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
                            discardLabel: label('Discard stroke', 'מחיקת הקו'),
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
              child: Text(
                error?.toString() ?? message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onErrorContainer),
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
