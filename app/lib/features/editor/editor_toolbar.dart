import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../platform/photo_picker.dart';
import 'editor_controller.dart';
import 'editor_dialog.dart';
import 'stroke_capture.dart';
import 'template_dialog.dart';

part 'preset_popover.dart';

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
    required this.sample,
    required this.showPresets,
    required this.onToolTap,
    required this.onPhotoSelected,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final Future<int?> Function(Offset) sample;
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
      footer: AnimatedSwitcher(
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
            ? Column(
                key: ValueKey(controller.tool),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Divider(height: 1, color: colors.outlineVariant),
                  if (controller.tool == WritingTool.lasso)
                    _LassoOptions(controller: controller, label: label)
                  else
                    _Presets(
                      controller: controller,
                      label: label,
                      sample: sample,
                    ),
                ],
              )
            : null,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
            AppMenuButton<PhotoSource>(
              style: onPhotoSelected != null && controller.pageReady
                  ? stable
                  : null,
              tooltip: label('Add photo', 'הוספת תמונה'),
              icon: const Icon(Icons.add_circle_outline),
              position: PopupMenuPosition.under,
              offset: const Offset(0, 10),
              enabled:
                  onPhotoSelected != null &&
                  controller.canReopen &&
                  controller.pageReady,
              onSelected: onPhotoSelected,
              itemBuilder: (_) => [
                popupAction(
                  PhotoSource.files,
                  label('From your files', 'מהקבצים שלך'),
                ),
                popupAction(
                  PhotoSource.gallery,
                  label('From your photos', 'מהתמונות שלך'),
                ),
                popupAction(
                  PhotoSource.camera,
                  label('Take a photo', 'צילום תמונה'),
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
          ],
        );
      },
    );
  }
}

Widget _presetTransition(Widget child, Animation<double> animation) =>
    SizeTransition(
      sizeFactor: animation,
      alignment: Alignment.topCenter,
      child: FadeTransition(opacity: animation, child: child),
    );

class EditorActions extends StatelessWidget {
  const EditorActions({
    required this.controller,
    required this.label,
    required this.onFitCanvas,
    required this.onOpenPages,
    required this.exporting,
    required this.onExport,
    required this.inserting,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final VoidCallback onFitCanvas;
  final VoidCallback onOpenPages;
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
                    final paper = await showEditorDialog<PagePaper>(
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
              onPressed: !exporting && !inserting && controller.canReopen
                  ? onOpenPages
                  : null,
              icon: const Icon(Icons.content_copy_outlined),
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
        ],
      ),
    );
  }
}

class EditorPalette extends StatelessWidget {
  const EditorPalette({required this.child, this.footer, super.key});
  final Widget? footer;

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
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: footer == null
            ? child
            : SizedBox(
                width: 464,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [child, footer!],
                ),
              ),
      ),
    );
  }
}

class _LassoOptions extends StatelessWidget {
  const _LassoOptions({required this.controller, required this.label});
  final EditorController controller;
  final EditorLabel label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final box in [true, false])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Semantics(
                selected: controller.boxSelection == box,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: ink,
                    backgroundColor: dark
                        ? const Color(0xff20242b)
                        : theme.colorScheme.surfaceContainerHigh,
                    minimumSize: const Size(82, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: const StadiumBorder(),
                    side: BorderSide(
                      width: 1.6,
                      color: controller.boxSelection == box
                          ? (dark
                                ? const Color(0xff64affb)
                                : const Color(0xff287bce))
                          : Colors.transparent,
                    ),
                  ),
                  icon: CustomPaint(
                    size: const Size(24, 16),
                    painter: _LassoShape(box, ink),
                  ),
                  label: Text(
                    box ? label('Box', 'מלבן') : label('Free', 'חופשי'),
                  ),
                  onPressed: () => controller.selectBox(box),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void _dashedOutline(Canvas canvas, Path path, Paint paint, double period) {
  for (final metric in path.computeMetrics()) {
    final step = metric.length / (metric.length / period).round();
    for (var d = 0.0; d < metric.length - step / 2; d += step) {
      canvas.drawPath(metric.extractPath(d, d + step * .5), paint);
    }
  }
}

class _LassoShape extends CustomPainter {
  const _LassoShape(this.box, this.color);
  final bool box;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path();
    if (box) {
      outline.addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(1, 1, 22, 14),
          const Radius.circular(1.5),
        ),
      );
    } else {
      outline
        ..moveTo(2, 4)
        ..cubicTo(6, -2, 10, 3, 16, 3)
        ..cubicTo(24, 3, 26, 13, 18, 14)
        ..cubicTo(10, 16, -2, 13, 2, 4)
        ..close();
    }
    _dashedOutline(
      canvas,
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = color
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
      6.5,
    );
  }

  @override
  bool shouldRepaint(_LassoShape old) => old.box != box || old.color != color;
}

