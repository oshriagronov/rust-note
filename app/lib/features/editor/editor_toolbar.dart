import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../rendering/ink_path.dart' show autoInk;
import '../../platform/photo_picker.dart';
import '../custom_color_picker.dart';
import 'editor_controller.dart';
import 'stroke_capture.dart';
import 'template_dialog.dart';

part 'preset_popover.dart';
part 'tool_icons.dart';

const _slot = 48.0;
const _gap = 6.0;
const _writingWidth = 9 * _slot;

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
  static const sideInset = _slot + _gap;

  static bool _compact(double width, bool showLibrary, EditorActions? actions) {
    final start = showLibrary ? sideInset : 0.0;
    final end = actions == null ? 0.0 : actions.width + _gap;
    return width - _writingWidth < start + end;
  }

  static double collapsedHeight(
    double width,
    bool showLibrary,
    EditorActions? actions,
  ) => _compact(width, showLibrary, actions) ? _slot + _gap + _slot : _slot;

  const EditorToolbar({
    this.topActions,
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
  final EditorActions? topActions;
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
    final palette = EditorPalette(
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
              padding: const EdgeInsets.all(6),
              icon: _ToolIcon(
                tool,
                controller.tool == tool
                    ? switch (tool) {
                        WritingTool.eraser => const Color(0xff3884df),
                        WritingTool.lasso => colors.primary,
                        _ => Color(
                          0xff000000 |
                              controller.displayColor(
                                Theme.of(context).brightness == Brightness.dark,
                              ),
                        ),
                      }
                    : null,
              ),
            ),
          ],
          if (controller.commitImage != null)
            Theme(
              data: roundedPopupTheme(Theme.of(context)),
              child: _PhotoButton(
                label: label,
                style: onPhotoSelected != null && controller.pageReady
                    ? stable
                    : null,
                onSelected: controller.canReopen && controller.pageReady
                    ? onPhotoSelected
                    : null,
              ),
            ),
        ],
      ),
    );
    final tools = SizedBox(width: _writingWidth, child: palette);
    return LayoutBuilder(
      builder: (context, bounds) {
        final start = showLibrary ? sideInset : 0.0;
        final end = topActions == null ? 0.0 : topActions!.width + _gap;
        final spare = bounds.maxWidth - _writingWidth;
        final compact = _compact(bounds.maxWidth, showLibrary, topActions);
        // Keep the tools centered until an end palette needs the space.
        final inset = compact ? 0.0 : (spare / 2).clamp(start, spare - end);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              children: [
                if (compact)
                  const SizedBox(width: double.infinity, height: _slot)
                else
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: inset,
                      end: spare - inset,
                    ),
                    child: tools,
                  ),
                PositionedDirectional(start: 0, top: 0, child: back),
                if (topActions != null)
                  PositionedDirectional(
                    end: 0,
                    top: 0,
                    start: compact ? start : null,
                    child: SingleChildScrollView(
                      primary: false,
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: topActions,
                    ),
                  ),
              ],
            ),
            if (compact) ...[
              const SizedBox(height: _gap),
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
    required this.onOpenPages,
    required this.exporting,
    required this.onExport,
    required this.inserting,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final VoidCallback onOpenPages;
  final bool exporting;
  final bool inserting;
  final ValueChanged<Rect> onExport;

  // Paper, undo and redo are always present.
  double get width {
    var count = 3;
    if (!controller.infiniteCanvas) {
      if (controller.loadPagePreview != null) count++;
      if (controller.addPage != null) count++;
    }
    if (controller.exportPdf != null) count++;
    return count * _slot;
  }

  @override
  Widget build(BuildContext context) {
    final stable = exporting || inserting
        ? null
        : _stableIconStyle(context, controller);
    final pageStyle = controller.pageReady ? stable : null;
    return EditorPalette(
      child: Flex(
        direction: (controller.editorDefaults?.toolbarAtTop ?? false)
            ? Axis.horizontal
            : Axis.vertical,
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
                    final paper = await showAppDialog<PagePaper>(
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
          if (!controller.infiniteCanvas) ...[
            if (controller.loadPagePreview != null)
              IconButton(
                style: stable,
                tooltip: label('Pages', 'עמודים'),
                onPressed: !exporting && !inserting && controller.canReopen
                    ? onOpenPages
                    : null,
                icon: const Icon(Icons.content_copy_outlined),
              ),
            if (controller.addPage != null)
              IconButton(
                style: stable,
                tooltip: label('Add page', 'הוספת עמוד'),
                onPressed: !exporting && !inserting && controller.canReopen
                    ? controller.createPage
                    : null,
                icon: const Icon(Icons.note_add_outlined),
              ),
          ],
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
      child: footer == null
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [child, footer!],
            ),
    );
  }
}

// Allow long localized options to scroll at larger text scales.
class _OptionsRow extends StatelessWidget {
  const _OptionsRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _slot,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: _writingWidth),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: children,
        ),
      ),
    ),
  );
}

