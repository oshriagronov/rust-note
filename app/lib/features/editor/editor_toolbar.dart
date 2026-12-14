import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../platform/photo_picker.dart';
import 'editor_controller.dart';
import 'stroke_capture.dart';
import 'template_dialog.dart';

typedef EditorLabel = String Function(String english, String hebrew);

// Keep the normal tint during short input and edit locks. The buttons still
// disable their callbacks and accessibility actions until the edit completes.
ButtonStyle? _stableIconStyle(
  BuildContext context,
  EditorController controller,
) {
  if (controller.reopening || controller.saveError != null) return null;
  final color = Theme.of(context).colorScheme.onSurfaceVariant;
  return IconButton.styleFrom(
    foregroundColor: color,
    disabledForegroundColor: color,
  );
}

class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    required this.controller,
    required this.label,
    required this.showLibrary,
    required this.showPresets,
    required this.onToolTap,
    required this.onPhotoSelected,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final bool showLibrary;
  final bool showPresets;
  final ValueChanged<WritingTool> onToolTap;
  final ValueChanged<PhotoSource>? onPhotoSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final stable = _stableIconStyle(context, controller);
    final back = showLibrary
        ? EditorPalette(
            child: IconButton(
              style: stable,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: controller.canReopen
                  ? () => Navigator.maybePop(context)
                  : null,
              icon: const BackButtonIcon(),
            ),
          )
        : const SizedBox.shrink();
    final tools = EditorPalette(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (tool, name) in [
            (WritingTool.pen, label('Pen', 'עט')),
            (WritingTool.fountain, label('Fountain pen', 'עט נובע')),
            (WritingTool.pencil, label('Pencil', 'עיפרון')),
            (WritingTool.highlighter, label('Highlighter', 'מרקר')),
            (WritingTool.eraser, label('Eraser', 'מחק')),
            (WritingTool.laser, label('Laser pointer', 'מצביע לייזר')),
            (WritingTool.lasso, label('Lasso', 'לאסו')),
            if (controller.commitText != null)
              (WritingTool.text, label('Text', 'טקסט')),
          ]) ...[
            IconButton(
              tooltip: name,
              isSelected: controller.tool == tool,
              onPressed:
                  (tool == WritingTool.eraser && controller.erase == null) ||
                      (tool == WritingTool.lasso && !controller.canLasso)
                  ? null
                  : () => onToolTap(tool),
              icon: CustomPaint(
                size: const Size(24, 34),
                painter: _ToolPainter(
                  tool,
                  colors.onSurfaceVariant,
                  controller.tool != tool
                      ? null
                      : switch (tool) {
                          WritingTool.eraser => const Color(0xffa9b5c5),
                          WritingTool.lasso => colors.onSurfaceVariant,
                          WritingTool.text => Color(
                            0xff000000 | controller.penColor,
                          ),
                          _ => Color(0xff000000 | controller.color),
                        },
                ),
              ),
            ),
          ],
          if (controller.commitImage != null)
            PopupMenuButton<PhotoSource>(
              popUpAnimationStyle: _popupMotion(context),
              style: onPhotoSelected != null && controller.pageReady
                  ? stable
                  : null,
              tooltip: label('Add photo', 'הוספת תמונה'),
              icon: const Icon(Icons.add_circle_outline),
              position: PopupMenuPosition.under,
              offset: const Offset(0, 10),
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xff20252b)
                  : Theme.of(context).colorScheme.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: Theme.of(context).colorScheme.outline),
              ),
              enabled:
                  onPhotoSelected != null &&
                  controller.canReopen &&
                  controller.pageReady,
              onSelected: onPhotoSelected,
              itemBuilder: (_) => [
                for (final (source, title, icon) in [
                  (
                    PhotoSource.files,
                    label('From your files', 'מהקבצים שלך'),
                    Icons.insert_drive_file_outlined,
                  ),
                  (
                    PhotoSource.gallery,
                    label('From your photos', 'מהתמונות שלך'),
                    Icons.photo_outlined,
                  ),
                  (
                    PhotoSource.camera,
                    label('Take a photo', 'צילום תמונה'),
                    Icons.photo_camera_outlined,
                  ),
                ])
                  PopupMenuItem(
                    value: source,
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Row(
                      children: [
                        Icon(icon),
                        const SizedBox(width: 12),
                        Flexible(child: Text(title)),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        // Reserve space on both sides of the centered ten-tool palette.
        final compact = bounds.maxWidth < (showLibrary ? 604 : 484);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  if (compact) const SizedBox(height: 52) else tools,
                  PositionedDirectional(start: 0, top: 0, child: back),
                ],
              ),
            ),
            if (compact) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: tools,
              ),
            ],
            AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              switchInCurve: Curves.easeOutCubic,
              layoutBuilder: (current, outgoing) => Stack(
                alignment: Alignment.topCenter,
                children: [
                  for (final old in outgoing)
                    ExcludeSemantics(child: IgnorePointer(child: old)),
                  ?current,
                ],
              ),
              transitionBuilder: _presetTransition,
              child: showPresets && controller.tool.hasPresets
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _Presets(controller: controller, label: label),
                    )
                  : null,
            ),
          ],
        );
      },
    );
  }
}