class _Presets extends StatelessWidget {
  final Future<int?> Function(Offset) sample;
  const _Presets({
    required this.controller,
    required this.label,
    required this.sample,
  });

  final EditorController controller;
  final EditorLabel label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final laser = controller.tool == WritingTool.laser;
    final highlighter = controller.tool == WritingTool.highlighter;
    final eraser = controller.tool == WritingTool.eraser;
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final discFill = dark ? const Color(0xff2b2b2e) : const Color(0xffdedfe2);
    final discInk = dark ? const Color(0xffdedfe2) : const Color(0xff465162);
    return SizedBox(
      height: 54,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!eraser) ...[
            _SwatchStrip(
              selected: swatches.indexOf(controller.color),
              children: [
                for (final rgb in swatches)
                  Builder(
                    key: ValueKey(rgb),
                    builder: (ctx) =>
                        _swatch(ctx, rgb, labels[rgb] ?? _hex(rgb), labels),
                  ),
              ],
            ),
            Builder(
              builder: (ctx) => IconButton(
                tooltip: label('More colors', 'צבעים נוספים'),
                icon: _disc(
                  Icon(Icons.add, size: 20, color: discInk),
                  false,
                  fill: discFill,
                ),
                onPressed: swatches.length >= 64
                    ? null
                    : () => _pickColor(ctx, labels, original: null),
              ),
            ),
            const _PresetDivider(),
          ],
          for (final (index, width) in widths.indexed)
            Builder(
              builder: (ctx) {
                final selected = controller.widthSlot == index;
                void adjust() => _editWidth(ctx, index, names[index]);
                return IconButton(
                  tooltip: names[index],
                  isSelected: selected,
                  onPressed: selected
                      ? adjust
                      : () => controller.selectSlot(index),
                  onLongPress: adjust,
                  icon: _disc(
                    Icon(
                      Icons.circle,
                      color: discInk,
                      size: (width * (eraser || highlighter ? 0.9 : 3.5))
                          .clamp(4, 22)
                          .toDouble(),
                    ),
                    selected,
                    fill: discFill,
                  ),
                );
              },
            ),
          const _PresetDivider(),
          if (laser)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final tail in [true, false])
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ChoiceChip(
                          showCheckmark: false,
                          shape: const StadiumBorder(),
                          padding: EdgeInsets.zero,
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 9,
                          ),
                          label: Text(
                            tail
                                ? label('Tail', 'שובל')
                                : label('No Tail', 'ללא שובל'),
                          ),
                          selected: controller.laserTail == tail,
                          selectedColor: colors.surfaceContainerHigh,
                          backgroundColor: colors.surfaceContainerHigh,
                          side: BorderSide(
                            color: controller.laserTail == tail
                                ? _blue
                                : Colors.transparent,
                            width: 1.5,
                          ),
                          onSelected: (_) => controller.selectLaserTail(tail),
                        ),
                      ),
                  ],
                ),
              ),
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
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Tooltip(
                  message: title,
                  child: ChoiceChip(
                    selected: controller.partialEraser == partial,
                    selectedColor: colors.surfaceContainerHigh,
                    backgroundColor: colors.surfaceContainerHigh,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    side: BorderSide(
                      color: controller.partialEraser == partial
                          ? _blue
                          : Colors.transparent,
                      width: 1.5,
                    ),
                    avatar: Icon(icon, size: 18),
                    label: Text(
                      partial
                          ? label('Partial', 'חלקי')
                          : label('Whole', 'שלם'),
                    ),
                    onSelected: (_) =>
                        controller.selectEraserMode(partial: partial),
                  ),
                ),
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
    final tool = controller.tool;
    final initial = controller.widths[index];
    var width = initial;
    // Reserve most of the rail for everyday sizes and keep the full ink range.
    final typical =
        tool == WritingTool.eraser || tool == WritingTool.highlighter
        ? 48.0
        : 12.0;
    double position(double w) => w <= typical
        ? (w - .3) / (typical - .3) * .9
        : .9 + (w - typical) / (128 - typical) * .1;
    double size(double t) => t <= .9
        ? 0.3 + t / .9 * (typical - .3)
        : typical + (t - .9) * 10 * (128 - typical);
    await _popover<void>(
      context,
      StatefulBuilder(
        builder: (ctx, update) {
          final rtl = Directionality.of(ctx) == TextDirection.rtl;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "${label('Width', 'עובי')}: ${width.toStringAsFixed(width == width.round() ? 0 : 1)}",
                style: Theme.of(ctx).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              CustomPaint(
                painter: _ToolTrack(
                  position(width),
                  rtl,
                  _blue,
                  const Color(0xffecf1ff),
                ),
                child: Opacity(
                  opacity: 0,
                  alwaysIncludeSemantics: true,
                  child: Slider(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 14,
                    ),
                    value: position(width).clamp(0, 1),
                    semanticFormatterCallback: (_) => '$name $width',
                    onChanged: (t) =>
                        update(() => width = (size(t) * 10).round() / 10),
                    onChangeEnd: (_) {
                      if (context.mounted && controller.tool == tool) {
                        controller.customizeWidth(index, width);
                      }
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (context.mounted &&
        controller.tool == tool &&
        width != initial &&
        controller.widths[index] != width) {
      controller.customizeWidth(index, width);
    }
  }

  Future<void> _pickColor(
    BuildContext context,
    Map<int, String> labels, {
    required int? original,
  }) async {
    void applyColor(int rgb) {
      if (original == null) {
        controller.addColor(rgb);
      } else {
        controller.replaceColor(original, rgb);
      }
    }

    final tool = controller.tool;
    final action = await _popover<int>(
      context,
      _ColorGrid(controller, label, labels),
    );
    if (!context.mounted || action == null || controller.tool != tool) return;
    if (action >= 0) {
      applyColor(action);
    } else if (action == -1) {
      final point = await showDialog<Offset>(
        context: context,
        barrierColor: Colors.transparent,
        useSafeArea: false,
        builder: (ctx) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) => Navigator.pop(ctx, e.globalPosition),
          child: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Material(
                borderRadius: BorderRadius.circular(20),
                child: TextButton.icon(
                  icon: const Icon(Icons.close),
                  label: Text(
                    label(
                      'Tap the page to sample a color',
                      'הקישו על הדף לדגימת צבע',
                    ),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ),
            ),
          ),
        ),
      );
      if (point == null || !context.mounted) return;
      final rgb = await sample(point);
      if (context.mounted && controller.tool == tool && rgb != null) {
        applyColor(rgb);
      }
    }
  }

  Future<void> _deleteMenu(BuildContext context, int rgb) async {
    final remove = await showAppMenu<bool>(
      context: context,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 10),
      items: [popupAction(true, label('Delete color', 'מחיקת צבע'))],
    );
    if (context.mounted && remove == true) controller.removeColor(rgb);
  }

  Widget _swatch(
    BuildContext context,
    int rgb,
    String name,
    Map<int, String> labels,
  ) {
    final selected = controller.color == rgb;
    final fill = Color(0xff000000 | rgb);
    return IconButton(
      tooltip: name,
      onLongPress: controller.swatches.length > 1
          ? () => _deleteMenu(context, rgb)
          : null,
      isSelected: selected,
      onPressed: selected
          ? () => _pickColor(context, labels, original: rgb)
          : () => controller.selectColor(rgb),
      icon: _disc(
        selected
            ? Icon(
                Icons.keyboard_arrow_down,
                size: 17,
                color: fill.computeLuminance() > .45
                    ? Colors.black
                    : Colors.white,
              )
            : const SizedBox.shrink(),
        selected,
        fill: fill,
      ),
    );
  }
}

class _SwatchStrip extends StatefulWidget {
  const _SwatchStrip({required this.selected, required this.children});
  final int selected;
  final List<Widget> children;

  @override
  State<_SwatchStrip> createState() => _SwatchStripState();
}

class _SwatchStripState extends State<_SwatchStrip> {
  static const _slot = 48.0;
  static const _visible = 3;
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset:
        (widget.selected - _visible + 1).clamp(0, widget.children.length) *
        _slot,
  );

  @override
  void didUpdateWidget(_SwatchStrip old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected &&
        old.children.length == widget.children.length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || widget.selected < 0) return;
      final left = widget.selected * _slot;
      final target = _scroll.offset.clamp(left - (_visible - 1) * _slot, left);
      if (target == _scroll.offset) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _visible * _slot,
    child: SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final child in widget.children)
            SizedBox(width: _slot, child: child),
        ],
      ),
    ),
  );
}

