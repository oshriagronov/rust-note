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
  static const _tileGap = 12.0;

  EditorController get controller => widget.controller;
  EditorLabel get label => widget.label;

  bool _selecting = false;
  final _selected = <int>{};
  final _tileKeys = <int, GlobalKey>{};
  int? _dragSource;
  Set<int> _dragged = const {};
  Offset? _dragPosition;
  ({int id, bool before})? _drop;
  EdgeDraggingAutoScroller? _autoScroller;

  @override
  void dispose() {
    _autoScroller?.stopAutoScroll();
    super.dispose();
  }

  void _startDrag(int id) {
    final scrollable = Scrollable.of(_tileKeys[id]!.currentContext!);
    _autoScroller = EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: 12,
      onScrollViewScrolled: () {
        final position = _dragPosition;
        if (mounted && position != null) _trackDrag(position);
      },
    );
    setState(() {
      _dragSource = id;
      _dragged = _selecting ? Set.of(_selected) : {id};
    });
  }

  void _trackDrag(Offset position) {
    if (_dragSource == null) return;
    _dragPosition = position;
    _updateDrop(position);
    _autoScroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(center: position, width: 1, height: 72),
    );
  }

  ({int id, bool before})? _slotAt(Offset position) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    for (final entry in _tileKeys.entries) {
      if (_dragged.contains(entry.key)) continue;
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final local = box.globalToLocal(position);
      if ((Offset.zero & box.size).inflate(_tileGap / 2).contains(local)) {
        return (id: entry.key, before: (local.dx < box.size.width / 2) != rtl);
      }
    }
    return null;
  }

  void _updateDrop(Offset position) {
    final slot = _slotAt(position);
    if (slot != _drop) setState(() => _drop = slot);
  }

  void _leaveGrid() {
    _dragPosition = null;
    _autoScroller?.stopAutoScroll();
    if (_drop != null) setState(() => _drop = null);
  }

  void _finishDrag() {
    _leaveGrid();
    _autoScroller = null;
    setState(() {
      _dragSource = null;
      _dragged = const {};
    });
  }

  Future<void> _acceptDrop(Offset position) async {
    final slot = _slotAt(position);
    if (slot == null || _dragged.isEmpty) return;
    final selected = <int>[];
    final remaining = <int>[];
    for (var index = 0; index < controller.pageCount; index++) {
      final id = controller.pageIdAt(index);
      (_dragged.contains(id) ? selected : remaining).add(id);
    }
    final destination = remaining.indexOf(slot.id) + (slot.before ? 0 : 1);
    final unchanged = Iterable<int>.generate(selected.length).every(
      (index) => controller.pageIdAt(destination + index) == selected[index],
    );
    if (unchanged) return;
    final changed = await controller.changeSelectedPages(
      selected,
      destination: destination,
    );
    if (mounted && changed && _selecting) _endSelection();
  }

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

  Widget _tile(BuildContext context, int index, bool ready) {
    final id = controller.pageIdAt(index);
    final number = index + 1;
    final current = controller.pageNumber == number;
    final selected = _selected.contains(id);
    Widget thumbnail = PageTile(
      key: ValueKey((
        id,
        current ? controller.committed.value : null,
        controller.paperRevision,
        current ? controller.paper : null,
      )),
      selectable: _selecting,
      keepAlive: _dragSource == id,
      load: () => controller.loadPagePreview!(id),
      number: number,
      name: switch ((_selecting, selected)) {
        (false, _) => label('Open page $number', 'פתיחת עמוד $number'),
        (true, false) => label('Select page $number', 'בחירת עמוד $number'),
        (true, true) => label(
          'Deselect page $number',
          'ביטול בחירת עמוד $number',
        ),
      },
      unavailable: label('Preview unavailable', 'התצוגה המקדימה לא זמינה'),
      current: _selecting ? selected : current,
      onTap: ready
          ? () => _selecting ? _toggleSelection(id) : widget.onSelect(number)
          : null,
    );
    final colors = Theme.of(context).colorScheme;
    if (controller.movePages != null) {
      thumbnail = LongPressDraggable<int>(
        data: id,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        maxSimultaneousDrags:
            ready &&
                controller.pageCount > 1 &&
                (!_selecting ||
                    selected && _selected.length < controller.pageCount)
            ? 1
            : 0,
        onDragStarted: () => _startDrag(id),
        onDragEnd: (_) => _finishDrag(),
        feedback: Transform.translate(
          offset: const Offset(12, 12),
          child: Material(
            elevation: 4,
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                _selecting
                    ? label(
                        '${_selected.length} selected',
                        'נבחרו ${_selected.length}',
                      )
                    : label('Page $number', 'עמוד $number'),
                style: TextStyle(color: colors.onPrimaryContainer),
              ),
            ),
          ),
        ),
        child: Opacity(
          opacity: _dragged.contains(id) ? .45 : 1,
          child: thumbnail,
        ),
      );
    }
    final slot = _drop;
    return Stack(
      key: _tileKeys.putIfAbsent(id, GlobalKey.new),
      fit: StackFit.expand,
      children: [
        thumbnail,
        if (!_selecting && controller.managePage != null)
          PositionedDirectional(
            top: 10,
            end: 10,
            child: IgnorePointer(
              ignoring: !ready,
              child: _menu(context, id, number),
            ),
          ),
        if (slot != null && slot.id == id)
          PositionedDirectional(
            start: slot.before ? 0 : null,
            end: slot.before ? null : 0,
            top: 4,
            bottom: 4,
            child: IgnorePointer(
              child: Container(
                width: 4,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = controller.canReopen && _dragSource == null;
    final count = _selected.length;
    final canSelect = controller.deletePages != null;
    final canDelete = ready && count > 0 && count < controller.pageCount;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsetsDirectional.fromSTEB(24, 12, 16, 4),
            title: Text(
              _selecting
                  ? label('$count selected', 'נבחרו $count')
                  : label('Pages', 'עמודים'),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            trailing: OverflowBar(
              children: [
                if (!_selecting && canSelect)
                  IconButton(
                    tooltip: label('Select pages', 'בחירת עמודים'),
                    icon: const Icon(Icons.checklist),
                    onPressed: ready
                        ? () => setState(() => _selecting = true)
                        : null,
                  ),
                if (_selecting)
                  OutlinedButton.icon(
                    onPressed: canDelete ? _deleteSelected : null,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(label('Delete', 'מחיקה')),
                  ),
                IconButton(
                  tooltip: _selecting
                      ? label('Cancel selection', 'ביטול בחירה')
                      : label('Close pages', 'סגירת עמודים'),
                  icon: const Icon(Icons.close),
                  onPressed: ready
                      ? (_selecting ? _endSelection : widget.onClose)
                      : null,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) => DragTarget<int>(
                onWillAcceptWithDetails: (_) => controller.canReopen,
                onMove: (details) => _trackDrag(details.offset),
                onLeave: (_) => _leaveGrid(),
                onAcceptWithDetails: (details) => _acceptDrop(details.offset),
                builder: (context, _, _) => Scrollbar(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: (bounds.maxWidth / 224).floor().clamp(
                        1,
                        6,
                      ),
                      crossAxisSpacing: _tileGap,
                      mainAxisSpacing: _tileGap,
                      mainAxisExtent: (bounds.maxHeight * .5).clamp(
                        165.0,
                        314.0,
                      ),
                    ),
                    itemCount: controller.pageCount,
                    itemBuilder: (context, index) =>
                        _tile(context, index, ready),
                  ),
                ),
              ),
            ),
          ),
          if (controller.pageError != null || controller.pageDurabilityWarning)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(
                controller.pageError?.toString() ??
                    label(
                      'Storage could not confirm the change was saved.',
                      'לא ניתן לאמת שהשינוי נשמר.',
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
    this.keepAlive = false,
    super.key,
  });

  final bool selectable;
  final Future<PagePreview> Function() load;
  final int number;
  final String name;
  final String unavailable;
  final bool current;
  final VoidCallback? onTap;
  final bool keepAlive;

  @override
  State<PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<PageTile>
    with AutomaticKeepAliveClientMixin<PageTile> {
  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void didUpdateWidget(PageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) updateKeepAlive();
  }

  late final _preview = widget.load();

  @override
  Widget build(BuildContext context) {
    super.build(context);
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
