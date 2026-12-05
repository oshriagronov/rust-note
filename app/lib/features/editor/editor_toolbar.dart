import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import 'editor_controller.dart';
import 'stroke_capture.dart';

typedef EditorLabel = String Function(String english, String hebrew);

class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    required this.controller,
    required this.label,
    required this.showLibrary,
    required this.showPresets,
    required this.onToolTap,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final bool showLibrary;
  final bool showPresets;
  final ValueChanged<WritingTool> onToolTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final back = showLibrary
        ? EditorPalette(
            child: IconButton(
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
            (WritingTool.highlighter, label('Highlighter', 'מרקר')),
            (WritingTool.eraser, label('Eraser', 'מחק')),
            (WritingTool.lasso, label('Lasso', 'לאסו')),
          ])
            IconButton(
              tooltip: name,
              isSelected: controller.tool == tool,
              style: IconButton.styleFrom(
                backgroundColor: controller.tool == tool
                    ? colors.primaryContainer
                    : null,
              ),
              onPressed:
                  (tool == WritingTool.eraser && controller.erase == null) ||
                      (tool == WritingTool.lasso && !controller.canLasso)
                  ? null
                  : () => onToolTap(tool),
              icon: _ToolIcon(tool: tool, selected: controller.tool == tool),
            ),
        ],
      ),
    );
    final actions = EditorPalette(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: label('Undo', 'ביטול'),
            onPressed:
                controller.canReopen &&
                    controller.canUndo &&
                    controller.stepHistory != null
                ? () => controller.editHistory(PageEdit.undo)
                : null,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            tooltip: label('Redo', 'ביצוע חוזר'),
            onPressed:
                controller.canReopen &&
                    controller.canRedo &&
                    controller.stepHistory != null
                ? () => controller.editHistory(PageEdit.redo)
                : null,
            icon: const Icon(Icons.redo_rounded),
          ),
          PopupMenuButton<PagePaper>(
            tooltip: label('Paper template', 'תבנית נייר'),
            icon: const Icon(Icons.more_horiz_rounded),
            enabled: controller.canReopen && controller.setPaper != null,
            onSelected: controller.changePaper,
            itemBuilder: (_) => [
              for (final (paper, name) in [
                (PagePaper.blank, label('Blank paper', 'נייר חלק')),
                (PagePaper.lined, label('Lined paper', 'נייר שורות')),
                (PagePaper.grid, label('Grid paper', 'נייר משובץ')),
              ])
                CheckedPopupMenuItem(
                  value: paper,
                  checked: controller.paper == paper,
                  child: Text(name),
                ),
            ],
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 570;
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
                  PositionedDirectional(end: 0, top: 0, child: actions),
                ],
              ),
            ),
            if (compact) ...[const SizedBox(height: 8), tools],
            if (showPresets && controller.tool.hasPresets) ...[
              const SizedBox(height: 6),
              _Presets(controller: controller, label: label),
            ],
          ],
        );
      },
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
    final highlighter = controller.tool == WritingTool.highlighter;
    final widths = highlighter
        ? [10.0, 18.0, 28.0, 40.0]
        : [1.6, 3.2, 6.0, 10.0];
    final names = [
      label('Fine width', 'דק'),
      label('Medium width', 'בינוני'),
      label('Wide width', 'רחב'),
      label('Extra wide width', 'רחב במיוחד'),
    ];

    return EditorPalette(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (rgb, name) in [
            if (highlighter)
              (0xf1be49, label('Yellow', 'צהוב'))
            else
              (0x292842, label('Ink black', 'שחור')),
            (0x298262, label('Green ink', 'ירוק')),
            (0x3364c2, label('Blue ink', 'כחול')),
            (0xc04968, label('Pink ink', 'ורוד')),
          ])
            IconButton(
              tooltip: name,
              isSelected: controller.color == rgb,
              onPressed: () => controller.selectColor(rgb),
              icon: Icon(
                Icons.circle,
                color: Color(0xff000000 | rgb),
                size: 18,
              ),
              selectedIcon: Icon(
                Icons.check_circle,
                color: Color(0xff000000 | rgb),
                size: 20,
              ),
            ),
          for (final (index, width) in widths.indexed)
            IconButton(
              tooltip: names[index],
              isSelected: controller.width == width,
              style: IconButton.styleFrom(
                backgroundColor: controller.width == width
                    ? colors.primaryContainer
                    : null,
              ),
              onPressed: () => controller.selectWidth(width),
              icon: Container(
                width: 18,
                height: highlighter ? width / 4 : width.clamp(1.5, 10),
                decoration: BoxDecoration(
                  color: Color(0xff000000 | controller.color)
                      .withValues(alpha: controller.tool.opacity),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon({required this.tool, required this.selected});

  final WritingTool tool;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CustomPaint(
      size: const Size.square(24),
      painter: _ToolPainter(
        tool,
        selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
      ),
    );
  }
}

// Three outlined nib silhouettes, drawn with the same line weight.
class _ToolPainter extends CustomPainter {
  _ToolPainter(this.tool, this.color);

  final WritingTool tool;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(.72);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    switch (tool) {
      case WritingTool.pen:
        canvas.drawPath(
          Path()
            ..moveTo(-3, 5)
            ..lineTo(-3, -8)
            ..quadraticBezierTo(0, -12, 3, -8)
            ..lineTo(3, 5)
            ..lineTo(0, 10)
            ..close(),
          line,
        );
        canvas.drawLine(const Offset(-3, 4), const Offset(3, 4), line);
      case WritingTool.highlighter:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(-4, -9, 4, 5),
            const Radius.circular(2),
          ),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(-2.5, 5)
            ..lineTo(-2.5, 10)
            ..lineTo(2.5, 8)
            ..lineTo(2.5, 5),
          line,
        );
        canvas.drawLine(const Offset(-4, 1), const Offset(4, 1), line);
      case WritingTool.lasso:
        final loop = Path()
          ..moveTo(-3, 6)
          ..cubicTo(-14, -2, -5, -11, 4, -8)
          ..cubicTo(12, -5, 8, 3, 1, 7)
          ..lineTo(-4, 10);
        for (final metric in loop.computeMetrics()) {
          for (double start = 0; start < metric.length; start += 4) {
            canvas.drawPath(metric.extractPath(start, start + 2), line);
          }
        }
      case WritingTool.eraser:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(-5, -9, 5, 9),
            const Radius.circular(2.5),
          ),
          line,
        );
        canvas.drawLine(const Offset(-5, 3), const Offset(5, 3), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ToolPainter oldDelegate) =>
      oldDelegate.tool != tool || oldDelegate.color != color;
}