class _PresetDivider extends StatelessWidget {
  const _PresetDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 54,
    margin: const EdgeInsets.symmetric(horizontal: 6),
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
    Future<void> open() async {
      final marker = controller.tool == WritingTool.highlighter;
      var percent = controller.markerOpacity;
      void save() {
        if (marker && context.mounted && controller.markerOpacity != percent) {
          controller.customizeOpacity(controller.highlighterOpacity, percent);
        }
      }

      final choice = await _popover<StrokeLine>(
        context,
        StatefulBuilder(
          builder: (ctx, update) {
            final theme = Theme.of(ctx);
            final dark = theme.brightness == Brightness.dark;
            final accent = dark
                ? const Color(0xff60aaf5)
                : const Color(0xff216ac1);
            final tile = dark
                ? const Color(0xff161616)
                : const Color(0xfff2f2f4);
            final tint = Color.alphaBlend(
              accent.withValues(alpha: .19),
              dark ? Colors.black : Colors.white,
            );
            Widget styleTile(StrokeLine line, String name) {
              final selected = controller.line == line;
              return Semantics(
                selected: selected,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, line),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurface,
                    backgroundColor: selected ? tint : tile,
                    side: BorderSide(
                      width: 2,
                      color: selected ? accent : Colors.transparent,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _LineSample(line: line),
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var row = 0; row < styles.length; row += 2)
                  Padding(
                    padding: EdgeInsets.only(top: row == 0 ? 0 : 10),
                    child: Row(
                      spacing: 10,
                      children: [
                        for (final (line, name) in styles.skip(row).take(2))
                          Expanded(child: styleTile(line, name)),
                      ],
                    ),
                  ),
                if (marker) ...[
                  const Divider(height: 40),
                  DefaultTextStyle.merge(
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(label('Opacity', 'אטימות'))),
                        Text('$percent%'),
                      ],
                    ),
                  ),
                  _MarkerOpacitySlider(
                    percent: percent,
                    title: label('Opacity', 'אטימות'),
                    line: controller.line,
                    color: controller.color,
                    accent: accent,
                    tint: tint,
                    tile: tile,
                    onChanged: (v) => update(() => percent = v),
                    onEnd: save,
                  ),
                ],
              ],
            );
          },
        ),
        maxWidth: 320,
      );
      save();
      if (context.mounted && choice != null) controller.selectLine(choice);
    }

    return Tooltip(
      message: label('Line style', 'סגנון קו'),
      child: TextButton(
        onPressed: open,
        style: TextButton.styleFrom(
          backgroundColor: colors.surfaceContainerHigh,
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _LineSample(line: controller.line),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }
}

class _MarkerOpacitySlider extends StatelessWidget {
  const _MarkerOpacitySlider({
    required this.percent,
    required this.title,
    required this.line,
    required this.color,
    required this.accent,
    required this.tint,
    required this.tile,
    required this.onChanged,
    required this.onEnd,
  });

  final int percent, color;
  final String title;
  final StrokeLine line;
  final Color accent, tint, tile;
  final ValueChanged<int> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 16,
    children: [
      Expanded(
        child: CustomPaint(
          painter: _ToolTrack(
            (percent - 1) / 99,
            Directionality.of(context) == TextDirection.rtl,
            accent,
            tint,
          ),
          child: Opacity(
            opacity: 0,
            alwaysIncludeSemantics: true,
            child: Slider(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
              min: 1,
              max: 100,
              divisions: 99,
              value: percent.toDouble(),
              semanticFormatterCallback: (v) => "$title ${v.round()}%",
              onChanged: (v) => onChanged(v.round()),
              onChangeEnd: (_) => onEnd(),
            ),
          ),
        ),
      ),
      CircleAvatar(
        radius: 20,
        backgroundColor: tile,
        child: CustomPaint(
          size: const Size(38, 25),
          painter: _LineSamplePainter(
            line,
            Color(0xff000000 | color).withValues(alpha: percent / 100),
          ),
        ),
      ),
    ],
  );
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
      ..moveTo(4, 16)
      ..cubicTo(17, -1, 31, -1, 17, 12)
      ..cubicTo(3, 26, 12, 26, 24, 15)
      ..cubicTo(32, 8, 21, 29, 34, 20);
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
    if (fill != null && tool != WritingTool.lasso) {
      final thickness = switch (tool) {
        WritingTool.fountain => 1.5,
        WritingTool.highlighter => 4.0,
        _ => 2.5,
      };
      final original = tool == WritingTool.text || tool == WritingTool.laser;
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
        const square = Rect.fromLTWH(5, 5, 38, 38);
        const blue = Color(0xff60acf5);
        canvas.drawRect(
          square,
          Paint()..color = blue.withValues(alpha: fill == null ? 0.12 : .62),
        );
        _dashedOutline(canvas, Path()..addRect(square), line, 9.5);
        for (final corner in [
          square.topLeft,
          square.topRight,
          square.bottomLeft,
          square.bottomRight,
        ]) {
          final handle = RRect.fromRectAndRadius(
            Rect.fromCenter(center: corner, width: 8, height: 8),
            const Radius.circular(1.5),
          );
          canvas.drawRRect(
            handle,
            Paint()..color = fill == null ? color : blue,
          );
          canvas.drawRRect(handle, line);
        }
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
