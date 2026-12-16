import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/artwork_images.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'template_dialog.dart';

class PageBrowser extends StatefulWidget {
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

  @override
  State<PageBrowser> createState() => _PageBrowserState();
}

class _PageBrowserState extends State<PageBrowser> {
  EditorController get controller => widget.controller;
  EditorLabel get label => widget.label;

  bool _selecting = false;
  final _selected = <int>{};

  void _toggleSelection(int id) => setState(() {
    _selecting = true;
    if (!_selected.add(id)) _selected.remove(id);
  });

  void _endSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  Future<bool> _confirmRemoval({
    required String title,
    required bool delete,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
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
      ) ??
      false;

  Future<int?> _chooseDestination(Set<int> ids, String title) {
    final remaining = [
      for (var index = 0; index < controller.pageCount; index++)
        if (!ids.contains(controller.pageIdAt(index))) index + 1,
    ];
    int? destination;
    return showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: remaining.length + 1,
              itemBuilder: (context, index) => ListTile(
                title: Text(
                  index == remaining.length
                      ? label('At end', 'בסוף')
                      : label(
                          'Before page ${remaining[index]}',
                          'לפני עמוד ${remaining[index]}',
                        ),
                ),
                selected: destination == index,
                trailing: destination == index ? const Icon(Icons.check) : null,
                onTap: () => refresh(() => destination = index),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(label('Cancel', 'ביטול')),
            ),
            FilledButton(
              onPressed: destination == null
                  ? null
                  : () => Navigator.pop(ctx, destination),
              child: Text(label('Move', 'העברה')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _moveSelected() async {
    final ids = Set<int>.of(_selected);
    final destination = await _chooseDestination(
      ids,
      label('Move ${ids.length} pages', 'העברת ${ids.length} עמודים'),
    );
    if (!mounted || destination == null) return;
    final changed = await controller.changeSelectedPages(
      ids.toList(),
      destination: destination,
    );
    if (mounted && changed) _endSelection();
  }

  Future<void> _deleteSelected() async {
    final ids = _selected.toList();
    final confirmed = await _confirmRemoval(
      title: label(
        'Delete ${ids.length} pages?',
        'למחוק ${ids.length} עמודים?',
      ),
      delete: true,
    );
    if (!mounted || !confirmed) return;
    final changed = await controller.changeSelectedPages(ids);
    if (mounted && changed) _endSelection();
  }

  Future<void> _action(int id, int number, PageAction action) async {
    PagePaper? template;
    int? destination;
    if (action == PageAction.setTemplate) {
      late final PagePreview preview;
      try {
        preview = await controller.loadPagePreview!(id);
      } catch (_) {
        if (mounted) {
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
      if (!mounted) return;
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
    } else if (action == PageAction.move) {
      destination = await _chooseDestination({
        id,
      }, label('Move page $number', 'העברת עמוד $number'));
      if (destination == null) return;
    } else if (action == PageAction.delete || action == PageAction.clear) {
      final delete = action == PageAction.delete;
      final confirmed = await _confirmRemoval(
        title: delete
            ? label('Delete page $number?', 'למחוק את עמוד $number?')
            : label('Clear page $number?', 'לנקות את עמוד $number?'),
        delete: delete,
      );
      if (!confirmed) return;
    }
    if (mounted) {
      await controller.changePages(
        id,
        action,
        template: template,
        destination: destination,
      );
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
        onSelected: (action) => _action(id, number, action),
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
              PageAction.move,
              label('Move page', 'העברת עמוד'),
              Icons.drive_file_move_outlined,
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
              enabled:
                  (action != PageAction.delete && action != PageAction.move) ||
                  controller.pageCount > 1,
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
    final ready = controller.canReopen;
    final count = _selected.length;
    final canSelect =
        controller.movePages != null && controller.deletePages != null;
    final canChangeSelection =
        ready && count > 0 && count < controller.pageCount;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Column(
        children: [
          ListTile(
            leading: IconButton(
              tooltip: _selecting
                  ? label('Cancel selection', 'ביטול בחירה')
                  : label('Close pages', 'סגירת עמודים'),
              icon: const Icon(Icons.close),
              onPressed: ready
                  ? (_selecting ? _endSelection : widget.onClose)
                  : null,
            ),
            title: Text(
              _selecting
                  ? label('$count selected', 'נבחרו $count')
                  : label('Pages', 'עמודים'),
              style: theme.textTheme.titleLarge,
            ),
            trailing: !_selecting && canSelect
                ? IconButton(
                    tooltip: label('Select pages', 'בחירת עמודים'),
                    icon: const Icon(Icons.checklist),
                    onPressed: ready
                        ? () => setState(() => _selecting = true)
                        : null,
                  )
                : null,
          ),
          if (_selecting)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: canChangeSelection ? _moveSelected : null,
                    icon: const Icon(Icons.drive_file_move_outlined),
                    label: Text(label('Move', 'העברה')),
                  ),
                  OutlinedButton.icon(
                    onPressed: canChangeSelection ? _deleteSelected : null,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(label('Delete', 'מחיקה')),
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) => Scrollbar(
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: (bounds.maxWidth / 240).floor().clamp(1, 6),
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: .76,
                  ),
                  itemCount: controller.pageCount,
                  itemBuilder: (context, index) {
                    final id = controller.pageIdAt(index);
                    final number = index + 1;
                    final current = controller.pageNumber == number;
                    final selected = _selected.contains(id);
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        PageTile(
                          key: ValueKey((
                            id,
                            current ? controller.committed.value : null,
                            controller.paperRevision,
                            current ? controller.paper : null,
                          )),
                          selectable: _selecting,
                          load: () => controller.loadPagePreview!(id),
                          number: number,
                          name: switch ((_selecting, selected)) {
                            (false, _) => label(
                              'Open page $number',
                              'פתיחת עמוד $number',
                            ),
                            (true, false) => label(
                              'Select page $number',
                              'בחירת עמוד $number',
                            ),
                            (true, true) => label(
                              'Deselect page $number',
                              'ביטול בחירת עמוד $number',
                            ),
                          },
                          unavailable: label(
                            'Preview unavailable',
                            'התצוגה המקדימה לא זמינה',
                          ),
                          current: _selecting ? selected : current,
                          onTap: ready
                              ? () => _selecting
                                    ? _toggleSelection(id)
                                    : widget.onSelect(number)
                              : null,
                          onLongPress: ready && canSelect && !_selecting
                              ? () => _toggleSelection(id)
                              : null,
                        ),
                        if (!_selecting && controller.managePage != null)
                          PositionedDirectional(
                            top: 10,
                            end: 10,
                            child: _menu(context, id, number),
                          ),
                      ],
                    );
                  },
                ),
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
    this.onLongPress,
    super.key,
  });

  final bool selectable;
  final Future<PagePreview> Function() load;
  final int number;
  final String name;
  final String unavailable;
  final bool current;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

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
        onLongPress: widget.onLongPress,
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
