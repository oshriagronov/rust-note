import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import 'editor_controller.dart';
import 'stroke_capture.dart';

class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    required this.controller,
    required this.label,
    super.key,
  });

  final EditorController controller;
  final String Function(String, String) label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tool = controller.tool;
    final ready = controller.canReopen;
    final highlighter = tool == WritingTool.highlighter;
    final widths = highlighter ? [10.0, 18.0, 28.0] : [1.6, 3.2, 6.0];
    final swatches = [
      if (highlighter)
        (0xf1be49, label('Yellow', 'צהוב'))
      else
        (0x292842, label('Ink black', 'שחור')),
      (0x3364c2, label('Blue ink', 'כחול')),
      (0x298262, label('Green ink', 'ירוק')),
      (0xc04968, label('Pink ink', 'ורוד')),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Align(
        alignment: controller.leftHanded
            ? Alignment.centerLeft
            : Alignment.centerRight,
        child: Material(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(22),
          elevation: 3,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (value, icon, name) in [
                  (WritingTool.pen, Icons.draw_outlined, label('Pen', 'עט')),
                  (
                    WritingTool.highlighter,
                    Icons.border_color_outlined,
                    label('Highlighter', 'מרקר'),
                  ),
                  (
                    WritingTool.eraser,
                    Icons.backspace_outlined,
                    label('Eraser', 'מחק'),
                  ),
                ])
                  IconButton(
                    tooltip: name,
                    isSelected: tool == value,
                    style: IconButton.styleFrom(
                      backgroundColor: tool == value
                          ? colors.primaryContainer
                          : null,
                      foregroundColor: tool == value
                          ? colors.onPrimaryContainer
                          : null,
                    ),
                    onPressed:
                        value == WritingTool.eraser && controller.erase == null
                        ? null
                        : () => controller.selectTool(value),
                    icon: Icon(icon),
                  ),
                if (tool != WritingTool.eraser) ...[
                  for (final (rgb, name) in swatches.take(3))
                    _swatch(rgb, name),
                  for (final (index, width) in widths.indexed)
                    IconButton(
                      tooltip: _widthLabel(index),
                      isSelected: controller.width == width,
                      onPressed: () => controller.selectWidth(width),
                      icon: _StrokeSample(
                        width: width,
                        color: colors.onSurface,
                      ),
                      selectedIcon: _StrokeSample(
                        width: width,
                        color: colors.primary,
                      ),
                    ),
                  MenuAnchor(
                    builder: (context, menu, _) => IconButton(
                      tooltip: label('Brush styles', 'סגנונות מכחול'),
                      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                      icon: const Icon(Icons.tune),
                    ),
                    menuChildren: [
                      for (final (rgb, name) in swatches)
                        MenuItemButton(
                          leadingIcon: _StrokeSample(
                            width: controller.width,
                            color: Color(0xff000000 | rgb),
                          ),
                          onPressed: () => controller.selectColor(rgb),
                          child: Text(name),
                        ),
                      for (final (index, width) in [
                        ...widths,
                        highlighter ? 40.0 : 10.0,
                      ].indexed)
                        MenuItemButton(
                          leadingIcon: _StrokeSample(
                            width: width,
                            color: Color(0xff000000 | controller.color),
                          ),
                          onPressed: () => controller.selectWidth(width),
                          child: Text(_widthLabel(index)),
                        ),
                    ],
                  ),
                ],
                IconButton(
                  tooltip: label('Undo', 'ביטול'),
                  onPressed:
                      ready &&
                          controller.canUndo &&
                          controller.stepHistory != null
                      ? () => controller.editHistory(PageEdit.undo)
                      : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: label('Redo', 'ביצוע חוזר'),
                  onPressed:
                      ready &&
                          controller.canRedo &&
                          controller.stepHistory != null
                      ? () => controller.editHistory(PageEdit.redo)
                      : null,
                  icon: const Icon(Icons.redo),
                ),
                IconButton(
                  tooltip: label('Draw with finger', 'כתיבה באצבע'),
                  isSelected: controller.fingerDrawing,
                  onPressed: controller.savingPreference
                      ? null
                      : controller.toggleFingerDrawing,
                  icon: const Icon(Icons.touch_app_outlined),
                  selectedIcon: const Icon(Icons.touch_app),
                ),
                PopupMenuButton<PagePaper>(
                  tooltip: label('Paper template', 'תבנית נייר'),
                  icon: const Icon(Icons.more_horiz),
                  initialValue: controller.paper,
                  enabled: ready && controller.setPaper != null,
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
          ),
        ),
      ),
    );
  }

  Widget _swatch(int rgb, String name) => IconButton(
    tooltip: name,
    isSelected: controller.color == rgb,
    onPressed: () => controller.selectColor(rgb),
    icon: Icon(Icons.circle, color: Color(0xff000000 | rgb), size: 18),
    selectedIcon: Icon(Icons.check_circle, color: Color(0xff000000 | rgb)),
  );

  String _widthLabel(int index) => switch (index) {
    0 => label('Fine width', 'דק'),
    1 => label('Medium width', 'בינוני'),
    2 => label('Wide width', 'רחב'),
    _ => label('Extra wide width', 'רחב במיוחד'),
  };
}

class _StrokeSample extends StatelessWidget {
  const _StrokeSample({required this.width, required this.color});
  final double width;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 18,
    height: (width < 10 ? width : width / 4).clamp(1.5, 10),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(8),
    ),
  );
}
