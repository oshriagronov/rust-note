import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/paper.dart';

class TemplateDialog extends StatefulWidget {
  const TemplateDialog({
    required this.current,
    required this.canvas,
    this.pageNumber,
    required this.label,
    super.key,
  });

  final PagePaper current;
  final bool canvas;
  final int? pageNumber;
  final String Function(String, String) label;

  @override
  State<TemplateDialog> createState() => _TemplateDialogState();
}

class _TemplateDialogState extends State<TemplateDialog> {
  late PagePaper selected = widget.current;

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final choices = [
      (PagePaper.blank, label('Plain', 'חלק')),
      (PagePaper.lined, label('Ruled', 'שורות')),
      (PagePaper.grid, label('Grid', 'משבצות')),
      (PagePaper.dots, label('Dots', 'נקודות')),
      (PagePaper.denseGrid, label('Dense grid', 'משבצות צפופות')),
    ];
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label('Templates', 'תבניות'),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const CloseButton(),
                ],
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              widget.canvas
                                  ? Icons.fit_screen_outlined
                                  : Icons.copy_all_outlined,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                widget.pageNumber != null
                                    ? label(
                                        'Applies only to page ${widget.pageNumber}',
                                        'התבנית תחול רק על עמוד ${widget.pageNumber}',
                                      )
                                    : widget.canvas
                                    ? label(
                                        'Applies to the entire canvas',
                                        'התבנית תחול על כל הקנבס',
                                      )
                                    : label(
                                        'Applies to all pages, including new pages',
                                        'התבנית תחול על כל העמודים, כולל עמודים חדשים',
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        label('Basic templates', 'תבניות בסיסיות'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, bounds) {
                          const gap = 14.0;
                          final columns = bounds.maxWidth >= 700
                              ? 5
                              : bounds.maxWidth >= 440
                              ? 3
                              : 2;
                          final width =
                              (bounds.maxWidth - gap * (columns - 1)) / columns;
                          return Wrap(
                            spacing: gap,
                            runSpacing: gap,
                            children: [
                              for (final (paper, name) in choices)
                                SizedBox(
                                  width: width,
                                  child: _card(context, paper, name),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              OverflowBar(
                spacing: 12,
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(label('Cancel', 'ביטול')),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(112, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.pop(context, selected),
                    child: Text(label('Save', 'שמירה')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, PagePaper paper, String name) {
    final colors = Theme.of(context).colorScheme;
    final active = paper == selected;
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: active ? colors.secondaryContainer : colors.surfaceContainerHigh,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: active ? colors.primary : colors.outlineVariant,
            width: active ? 3 : 1,
          ),
        ),
        borderOnForeground: true,
        child: InkWell(
          onTap: () => setState(() => selected = paper),
          child: Column(
            children: [
              AspectRatio(
                aspectRatio: .85,
                child: CustomPaint(
                  painter: _PaperSample(paper),
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: paper != widget.current
                        ? null
                        : Container(
                            margin: const EdgeInsets.all(10),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xff20232b),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              widget.label('Current', 'נוכחית'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (active) ...[
                      Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: colors.onSecondaryContainer,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        name,
                        style: TextStyle(
                          color: active
                              ? colors.onSecondaryContainer
                              : colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaperSample extends CustomPainter {
  const _PaperSample(this.paper);
  final PagePaper paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(.5);
    paintPaper(canvas, Offset.zero & (size * 2), paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperSample oldDelegate) => paper != oldDelegate.paper;
}