Widget _presetTransition(Widget child, Animation<double> animation) =>
    FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -.08),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );

AnimationStyle _popupMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 180),
        reverseDuration: Duration(milliseconds: 120),
      );

class EditorActions extends StatelessWidget {
  const EditorActions({
    required this.controller,
    required this.label,
    required this.showPages,
    required this.onFitCanvas,
    required this.onTogglePages,
    required this.exporting,
    required this.onExport,
    required this.inserting,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final bool showPages;
  final VoidCallback onFitCanvas;
  final VoidCallback onTogglePages;
  final bool exporting;
  final bool inserting;
  final ValueChanged<Rect> onExport;

  @override
  Widget build(BuildContext context) {
    final stable = exporting || inserting
        ? null
        : _stableIconStyle(context, controller);
    final pageStyle = controller.pageReady ? stable : null;
    return EditorPalette(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (controller.infiniteCanvas)
            IconButton(
              style: stable,
              tooltip: label('Fit drawing', 'התאמת הציור למסך'),
              onPressed: !exporting && !inserting && controller.canReopen
                  ? onFitCanvas
                  : null,
              icon: const Icon(Icons.fit_screen_outlined),
            )
          else if (controller.loadPagePreview != null)
            IconButton(
              style: stable,
              tooltip: label('Pages', 'עמודים'),
              isSelected: showPages,
              onPressed:
                  !exporting &&
                      !inserting &&
                      (showPages || controller.canReopen)
                  ? onTogglePages
                  : null,
              icon: const Icon(Icons.content_copy_outlined),
              selectedIcon: const Icon(Icons.content_copy),
            ),
          if (!controller.infiniteCanvas && controller.addPage != null)
            IconButton(
              style: stable,
              tooltip: label('Add page', 'הוספת עמוד'),
              onPressed: !exporting && !inserting && controller.canReopen
                  ? controller.createPage
                  : null,
              icon: const Icon(Icons.note_add_outlined),
            ),
          IconButton(
            style: controller.canUndo && controller.stepHistory != null
                ? pageStyle
                : null,
            tooltip: label('Undo', 'ביטול'),
            onPressed:
                !exporting &&
                    !inserting &&
                    controller.canReopen &&
                    controller.pageReady &&
                    controller.canUndo &&
                    controller.stepHistory != null
                ? () => controller.editHistory(PageEdit.undo)
                : null,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            style: controller.canRedo && controller.stepHistory != null
                ? pageStyle
                : null,
            tooltip: label('Redo', 'ביצוע חוזר'),
            onPressed:
                !exporting &&
                    !inserting &&
                    controller.canReopen &&
                    controller.pageReady &&
                    controller.canRedo &&
                    controller.stepHistory != null
                ? () => controller.editHistory(PageEdit.redo)
                : null,
            icon: const Icon(Icons.redo_rounded),
          ),
          if (controller.exportPdf != null)
            Builder(
              builder: (context) => IconButton(
                style: pageStyle,
                tooltip: label('Share', 'שיתוף'),
                icon: exporting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.share_outlined),
                onPressed:
                    !exporting &&
                        !inserting &&
                        controller.canReopen &&
                        controller.pageReady
                    ? () {
                        final box = context.findRenderObject()! as RenderBox;
                        onExport(box.localToGlobal(Offset.zero) & box.size);
                      }
                    : null,
              ),
            ),
          IconButton(
            style: controller.setPaper != null ? pageStyle : null,
            tooltip: label('Paper template', 'תבנית נייר'),
            icon: const Icon(Icons.description_outlined),
            onPressed:
                !exporting &&
                    !inserting &&
                    controller.canReopen &&
                    controller.pageReady &&
                    controller.setPaper != null
                ? () async {
                    final paper = await showDialog<PagePaper>(
                      context: context,
                      builder: (_) => TemplateDialog(
                        current: controller.paper,
                        canvas: controller.infiniteCanvas,
                        label: label,
                      ),
                    );
                    if (context.mounted && paper != null) {
                      await controller.changePaper(paper);
                    }
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class EditorPalette extends StatelessWidget {
  const EditorPalette({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      elevation: 4,
      shadowColor: colors.shadow.withValues(alpha: .32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .5)),
      ),
      child: Padding(padding: const EdgeInsets.all(2), child: child),
    );
  }
}

class _Presets extends StatelessWidget {
  const _Presets({required this.controller, required this.label});

  final EditorController controller;
  final EditorLabel label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final laser = controller.tool == WritingTool.laser;
    final highlighter = controller.tool == WritingTool.highlighter;
    final eraser = controller.tool == WritingTool.eraser;
    if (controller.tool == WritingTool.lasso) {
      return EditorPalette(
        child: Wrap(
          children: [
            for (final box in [false, true])
              ChoiceChip(
                selected: controller.boxSelection == box,
                avatar: Icon(box ? Icons.crop_square : Icons.gesture),
                label: Text(
                  box
                      ? label('Box selection', 'בחירה מלבנית')
                      : label('Freehand', 'בחירה חופשית'),
                ),
                onSelected: (_) => controller.selectBox(box),
              ),
          ],
        ),
      );
    }
    final widths = controller.widths;
    final names = [
      label('Fine width', 'דק'),
      label('Medium width', 'בינוני'),
      label('Wide width', 'רחב'),
    ];
    final baseColors = <(int, String)>[
      if (laser) ...[
        (WritingTool.laser.rgb, label('Red', 'אדום')),
        (0x2089df, label('Blue', 'כחול')),
        (0x439f49, label('Green', 'ירוק')),
        (0xffd635, label('Yellow', 'צהוב')),
      ] else ...[
        if (highlighter)
          (0xf1be49, label('Yellow', 'צהוב'))
        else
          (0x292842, label('Ink black', 'שחור')),
        (0x3364c2, label('Blue ink', 'כחול')),
        (0xc04968, label('Pink ink', 'ורוד')),
      ],
    ];
    final otherColors = [
      if (!laser) (0x298262, label('Green ink', 'ירוק')),
      (0xa15bc5, label('Purple ink', 'סגול')),
      (0xde693d, label('Orange ink', 'כתום')),
      (0x007e91, label('Teal ink', 'טורקיז')),
      (0x956447, label('Brown ink', 'חום')),
      if (!laser) (0xf1be49, label('Yellow', 'צהוב')),
    ];
    final labels = {
      for (final (rgb, name) in [...baseColors, ...otherColors]) rgb: name,
    };
    final swatches = controller.swatches;
    return EditorPalette(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!eraser) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final rgb in swatches)
                      Builder(
                        builder: (ctx) =>
                            _swatch(ctx, rgb, labels[rgb] ?? _hex(rgb)),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: label('More colors', 'צבעים נוספים'),
              icon: const Icon(Icons.add_circle_outline),
              onPressed: swatches.length >= 64
                  ? null
                  : () => _pickColor(context, labels),
            ),
            const _PresetDivider(),
          ],
          for (final (index, width) in widths.indexed)
            IconButton(
              tooltip: names[index],
              isSelected: controller.widthSlot == index,
              style: IconButton.styleFrom(
                backgroundColor: controller.widthSlot == index
                    ? colors.primaryContainer
                    : null,
              ),
              onPressed: () => controller.selectSlot(index),
              onLongPress: () => _editWidth(context, index, names[index]),
              icon: Icon(
                Icons.circle,
                size: (width * (eraser || highlighter ? 0.7 : 3))
                    .clamp(4, 24)
                    .toDouble(),
              ),
            ),
          IconButton(
            tooltip: label('Adjust width', 'שינוי עובי'),
            icon: const Icon(Icons.tune),
            onPressed: () => _editWidth(
              context,
              controller.widthSlot,
              names[controller.widthSlot],
            ),
          ),
          const _PresetDivider(),
          if (laser)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final tail in [true, false])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      avatar: tail
                          ? const Icon(Icons.gesture, size: 18)
                          : const Icon(Icons.circle, size: 14),
                      label: Text(
                        tail
                            ? label('Tail', 'שובל')
                            : label('No Tail', 'ללא שובל'),
                      ),
                      selected: controller.laserTail == tail,
                      side: controller.laserTail == tail
                          ? BorderSide(color: colors.primary, width: 2)
                          : BorderSide.none,
                      onSelected: (_) => controller.selectLaserTail(tail),
                    ),
                  ),
              ],
            )
          else if (eraser)
            for (final (partial, title, icon) in [
              (
                false,
                label('Whole stroke', 'קו שלם'),
                Icons.layers_clear_outlined,
              ),
              (
                true,
                label('Partial erase', 'מחיקה חלקית'),
                Icons.content_cut_rounded,
              ),
            ])
              IconButton(
                tooltip: title,
                isSelected: controller.partialEraser == partial,
                style: IconButton.styleFrom(
                  backgroundColor: controller.partialEraser == partial
                      ? colors.primaryContainer
                      : null,
                ),
                icon: Icon(icon),
                onPressed: () => controller.selectEraserMode(partial: partial),
              )
          else
            _LinePicker(controller: controller, label: label),
        ],
      ),
    );
  }

  String _hex(int rgb) =>
      '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  Future<void> _editWidth(BuildContext context, int index, String name) async {
    var value = (controller.widths[index] * 10).round();
    final size = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: label('Decrease width', 'הקטנת עובי'),
                    onPressed: value <= 3 ? null : () => update(() => value--),
                    icon: const Icon(Icons.remove),
                  ),
                  Text((value / 10).toStringAsFixed(1)),
                  IconButton(
                    tooltip: label('Increase width', 'הגדלת עובי'),
                    onPressed: value >= 1280
                        ? null
                        : () => update(() => value++),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              Slider(
                min: 3,
                max: 1280,
                value: value.toDouble(),
                onChanged: (v) => update(() => value = v.round()),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(label('Cancel', 'ביטול')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, value / 10),
              child: Text(label('Save', 'שמירה')),
            ),
          ],
        ),
      ),
    );
    if (context.mounted && size != null) controller.customizeWidth(index, size);
  }

  Future<void> _pickColor(BuildContext context, Map<int, String> labels) async {
    var rgb = controller.color;
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(label('Add color', 'הוספת צבע')),
          scrollable: true,
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: Color(0xff000000 | rgb),
                  ),
                  title: Text(_hex(rgb), textDirection: TextDirection.ltr),
                ),
                Wrap(
                  children: [
                    for (final entry in labels.entries)
                      IconButton(
                        tooltip: entry.value,
                        onPressed: () => update(() => rgb = entry.key),
                        icon: Icon(
                          Icons.circle,
                          color: Color(0xff000000 | entry.key),
                        ),
                      ),
                  ],
                ),
                for (final (shift, name) in [
                  (16, label('Red', 'אדום')),
                  (8, label('Green', 'ירוק')),
                  (0, label('Blue', 'כחול')),
                ])
                  Row(
                    children: [
                      Text(name),
                      Expanded(
                        child: Slider(
                          min: 0,
                          max: 255,
                          divisions: 255,
                          value: ((rgb >> shift) & 255).toDouble(),
                          label: ((rgb >> shift) & 255).toString(),
                          onChanged: (v) => update(
                            () => rgb =
                                (rgb & ~(255 << shift)) | (v.round() << shift),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(label('Cancel', 'ביטול')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, rgb),
              child: Text(label('Add', 'הוספה')),
            ),
          ],
        ),
      ),
    );
    if (context.mounted && picked != null) controller.addColor(picked);
  }

  Future<void> _deleteMenu(BuildContext context, int rgb) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = box.localToGlobal(
      Offset(0, box.size.height + 10),
      ancestor: overlay,
    );
    final theme = Theme.of(context);
    final remove = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        point & Size(box.size.width, 0),
        Offset.zero & overlay.size,
      ),
      popUpAnimationStyle: _popupMotion(context),
      color: theme.brightness == Brightness.dark
          ? const Color(0xff20252b)
          : theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      items: [
        PopupMenuItem(
          value: true,
          child: Row(
            children: [
              const Icon(Icons.delete_outline),
              const SizedBox(width: 12),
              Text(label('Delete color', 'מחיקת צבע')),
            ],
          ),
        ),
      ],
    );
    if (context.mounted && remove == true) controller.removeColor(rgb);
  }

  Widget _swatch(BuildContext context, int rgb, String name) {
    final selected = controller.color == rgb;
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: name,
      onLongPress: controller.swatches.length > 1
          ? () => _deleteMenu(context, rgb)
          : null,
      isSelected: selected,
      onPressed: () => controller.selectColor(rgb),
      icon: Container(
        width: 26,
        height: 26,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? colors.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xff000000 | rgb),
          ),
        ),
      ),
    );
  }
}

