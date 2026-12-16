import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/artwork_images.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'template_dialog.dart';

class PageBrowser extends StatelessWidget {
  const PageBrowser({
    required this.controller,
    required this.label,
    required this.onSelect,
    required this.onClose,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final ValueChanged<int> onSelect;
  final VoidCallback onClose;

  Future<void> _action(
    BuildContext context,
    int id,
    int number,
    PageAction action,
  ) async {
    PagePaper? template;
    if (action == PageAction.setTemplate) {
      late final PagePreview preview;
      try {
        preview = await controller.loadPagePreview!(id);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                label('Preview unavailable', 'התצוגה המקדימה לא זמינה'),
              ),
            ),
          );
        }
        return;
      }
      if (!context.mounted) return;
      template = await showDialog<PagePaper>(
        context: context,
        builder: (_) => TemplateDialog(
          current: preview.paper,
          canvas: false,
          pageNumber: number,
          label: label,
        ),
      );
      if (template == null) return;
    } else if (action == PageAction.delete || action == PageAction.clear) {
      final delete = action == PageAction.delete;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            delete
                ? label('Delete page $number?', 'למחוק את עמוד $number?')
                : label('Clear page $number?', 'לנקות את עמוד $number?'),
          ),
          content: Text(
            delete
                ? label('This cannot be undone.', 'לא ניתן לבטל את המחיקה.')
                : label(
                    'Remove all content and keep the template.',
                    'כל התוכן יוסר והתבנית תישמר.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(label('Cancel', 'ביטול')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                delete ? label('Delete', 'מחיקה') : label('Clear', 'ניקוי'),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    if (context.mounted) {
      await controller.changePages(id, action, template: template);
    }
  }

  Widget _menu(BuildContext context, int id, int number) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface.withValues(alpha: .92),
      shape: const CircleBorder(),
      child: PopupMenuButton<PageAction>(
        tooltip: label('Page $number options', 'אפשרויות עמוד $number'),
        enabled: controller.canReopen,
        icon: const Icon(Icons.more_vert_rounded),
        position: PopupMenuPosition.under,
        color: colors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: (action) => _action(context, id, number, action),
        itemBuilder: (_) => [
          for (final (action, name, icon) in [
            (
              PageAction.add,
              label('Add page', 'הוספת עמוד'),
              Icons.note_add_outlined,
            ),
            (
              PageAction.duplicate,
              label('Duplicate', 'שכפול'),
              Icons.copy_outlined,
            ),
            (
              PageAction.setTemplate,
              label('Set template', 'הגדרת תבנית'),
              Icons.grid_on_outlined,
            ),
            (
              PageAction.clear,
              label('Clear page', 'ניקוי עמוד'),
              Icons.layers_clear_outlined,
            ),
            (
              PageAction.delete,
              label('Delete', 'מחיקה'),
              Icons.delete_outline_rounded,
            ),
          ]) ...[
            if (action == PageAction.delete) const PopupMenuDivider(),
            PopupMenuItem(
              value: action,
              enabled: action != PageAction.delete || controller.pageCount > 1,
              child: Row(
                children: [
                  Icon(
                    icon,
                    color:
                        action == PageAction.delete && controller.pageCount > 1
                        ? colors.error
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      name,
                      style:
                          action == PageAction.delete &&
                              controller.pageCount > 1
                          ? TextStyle(color: colors.error)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainer,
      elevation: 5,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label('Pages', 'עמודים'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: label('Close pages', 'סגירת עמודים'),
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Scrollbar(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                onReorderItem: (from, to) {
                  if (from != to && controller.canReopen) {
                    controller.changePages(
                      controller.pageIdAt(from),
                      PageAction.move,
                      destination: to,
                    );
                  }
                },
                padding: const EdgeInsets.all(16),
                itemCount: controller.pageCount,
                itemBuilder: (context, index) {
                  final id = controller.pageIdAt(index);
                  final number = index + 1;
                  final current = controller.pageNumber == number;
                  return Padding(
                    key: ValueKey(id),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Stack(
                      children: [
                        ReorderableDelayedDragStartListener(
                          index: index,
                          enabled:
                              controller.managePage != null &&
                              controller.canReopen,
                          child: PageTile(
                            key: ValueKey((
                              id,
                              current ? controller.committed.value : null,
                              controller.paperRevision,
                              current ? controller.paper : null,
                            )),
                            load: () => controller.loadPagePreview!(id),
                            number: number,
                            name: label(
                              'Open page $number',
                              'פתיחת עמוד $number',
                            ),
                            unavailable: label(
                              'Preview unavailable',
                              'התצוגה המקדימה לא זמינה',
                            ),
                            current: current,
                            onTap: controller.canReopen
                                ? () => onSelect(number)
                                : null,
                          ),
                        ),
                        if (controller.managePage != null)
                          PositionedDirectional(
                            top: 10,
                            end: 10,
                            child: _menu(context, id, number),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PageTile extends StatefulWidget {
  const PageTile({
    this.selectable = false,
    required this.load,
    required this.number,
    required this.name,
    required this.unavailable,
    required this.current,
    required this.onTap,
    super.key,
  });

  final bool selectable;
  final Future<PagePreview> Function() load;
  final int number;
  final String name;
  final String unavailable;
  final bool current;
  final VoidCallback? onTap;

  @override
  State<PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<PageTile> {
  late final _preview = widget.load();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final outline = widget.current ? colors.primary : colors.outlineVariant;
    return Semantics(
      label: widget.name,
      selected: widget.current,
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: FutureBuilder<PagePreview>(
                  future: _preview,
                  builder: (context, snapshot) {
                    final page = snapshot.data;
                    return AspectRatio(
                      aspectRatio:
                          (widget.selectable || page == null
                                  ? .75
                                  : page.width / page.height)
                              .clamp(.45, 2.2),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: page != null
                                ? Builder(
                                    builder: (_) {
                                      final marks = page.strokes
                                          .map(InkPath.committed)
                                          .toList();
                                      return ArtworkImages(
                                        marks: marks,
                                        builder: (images) => CustomPaint(
                                          painter: _ThumbnailPainter(
                                            page,
                                            marks,
                                            images,
                                          ),
                                        ),
                                      );
                                    },
                                  )
                                : Center(
                                    child: snapshot.hasError
                                        ? Text(
                                            widget.unavailable,
                                            textAlign: TextAlign.center,
                                          )
                                        : const SizedBox.square(
                                            dimension: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                  ),
                          ),
                          if (widget.selectable && widget.current)
                            PositionedDirectional(
                              top: 6,
                              start: 6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.check_circle,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: outline,
                                  width: widget.current ? 2 : 1,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 5),
              ExcludeSemantics(
                child: Text(
                  '${widget.number}',
                  style: TextStyle(
                    color: widget.current
                        ? colors.primary
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailPainter extends CustomPainter {
  _ThumbnailPainter(this.page, this.ink, this.images);
  final PagePreview page;
  final List<InkPath> ink;
  final Map<int, ui.Image> images;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = applyBoxFit(
      BoxFit.contain,
      Size(page.width, page.height),
      size,
    ).destination;
    canvas.save();
    canvas.translate(
      (size.width - scale.width) / 2,
      (size.height - scale.height) / 2,
    );
    canvas.scale(scale.width / page.width);
    final bounds = Rect.fromLTWH(0, 0, page.width, page.height);
    canvas.clipRect(bounds);
    paintPaper(canvas, bounds, page.paper, rgb: page.paperRgb);
    for (final stroke in ink) {
      stroke.draw(canvas, images);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailPainter oldDelegate) =>
      oldDelegate.page != page || oldDelegate.images != images;
}