class _LassoOptions extends StatelessWidget {
  const _LassoOptions({required this.controller, required this.label});
  final EditorController controller;
  final EditorLabel label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurfaceVariant;
    return _OptionsRow(
      children: [
        for (final box in [true, false])
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Semantics(
              selected: controller.boxSelection == box,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: ink,
                  backgroundColor: theme.colorScheme.surfaceContainerHigh,
                  minimumSize: const Size(82, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: const StadiumBorder(),
                  side: BorderSide(
                    width: 1.6,
                    color: controller.boxSelection == box
                        ? theme.colorScheme.primary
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
    final discFill = dark ? const Color(0xff303030) : const Color(0xffdedede);
    final discInk = dark ? const Color(0xffdedede) : const Color(0xff505050);
    return _OptionsRow(
      children: [
        if (!eraser) ...[
          if (controller.tool.supportsAutoInk)
            IconButton(
              tooltip: label('Auto Ink', 'דיו אוטומטי'),
              isSelected: controller.color == autoInk,
              onPressed: () => controller.selectColor(autoInk),
              icon: _disc(
                context,
                const SizedBox.square(
                  dimension: 24,
                  child: DecoratedBox(decoration: autoInkDisc),
                ),
                controller.color == autoInk,
              ),
            ),
          _SwatchStrip(
            visible: laser || controller.tool.supportsAutoInk ? 2 : 3,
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
                context,
                Icon(Icons.add, size: 20, color: discInk),
                false,
                fill: discFill,
              ),
              onPressed: swatches.length >= 64
                  ? null
                  : () => _pickColor(ctx, labels, original: null),
            ),
          ),
          if (controller.tool != WritingTool.text) const _PresetDivider(),
        ],
        if (controller.tool != WritingTool.text) ...[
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
                    context,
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
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final tail in [true, false])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ChoiceChip(
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      padding: EdgeInsets.zero,
                      labelStyle: Theme.of(context).textTheme.labelMedium,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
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
                            ? colors.primary
                            : Colors.transparent,
                        width: 1.5,
                      ),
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
                          ? colors.primary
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
      ],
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
                  Theme.of(ctx).colorScheme.primary,
                  Theme.of(ctx).colorScheme.outlineVariant,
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
      onLongPress: controller.swatches.length > controller.minimumColors
          ? () => showDeleteColorMenu(
              context,
              label,
              () => controller.removeColor(rgb),
            )
          : null,
      isSelected: selected,
      onPressed: selected
          ? () => _pickColor(context, labels, original: rgb)
          : () => controller.selectColor(rgb),
      icon: _disc(
        context,
        selected
            ? Icon(
                Icons.keyboard_arrow_down,
                size: 17,
                color: fill.computeLuminance() > .179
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
  const _SwatchStrip({
    required this.visible,
    required this.selected,
    required this.children,
  });
  final int visible;
  final int selected;
  final List<Widget> children;

  @override
  State<_SwatchStrip> createState() => _SwatchStripState();
}

class _SwatchStripState extends State<_SwatchStrip> {
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset:
        (widget.selected - widget.visible + 1).clamp(
          0,
          widget.children.length,
        ) *
        _slot,
  );

  @override
  void didUpdateWidget(_SwatchStrip old) {
    super.didUpdateWidget(old);
    if (old.visible == widget.visible &&
        old.selected == widget.selected &&
        old.children.length == widget.children.length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || widget.selected < 0) return;
      final left = widget.selected * _slot;
      final target = _scroll.offset.clamp(
        left - (widget.visible - 1) * _slot,
        left,
      );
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
    width: widget.visible * _slot,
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
    height: _slot,
    margin: const EdgeInsets.symmetric(horizontal: 3),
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
            final accent = theme.colorScheme.primary;
            final tile = theme.colorScheme.surfaceContainerLow;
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
                    color: controller.displayColor(
                      theme.brightness == Brightness.dark,
                    ),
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
          padding: const EdgeInsets.symmetric(horizontal: 8),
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

class _PhotoButton extends StatefulWidget {
  const _PhotoButton({
    required this.label,
    required this.style,
    required this.onSelected,
  });
  final EditorLabel label;
  final ButtonStyle? style;
  final ValueChanged<PhotoSource>? onSelected;

  @override
  State<_PhotoButton> createState() => _PhotoButtonState();
}

class _PhotoButtonState extends State<_PhotoButton> {
  bool open = false;

  Future<void> _show() async {
    final label = widget.label;
    setState(() => open = true);
    try {
      final result = await showAppMenu<PhotoSource>(
        context: context,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 10),
        maxWidth: compactMenuWidth,
        items: [
          menuAction(
            PhotoSource.files,
            label('Files', 'קבצים'),
            MenuGlyph.files,
          ),
          menuAction(
            PhotoSource.gallery,
            label('Photos', 'תמונות'),
            MenuGlyph.photos,
          ),
          menuAction(
            PhotoSource.camera,
            label('Take a photo', 'צילום תמונה'),
            MenuGlyph.camera,
          ),
        ],
      );
      if (mounted && result != null) widget.onSelected?.call(result);
    } finally {
      if (mounted) setState(() => open = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    padding: const EdgeInsets.all(6),
    style: widget.style,
    tooltip: widget.label('Add photo', 'הוספת תמונה'),
    onPressed: widget.onSelected == null ? null : _show,
    icon: _ToolIcon(null, open ? const Color(0xffff8500) : null),
  );
}