class _PresetDivider extends StatelessWidget {
  const _PresetDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: Theme.of(context).colorScheme.outlineVariant,
  );
}

class _LinePicker extends StatelessWidget {
  const _LinePicker({required this.controller, required this.label});
  final EditorController controller;
  final EditorLabel label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final styles = [
      (StrokeLine.variable, label('Variable', 'משתנה')),
      (StrokeLine.fixed, label('Fixed', 'קבוע')),
      (StrokeLine.dashed, label('Dashed', 'מקווקו')),
      (StrokeLine.dotted, label('Dotted', 'מנוקד')),
    ];
    return MenuAnchor(
      alignmentOffset: const Offset(0, 5),
      builder: (context, menu, _) => Tooltip(
        message: label('Line style', 'סגנון קו'),
        child: TextButton(
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          style: TextButton.styleFrom(
            backgroundColor: colors.surfaceContainerHigh,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LineSample(line: controller.line),
              const Icon(Icons.expand_more, size: 18),
            ],
          ),
        ),
      ),
      menuChildren: [
        for (final (row, tiles) in styles.indexed.where(
          (entry) => entry.$1.isEven,
        ))
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (line, name) in [tiles, styles[row + 1]])
                SizedBox(
                  width: 116,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: MenuItemButton(
                      onPressed: () => controller.selectLine(line),
                      style: TextButton.styleFrom(
                        backgroundColor: controller.line == line
                            ? colors.primaryContainer
                            : colors.surfaceContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      child: SizedBox(
                        width: 94,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _LineSample(line: line),
                            Text(name),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _LineSample extends StatelessWidget {
  const _LineSample({required this.line});
  final StrokeLine line;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(38, 25),
    painter: _LineSamplePainter(line, Theme.of(context).colorScheme.onSurface),
  );
}

class _LineSamplePainter extends CustomPainter {
  _LineSamplePainter(this.line, this.color);
  final StrokeLine line;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final wave = Path()
      ..moveTo(3, 17)
      ..cubicTo(14, 1, 23, 25, 35, 10);
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke;
    final curve = wave.computeMetrics().single;
    switch (line) {
      case StrokeLine.fixed:
        canvas.drawPath(wave, paint);
      case StrokeLine.variable:
        for (var x = 0.0; x < curve.length; x += 1) {
          final fraction = x / curve.length;
          paint.strokeWidth = 1.0 + 3.6 * fraction * (1 - fraction) * 3;
          canvas.drawPath(curve.extractPath(x, x + 1.1), paint);
        }
      case StrokeLine.dashed:
      case StrokeLine.dotted:
        final dotted = line == StrokeLine.dotted;
        for (var x = 0.0; x < curve.length; x += dotted ? 4.5 : 9) {
          if (dotted) {
            canvas.drawCircle(
              curve.getTangentForOffset(x)!.position,
              1.2,
              Paint()..color = color,
            );
          } else {
            canvas.drawPath(curve.extractPath(x, x + 4.5), paint);
          }
        }
    }
  }

  @override
  bool shouldRepaint(_LineSamplePainter oldDelegate) =>
      oldDelegate.line != line || oldDelegate.color != color;
}

// The outlined tools share a 48-unit drawing grid.
class _ToolPainter extends CustomPainter {
  _ToolPainter(this.tool, this.color, this.fillColor);

  final WritingTool tool;
  final Color color;
  final Color? fillColor;

  // In the 48-unit icon grid, x - y runs from the tip to the cap.
  // Clip the color bands and beveled edge to the original silhouette.
  void _shade(Canvas canvas, Path shape, Paint line) {
    if (fillColor == null) return;
    final ink = tool == WritingTool.eraser
        ? const Color(0xfff28eac)
        : fillColor!;
    Color tint(double amount) => Color.lerp(ink, Colors.white, amount)!;
    final edge = Color.lerp(ink, Colors.black, .55)!;
    line.color = color.computeLuminance() > .5
        ? Color.lerp(edge, color, .72)!
        : edge;
    canvas.save();
    canvas.clipPath(shape);
    void band(double from, double to, Color shade) {
      canvas.drawPath(
        Path()
          ..moveTo(from, 0)
          ..lineTo(to, 0)
          ..lineTo(to + 48, 48)
          ..lineTo(from + 48, 48)
          ..close(),
        Paint()..color = shade,
      );
    }

    canvas.drawColor(ink, BlendMode.srcOver);
    switch (tool) {
      case WritingTool.pen:
        band(-30, 12, tint(.73));
        band(28, 48, tint(.82));
      case WritingTool.fountain:
        band(-48, -9, tint(.82));
        band(19, 48, tint(.84));
      case WritingTool.pencil:
        band(-33, -23, tint(.82));
        band(19, 48, tint(.84));
      case WritingTool.highlighter:
        band(-30, -13, tint(.78));
        band(15, 48, tint(.76));
      case WritingTool.eraser:
        band(-14, 48, tint(.78));
      default:
        break;
    }
    canvas.drawPath(
      Path()
        ..moveTo(0, 55)
        ..lineTo(55, 0)
        ..lineTo(55, 55)
        ..close(),
      Paint()..color = Colors.black.withValues(alpha: .20),
    );
    if (tool == WritingTool.fountain ||
        tool == WritingTool.pencil ||
        tool == WritingTool.pen) {
      canvas.drawLine(
        const Offset(10, 30),
        const Offset(36, 4),
        Paint()
          ..color = Colors.white.withValues(alpha: .40)
          ..strokeWidth = 4,
      );
    }
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final fill = fillColor == null ? null : (Paint()..color = fillColor!);
    if (fill != null) {
      final thickness = switch (tool) {
        WritingTool.fountain => 1.5,
        WritingTool.highlighter => 4.0,
        _ => 2.5,
      };
      final original =
          tool == WritingTool.lasso ||
          tool == WritingTool.text ||
          tool == WritingTool.laser;
      final center = original ? 31.25 : 31.0;
      final underline = RRect.fromLTRBR(
        1,
        center - thickness / 2,
        23,
        center + thickness / 2,
        const Radius.circular(2),
      );
      if (original ||
          tool == WritingTool.highlighter ||
          (color.computeLuminance() > .5 &&
              fill.color.computeLuminance() < .15)) {
        canvas.drawRRect(underline.inflate(.7), Paint()..color = color);
      }
      canvas.drawRRect(underline, fill);
    }
    canvas.save();
    canvas.translate(0, 2);
    final rotated = tool == WritingTool.laser;
    if (rotated) {
      canvas.translate(12, 12);
      canvas.rotate(.72);
    } else {
      canvas.scale(.5, .5);
    }
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = rotated ? 1.55 : 2.6
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    switch (tool) {
      case WritingTool.pen:
        final pen = Path()
          ..moveTo(3, 44)
          ..lineTo(4, 32)
          ..quadraticBezierTo(4, 30, 6, 28)
          ..lineTo(27, 7)
          ..quadraticBezierTo(31, 3, 35, 7)
          ..lineTo(43, 15)
          ..quadraticBezierTo(47, 19, 43, 23)
          ..lineTo(22, 44)
          ..quadraticBezierTo(20, 46, 17, 46)
          ..lineTo(5, 46)
          ..quadraticBezierTo(3, 46, 3, 44)
          ..close()
          ..moveTo(4, 34)
          ..lineTo(16, 46)
          ..moveTo(23, 11)
          ..lineTo(39, 27)
          ..moveTo(35, 7)
          ..lineTo(38, 4)
          ..quadraticBezierTo(41, 1, 44, 4)
          ..lineTo(45, 5)
          ..quadraticBezierTo(48, 8, 45, 11)
          ..lineTo(42, 14)
          ..moveTo(41, 25)
          ..quadraticBezierTo(44, 28, 41, 31)
          ..lineTo(33, 39);
        _shade(canvas, pen, line);
        canvas.drawPath(pen, line);
      case WritingTool.fountain:
      case WritingTool.pencil:
        final fountain = tool == WritingTool.fountain;
        final body = Path()
          ..moveTo(13, 22)
          ..lineTo(30, 5)
          ..quadraticBezierTo(33, 2, 36, 5)
          ..lineTo(44, 13)
          ..quadraticBezierTo(47, 16, 44, 19)
          ..lineTo(27, 36)
          ..close()
          ..moveTo(27, 8)
          ..lineTo(41, 22);
        if (fountain) {
          body
            ..moveTo(15, 24)
            ..lineTo(4, 31)
            ..lineTo(3, 46)
            ..lineTo(18, 45)
            ..lineTo(25, 34)
            ..moveTo(3, 46)
            ..lineTo(13, 36);
        } else {
          body
            ..moveTo(13, 22)
            ..lineTo(6, 29)
            ..lineTo(3, 46)
            ..lineTo(20, 43)
            ..lineTo(27, 36)
            ..moveTo(6, 29)
            ..lineTo(20, 43)
            ..moveTo(5, 38)
            ..lineTo(11, 44)
            ..moveTo(18, 27)
            ..lineTo(32, 13)
            ..moveTo(23, 32)
            ..lineTo(37, 18);
        }
        _shade(canvas, body, line);
        canvas.drawPath(body, line);
        if (fountain) canvas.drawCircle(const Offset(13, 36), 2, line);
      case WritingTool.highlighter:
        final marker = Path()
          ..moveTo(8, 25)
          ..lineTo(28, 5)
          ..quadraticBezierTo(32, 1, 36, 5)
          ..lineTo(45, 14)
          ..quadraticBezierTo(49, 18, 45, 22)
          ..lineTo(25, 42)
          ..quadraticBezierTo(23, 44, 20, 44)
          ..lineTo(15, 44)
          ..lineTo(6, 35)
          ..lineTo(6, 30)
          ..quadraticBezierTo(6, 27, 8, 25)
          ..close()
          ..moveTo(24, 9)
          ..lineTo(41, 26)
          ..moveTo(10, 23)
          ..lineTo(27, 40)
          ..moveTo(7, 36)
          ..lineTo(2, 41)
          ..lineTo(7, 46)
          ..lineTo(12, 46)
          ..lineTo(15, 43);
        _shade(canvas, marker, line);
        canvas.drawPath(marker, line);
      case WritingTool.lasso:
        final rope = Path()
          ..moveTo(10, 29)
          ..cubicTo(-5, 22, 8, 6, 26, 4)
          ..cubicTo(47, 1, 53, 19, 33, 28)
          ..quadraticBezierTo(25, 32, 18, 31)
          ..moveTo(11, 35)
          ..cubicTo(3, 45, 18, 49, 28, 41)
          ..quadraticBezierTo(36, 35, 43, 39);
        canvas.drawPath(rope, line);
        canvas.drawCircle(const Offset(14, 31), 4.5, line);
      case WritingTool.eraser:
        final eraser = Path()
          ..moveTo(3, 29)
          ..lineTo(29, 3)
          ..quadraticBezierTo(32, 0, 36, 4)
          ..lineTo(45, 13)
          ..quadraticBezierTo(48, 16, 45, 19)
          ..lineTo(20, 44)
          ..quadraticBezierTo(18, 46, 15, 46)
          ..lineTo(11, 46)
          ..lineTo(3, 38)
          ..quadraticBezierTo(-1, 34, 3, 29)
          ..close()
          ..moveTo(9, 23)
          ..lineTo(25, 39);
        _shade(canvas, eraser, line);
        canvas.drawPath(eraser, line);
      case WritingTool.text:
        final letters = Path()
          ..moveTo(3, 3)
          ..lineTo(32, 3)
          ..lineTo(31, 11)
          ..lineTo(21, 11)
          ..lineTo(17, 45)
          ..lineTo(8, 45)
          ..lineTo(12, 11)
          ..lineTo(2, 11)
          ..close()
          ..moveTo(33, 20)
          ..lineTo(34, 15)
          ..lineTo(42, 12)
          ..lineTo(41, 20)
          ..lineTo(46, 20)
          ..lineTo(45, 26)
          ..lineTo(40, 26)
          ..lineTo(39, 36)
          ..quadraticBezierTo(38, 40, 44, 38)
          ..lineTo(43, 45)
          ..quadraticBezierTo(29, 48, 31, 36)
          ..lineTo(32, 26)
          ..lineTo(27, 26)
          ..lineTo(28, 20)
          ..close();
        if (fill != null) canvas.drawPath(letters, fill);
        canvas.drawPath(letters, line);
      case WritingTool.laser:
        final body = RRect.fromRectAndCorners(
          const Rect.fromLTRB(-3.7, -13, 3.7, 4),
          topLeft: const Radius.circular(3.7),
          topRight: const Radius.circular(3.7),
          bottomLeft: const Radius.circular(1.5),
          bottomRight: const Radius.circular(1.5),
        );
        if (fill != null) canvas.drawRRect(body, fill);
        canvas.drawRRect(body, line);
        canvas.drawLine(const Offset(-3.6, 0), const Offset(3.6, 0), line);
        canvas.drawCircle(
          const Offset(0, -4),
          1.2,
          Paint()..color = line.color,
        );
        if (fill != null) canvas.drawCircle(const Offset(0, 11), 4, fill);
        canvas.drawCircle(const Offset(0, 11), 4, line);
        canvas.drawLine(const Offset(0, 4), const Offset(0, 11), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ToolPainter oldDelegate) =>
      oldDelegate.tool != tool ||
      oldDelegate.color != color ||
      oldDelegate.fillColor != fillColor;
}
