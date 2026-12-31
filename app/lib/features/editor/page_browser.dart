import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../rendering/deferred_preview.dart';
import '../../rendering/page_thumbnail.dart';
import '../../rendering/preview_cache.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';
import 'page_drafts.dart';
import 'page_error.dart';
import 'template_dialog.dart';

/// Scoped to one editor so reopening Pages can use its first frame immediately.
class PageBrowserPreviews {
  PageBrowserPreviews(this.controller);

  final EditorController controller;
  final _cache = PreviewCache<(int, int), PagePreview>(
    24,
    (page) => page is LivePagePreview
        ? page.marks.fold(
            0,
            (bytes, mark) =>
                bytes + previewWeight(mark.sampleCount, mark.media),
          )
        : strokesWeight(page.strokes),
  );

  late final drafts = controller.loadPageDraft == null
      ? null
      : PageDrafts(controller);

  void dispose() => drafts?.dispose();

  void invalidateCurrent() {
    _cache.remove((controller.page.id, controller.paperRevision));
    drafts?.invalidate(controller.page.id);
  }

  PagePreview? peek(int id) => _cache.peek((id, controller.paperRevision));

  Future<PagePreview> load(int id) {
    final key = (id, controller.paperRevision);
    return _cache.get(key, () async {
      if (id != controller.page.id) return _loadInTurn(id);
      final page = controller.page;
      return LivePagePreview(
        width: page.size.width,
        height: page.size.height,
        paper: controller.paper,
        paperRgb: page.paperRgb,
        marks: controller.committed.value,
      );
    });
  }

  Future<void> _turn = Future.value();

  /// Decoding a dense page holds the UI thread. When drafts already fill the
  /// grid, take one page at a time so frames can run in between.
  Future<PagePreview> _loadInTurn(int id) {
    final load = controller.loadPagePreview!;
    if (drafts == null) return load(id);
    final request = _turn.then((_) => load(id));
    _turn = request.then<void>((_) {}, onError: (_) {});
    return request;
  }

  static double edge(BuildContext context) =>
      math.min(768.0, 314 * MediaQuery.devicePixelRatioOf(context));

  Future<void> prepare(BuildContext context, bool Function() active) async {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final width = math.min(1040.0, size.width - padding.horizontal - 40);
    final height = (size.height - padding.vertical - 40) * .78;
    final layout = _PageGridLayout(width: width, height: height, rtl: false);
    // The header occupies at least one standard ListTile and a divider.
    final rows = math.max(
      1,
      ((height - 57 - _PageGridLayout.padding) / layout._rowStride).ceil(),
    );
    final count = math.min(controller.pageCount, rows * layout.columns);
    final pixels = edge(context);
    final revision = controller.paperRevision;
    for (var index = 0; index < count; index++) {
      if (!active() || controller.paperRevision != revision) return;
      final id = controller.pageIdAt(index);
      try {
        final page = await load(id);
        if (!active() || controller.paperRevision != revision) return;
        await PageThumbnail.sheet(page, pixels).warm();
      } on Exception {
        // The tile retries and displays the normal unavailable state on failure.
      }
    }
  }
}

class PageBrowser extends StatefulWidget {
  const PageBrowser({
    required this.controller,
    this.previews,
    required this.label,
    required this.onSelect,
    required this.onClose,
    super.key,
  });

  final EditorController controller;
  final PageBrowserPreviews? previews;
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
  late final _previews = widget.previews ?? PageBrowserPreviews(controller);

  @override
  void initState() {
    super.initState();
    if (widget.previews == null) {
      controller.artworkEdits.addListener(_previews.invalidateCurrent);
    }
    _previews.drafts?.start(() => mounted);
  }

  List<int> _dragged = const [];
  List<int> _original = const [];
  int? _dragSource;
  int? _destination;
  bool _savingMove = false;
  Offset _dragAnchor = Offset.zero;
  Offset? _dragPosition;
  EdgeDraggingAutoScroller? _autoScroller;
  late _PageGridLayout _layout;

