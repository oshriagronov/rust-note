import 'package:material_ui/material_ui.dart';

import 'editor_controller.dart';
import 'stroke_capture.dart';
import 'writing_canvas.dart';

class EditorScreen extends StatelessWidget {
  const EditorScreen({
    required this.controller,
    this.showLibrary = false,
    super.key,
  });

  final EditorController controller;
  final bool showLibrary;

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
        final page = controller.page;
        final saveError = controller.saveError;
        final reopenError = controller.reopenError;
        final pageError = controller.pageError;
        final preferenceError = controller.preferenceError;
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
          _ when preferenceError != null => label(
            'Could not save settings',
            'לא ניתן לשמור את ההגדרות',
          ),
          _ when reopenError != null => label(
            'Could not reopen notebook',
            'טעינת המחברת נכשלה',
          ),
          _ when controller.saving => label('Saving…', 'שומר…'),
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

        return PopScope(
          canPop: controller.canLeave,
          child: Scaffold(
            backgroundColor: dark
                ? const Color(0xff202025)
                : const Color(0xffecebf1),
            body: SafeArea(
              child: Column(
                children: [
                  Material(
                    color: colors.surface,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            22,
                            8,
                            16,
                            4,
                          ),
                          child: Row(
                            children: [
                              if (showLibrary)
                                IconButton(
                                  tooltip: MaterialLocalizations.of(context)
                                      .backButtonTooltip,
                                  onPressed: controller.canLeave
                                      ? () => Navigator.maybePop(context)
                                      : null,
                                  icon: const BackButtonIcon(),
                                )
                              else
                                Icon(
                                  Icons.auto_stories_outlined,
                                  color: colors.primary,
                                  size: 26,
                                ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  page.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: label('Reopen notebook', 'פתיחה מחדש'),
                                onPressed: controller.canReopen
                                    ? controller.reopen
                                    : null,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Align(
                            alignment: controller.leftHanded
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                SegmentedButton<WritingTool>(
                                  showSelectedIcon: false,
                                  segments: [
                                    ButtonSegment(
                                      value: WritingTool.pen,
                                      icon: const Icon(Icons.draw_outlined),
                                      label: Text(label('Pen', 'עט')),
                                    ),
                                    ButtonSegment(
                                      value: WritingTool.highlighter,
                                      icon: const Icon(
                                        Icons.border_color_outlined,
                                      ),
                                      label: Text(label('Highlighter', 'מרקר')),
                                    ),
                                  ],
                                  selected: {controller.tool},
                                  onSelectionChanged: (tool) =>
                                      controller.selectTool(tool.single),
                                ),
                                IconButton.outlined(
                                  tooltip: label(
                                    'Draw with finger',
                                    'כתיבה באצבע',
                                  ),
                                  isSelected: controller.fingerDrawing,
                                  onPressed: controller.savingPreference
                                      ? null
                                      : controller.toggleFingerDrawing,
                                  icon: const Icon(Icons.touch_app_outlined),
                                  selectedIcon: const Icon(Icons.touch_app),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: WritingCanvas(
                        controller: controller,
                        accessibilityLabel: label(
                          'Writing canvas, page $pageNumber',
                          'אזור כתיבה, עמוד $pageNumber',
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(22, 4, 22, 8),
                    child: Row(
                      children: [
                        if (controller.loadPage != null)
                          IconButton(
                            tooltip: label('Previous page', 'העמוד הקודם'),
                            onPressed: controller.canReopen && pageNumber > 1
                                ? () => controller.goToPage(pageNumber - 1)
                                : null,
                            icon: Icon(
                              he ? Icons.chevron_right : Icons.chevron_left,
                            ),
                          ),
                        Text(
                          label(
                            'Page $pageNumber of $pageCount',
                            'עמוד $pageNumber מתוך $pageCount',
                          ),
                        ),
                        if (controller.loadPage != null)
                          IconButton(
                            tooltip: label('Next page', 'העמוד הבא'),
                            onPressed:
                                controller.canReopen && pageNumber < pageCount
                                ? () => controller.goToPage(pageNumber + 1)
                                : null,
                            icon: Icon(
                              he ? Icons.chevron_left : Icons.chevron_right,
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
                        const SizedBox(width: 14),
                        Expanded(
                          child: Semantics(
                            liveRegion:
                                saveError != null ||
                                reopenError != null ||
                                pageError != null ||
                                preferenceError != null,
                            child: Text(
                              status,
                              textAlign: TextAlign.end,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (saveError != null ||
                      reopenError != null ||
                      pageError != null ||
                      preferenceError != null ||
                      controller.durabilityWarning ||
                      controller.pageDurabilityWarning)
                    _StorageMessage(
                      error:
                          saveError ??
                          reopenError ??
                          pageError ??
                          preferenceError,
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