  List<int> get _pageOrder =>
      List.generate(controller.pageCount, controller.pageIdAt);

  List<int> get _displayOrder {
    final destination = _destination;
    if (_original.isEmpty) return _pageOrder;
    if (destination == null) return _original;
    return _original.where((id) => !_dragged.contains(id)).toList()
      ..insertAll(destination, _dragged);
  }

  (int, int, Object?, PagePaper?) _previewKey(int id) => (
    id,
    controller.paperRevision,
    id == controller.page.id ? controller.committed.value : null,
    id == controller.page.id ? controller.paper : null,
  );

  Future<PagePreview> _loadPreview(int id) => _previews.load(id);

  @override
  void didUpdateWidget(PageBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The controller rebuilds the grid after a page changes.
    _previews.drafts?.refresh();
  }

  @override
  void dispose() {
    _previews.drafts?.stop();
    if (widget.previews == null) {
      controller.artworkEdits.removeListener(_previews.invalidateCurrent);
      _previews.dispose();
    }
    _autoScroller?.stopAutoScroll();
    super.dispose();
  }

  void _startDrag(BuildContext tileContext, int id) {
    final scrollable = Scrollable.of(tileContext);
    _autoScroller = EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: 12,
      onScrollViewScrolled: () {
        final position = _dragPosition;
        if (mounted && position != null) _trackDrag(position);
      },
    );
    setState(() {
      _original = _pageOrder;
      _dragSource = id;
      _dragged = _selecting
          ? _original.where(_selected.contains).toList()
          : [id];
    });
  }

  int _destinationAt(Offset position) {
    final scrollable = _autoScroller!.scrollable;
    final viewport = scrollable.context.findRenderObject()! as RenderBox;
    final local = viewport.globalToLocal(position);
    final boundary = _layout.boundaryAt(
      local + Offset(0, scrollable.position.pixels),
    );
    return _displayOrder
        .take(boundary)
        .where((id) => !_dragged.contains(id))
        .length;
  }

  void _trackDrag(Offset position) {
    if (_dragSource == null) return;
    _dragPosition = position;
    final destination = _destinationAt(position);
    if (destination != _destination) setState(() => _destination = destination);
    _autoScroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(center: position, width: 1, height: 72),
    );
  }

  void _leaveGrid() {
    _dragPosition = null;
    _autoScroller?.stopAutoScroll();
    if (!_savingMove && _destination != null) {
      setState(() => _destination = null);
    }
  }

  void _resetPreview() {
    _original = const [];
    _dragged = const [];
    _destination = null;
  }

  void _finishDrag() {
    _dragPosition = null;
    _autoScroller?.stopAutoScroll();
    _autoScroller = null;
    setState(() {
      _dragSource = null;
      if (!_savingMove) _resetPreview();
    });
  }

  Future<void> _acceptDrop(Offset position) async {
    if (_dragSource == null || _destination == null) return;
    final destination = _destinationAt(position);
    final unchanged = Iterable<int>.generate(_dragged.length)
        .every((index) => _original[destination + index] == _dragged[index]);
    if (unchanged) return;
    _destination = destination;
    _savingMove = true;
    final changed = await controller.changeSelectedPages(
      _dragged,
      destination: destination,
    );
    if (!mounted) return;
    setState(() {
      _savingMove = false;
      _resetPreview();
      if (changed) {
        _selecting = false;
        _selected.clear();
      }
    });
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
      await showAppDialog<bool>(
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
    return showAppDialog<int>(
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
                trailing: destination == index
                    ? const Icon(AppIcons.check)
                    : null,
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
      template = await showAppDialog<PagePaper>(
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
      child: AppMenuButton<PageAction>(
        tooltip: label('Page $number options', 'אפשרויות עמוד $number'),
        enabled: controller.canReopen,
        icon: const Icon(AppIcons.ellipsisVertical),
        position: PopupMenuPosition.under,
        onSelected: (action) => _action(id, number, action),
        maxWidth: compactMenuWidth,
        itemBuilder: (_) => [
          menuAction(
            PageAction.add,
            label('Add page', 'הוספת עמוד'),
            MenuGlyph.addPage,
          ),
          menuAction(
            PageAction.duplicate,
            label('Duplicate', 'שכפול'),
            MenuGlyph.duplicate,
          ),
          menuAction(
            PageAction.move,
            label('Move page', 'העברת עמוד'),
            MenuGlyph.movePage,
            opensPicker: true,
            enabled: controller.pageCount > 1,
          ),
          menuAction(
            PageAction.setTemplate,
            label('Set template', 'הגדרת תבנית'),
            MenuGlyph.template,
            opensPicker: true,
          ),
          actionDivider,
          menuAction(
            PageAction.clear,
            label('Clear page', 'ניקוי עמוד'),
            MenuGlyph.clear,
            destructive: true,
          ),
          menuAction(
            PageAction.delete,
            label('Delete', 'מחיקה'),
            MenuGlyph.delete,
            destructive: true,
            enabled: controller.pageCount > 1,
          ),
        ],
      ),
    );
  }

  Widget _dragFeedback(int id, Map<int, int> numbers, Size size) {
    final ids = [id, ..._dragged.where((other) => other != id).take(2)];
    final colors = Theme.of(context).colorScheme;
    return Transform.translate(
      key: const ValueKey('page-drag-feedback'),
      offset: -_dragAnchor,
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              for (var layer = ids.length - 1; layer >= 0; layer--)
                Transform.translate(
                  offset: Offset(layer * 8.0, layer * 6.0),
                  child: PageTile(
                    selectable: _selecting,
                    load: () => _loadPreview(ids[layer]),
                    drafts: _previews.drafts,
                    pageId: ids[layer],
                    number: numbers[ids[layer]]!,
                    name: '',
                    unavailable: label(
                      'Preview unavailable',
                      'התצוגה המקדימה לא זמינה',
                    ),
                    current: _selecting || id == controller.page.id,
                    onTap: null,
                  ),
                ),
              if (_dragged.length > 1)
                PositionedDirectional(
                  top: 8,
                  end: 8,
                  child: Badge(
                    backgroundColor: colors.primary,
                    textColor: colors.onPrimary,
                    label: Text('${_dragged.length}'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    int id,
    Map<int, int> numbers,
    bool ready,
  ) {
    final number = numbers[id]!;
    final current = controller.page.id == id;
    final selected = _selected.contains(id);
    Widget thumbnail = PageTile(
      key: ValueKey(_previewKey(id)),
      selectable: _selecting,
      keepAlive: _dragSource == id,
      load: () => _loadPreview(id),
      drafts: _previews.drafts,
      pageId: id,
      initial: _previews.peek(id),
      rasterEdge: PageBrowserPreviews.edge(context),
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
    if (controller.movePages != null) {
      final size = _layout.tileSize;
      thumbnail = LongPressDraggable<int>(
        data: id,
        dragAnchorStrategy: (draggable, context, position) {
          _dragAnchor = childDragAnchorStrategy(draggable, context, position);
          return Offset.zero;
        },
        maxSimultaneousDrags:
            ready &&
                controller.pageCount > 1 &&
                (!_selecting ||
                    selected && _selected.length < controller.pageCount)
            ? 1
            : 0,
        onDragStarted: () => _startDrag(context, id),
        onDragEnd: (_) => _finishDrag(),
        feedback: Builder(builder: (_) => _dragFeedback(id, numbers, size)),
        child: Opacity(
          opacity: _dragSource != null && _dragged.contains(id) ? .22 : 1,
          child: thumbnail,
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        thumbnail,
        if (!_selecting && controller.managePage != null && _dragSource == null)
          PositionedDirectional(
            top: 10,
            end: 10,
            child: _menu(context, id, number),
          ),
      ],
    );
  }

  Widget _grid(BoxConstraints bounds, bool ready) {
    final layout = _layout = _PageGridLayout(
      width: bounds.maxWidth,
      height: bounds.maxHeight,
      rtl: Directionality.of(context) == TextDirection.rtl,
    );
    final order = _displayOrder;
    final sourceOrder = _original.isEmpty ? order : _original;
    final numbers = {
      for (final (index, id) in sourceOrder.indexed) id: index + 1,
    };
    final indices = {for (final (index, id) in order.indexed) id: index};
    return DragTarget<int>(
      onWillAcceptWithDetails: (_) => controller.canReopen,
      onMove: (details) => _trackDrag(details.offset),
      onLeave: (_) => _leaveGrid(),
      onAcceptWithDetails: (details) => _acceptDrop(details.offset),
      builder: (context, _, _) => NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          _previews.drafts?.moveTo(
            layout.boundaryAt(
              Offset(0, metrics.extentBefore + metrics.viewportDimension / 2),
            ),
          );
          return false;
        },
        child: Scrollbar(
          child: GridView.builder(
            padding: const EdgeInsets.all(_PageGridLayout.padding),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: layout.columns,
              crossAxisSpacing: _PageGridLayout.gap,
              mainAxisSpacing: _PageGridLayout.gap,
              mainAxisExtent: layout.tileSize.height,
            ),
            itemCount: order.length,
            findChildIndexCallback: (key) =>
                indices[(key as ValueKey<int>).value],
            itemBuilder: (context, index) {
              final id = order[index];
              return _MovingPageTile(
                key: ValueKey(id),
                position: layout.positionAt(index),
                size: layout.tileSize,
                child: _tile(context, id, numbers, ready),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = controller.canReopen && _dragSource == null && !_savingMove;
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
              style: theme.textTheme.headlineSmall,
            ),
            trailing: OverflowBar(
              children: [
                if (!_selecting && canSelect)
                  IconButton(
                    tooltip: label('Select pages', 'בחירת עמודים'),
                    icon: const Icon(AppIcons.listChecks),
                    onPressed: ready
                        ? () => setState(() => _selecting = true)
                        : null,
                  ),
                if (_selecting)
                  OutlinedButton.icon(
                    onPressed: canDelete ? _deleteSelected : null,
                    icon: const Icon(AppIcons.trash),
                    label: Text(label('Delete', 'מחיקה')),
                  ),
                IconButton(
                  tooltip: _selecting
                      ? label('Cancel selection', 'ביטול בחירה')
                      : label('Close pages', 'סגירת עמודים'),
                  icon: const Icon(AppIcons.x),
                  onPressed: ready
                      ? (_selecting ? _endSelection : widget.onClose)
                      : null,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(builder: (_, bounds) => _grid(bounds, ready)),
          ),
          if (controller.pageError != null || controller.pageDurabilityWarning)
            ListTile(
              leading: const Icon(AppIcons.info),
              title: Text(switch (controller.pageError) {
                final error? => pageErrorText(error, label),
                null => label(
                  'Storage could not confirm the change was saved.',
                  'לא ניתן לאמת שהשינוי נשמר.',
                ),
              }),
            ),
        ],
      ),
    );
  }
}

class _PageGridLayout {
  _PageGridLayout({
    required this.width,
    required double height,
    required this.rtl,
  }) : columns = (width / 224).floor().clamp(1, 6),
       tileHeight = (height * .5).clamp(165.0, 314.0);

  static const padding = 16.0;
  static const gap = 12.0;

  final double width;
  final bool rtl;
  final int columns;
  final double tileHeight;

  double get _tileWidth =>
      (width - padding * 2 - gap * (columns - 1)) / columns;
  double get _columnStride => _tileWidth + gap;
  double get _rowStride => tileHeight + gap;
  Size get tileSize => Size(_tileWidth, tileHeight);

  Offset positionAt(int index) {
    final column = index % columns;
    return Offset(
      (rtl ? columns - 1 - column : column) * _columnStride,
      (index ~/ columns) * _rowStride,
    );
  }

  int boundaryAt(Offset position) {
    final x = (rtl ? width - position.dx : position.dx) - padding;
    final column = ((x + gap / 2) / _columnStride).floor().clamp(
      0,
      columns - 1,
    );
    final row = ((position.dy - padding + gap / 2) / _rowStride).floor();
    if (row < 0) return 0;
    final after = x - column * _columnStride >= _tileWidth / 2;
    return row * columns + column + (after ? 1 : 0);
  }
}

class _MovingPageTile extends StatefulWidget {
  const _MovingPageTile({
    required super.key,
    required this.position,
    required this.size,
    required this.child,
  });

  final Offset position;
  final Size size;
  final Widget child;

  @override
  State<_MovingPageTile> createState() => _MovingPageTileState();
}

class _MovingPageTileState extends State<_MovingPageTile>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  Offset _from = Offset.zero;

  Offset get _shift =>
      _from * (1 - Curves.easeOutCubic.transform(_animation.value));

  @override
  void didUpdateWidget(_MovingPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.size != widget.size ||
        MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
      return;
    }
    final delta = oldWidget.position - widget.position;
    if (delta == Offset.zero) return;
    // The sliver has moved the child to its new slot. Keep its painted
    // position continuous, including when another move interrupts the animation.
    _from = _shift + delta;
    _animation.forward(from: 0);
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _animation,
    child: widget.child,
    builder: (_, child) => Transform.translate(offset: _shift, child: child),
  );
}

class PageTile extends StatefulWidget {
  const PageTile({
    this.selectable = false,
    this.initial,
    this.rasterEdge,
    required this.load,
    this.drafts,
    this.pageId,
    required this.number,
    required this.name,
    required this.unavailable,
    required this.current,
    required this.onTap,
    this.keepAlive = false,
    super.key,
  });

  final PagePreview? initial;
  final double? rasterEdge;
  final bool selectable;
  final Future<PagePreview> Function() load;

  /// Pictures to show while scrolling and until the full thumbnail is ready.
  final PageDrafts? drafts;
  final int? pageId;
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

  /// The full thumbnail covers the draft once it is ready.
  Widget _sheet(ColorScheme colors, AsyncSnapshot<PagePreview>? snapshot) {
    final drafts = widget.drafts;
    if (drafts == null) return _frame(colors, snapshot, null);
    return ListenableBuilder(
      listenable: drafts,
      builder: (_, _) => _frame(colors, snapshot, drafts[widget.pageId!]),
    );
  }

  Widget _frame(
    ColorScheme colors,
    AsyncSnapshot<PagePreview>? snapshot,
    ui.Image? draft,
  ) {
    final page = snapshot?.data;
    final failed = snapshot?.hasError ?? false;
    final outline = widget.current ? colors.primary : colors.outlineVariant;
    return AspectRatio(
      aspectRatio: page != null
          ? page.width / page.height
          : draft != null
          ? draft.width / draft.height
          : .75,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (draft != null && !failed)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: PageDraftImage(image: draft),
            ),
          if (page != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: PageThumbnail.sheet(page, widget.rasterEdge),
            )
          else if (failed)
            Center(child: Text(widget.unavailable, textAlign: TextAlign.center))
          else if (snapshot != null && draft == null)
            const Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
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
                child: Icon(AppIcons.circleCheck, color: colors.primary),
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
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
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
                child: DeferredPreview(
                  placeholder: widget.drafts == null
                      ? null
                      : (_) => _sheet(colors, null),
                  builder: (_) => FutureBuilder<PagePreview>(
                    future: _preview,
                    initialData: widget.initial,
                    builder: (_, snapshot) => _sheet(colors, snapshot),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              ExcludeSemantics(
                child: Text(
                  '${widget.number}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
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
