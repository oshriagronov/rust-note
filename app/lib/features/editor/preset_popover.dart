part of 'editor_toolbar.dart';

Future<T?> _popover<T>(
  BuildContext context,
  Widget child, {
  double maxWidth = 440,
}) {
  final button = context.findRenderObject()! as RenderBox;
  final anchor = button.localToGlobal(button.size.bottomCenter(Offset.zero));
  return showFadingPopup<T>(
    context: context,
    builder: (ctx) => LayoutBuilder(
      builder: (ctx, bounds) {
        final insets = MediaQuery.paddingOf(ctx);
        final width = (bounds.maxWidth - insets.horizontal - 16).clamp(
          0.0,
          maxWidth,
        );
        final left = (anchor.dx - width / 2).clamp(
          insets.left + 8,
          bounds.maxWidth - insets.right - width - 8,
        );
        final top = anchor.dy.clamp(
          insets.top,
          bounds.maxHeight - insets.bottom - 100,
        );
        return Stack(
          children: [
            Positioned(
              top: top,
              left: left,
              width: width,
              child: Material(
                color: Theme.of(ctx).brightness == Brightness.dark
                    ? Colors.black
                    : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                elevation: 6,
                surfaceTintColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        (bounds.maxHeight -
                                top -
                                insets.bottom -
                                MediaQuery.viewInsetsOf(ctx).bottom -
                                22)
                            .clamp(72.0, bounds.maxHeight),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

Widget _disc(
  BuildContext context,
  Widget child,
  bool selected, {
  Color? fill,
}) => Container(
  width: 32,
  height: 32,
  padding: const EdgeInsets.all(1),
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    border: Border.all(
      color: selected
          ? Theme.of(context).colorScheme.primary
          : Colors.transparent,
      width: 1.7,
    ),
  ),
  child: DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: fill,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Center(child: child),
  ),
);

class _ToolTrack extends CustomPainter {
  const _ToolTrack(this.fraction, this.rtl, this.accent, this.inactive);
  final Color accent, inactive;
  final bool rtl;
  final double fraction;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final contrast = accent.computeLuminance() > .179
        ? Colors.black
        : Colors.white;
    final y = size.height / 2;
    final x = 10 + fraction * (size.width - 20);
    final stroke = Paint()
      ..strokeWidth = 17
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(10, y),
      Offset(size.width - 10, y),
      stroke..color = inactive,
    );
    canvas.drawLine(Offset(10, y), Offset(x, y), stroke..color = accent);
    for (var i = 0; i <= 12; i++) {
      final dx = 10 + (size.width - 20) * i / 12;
      canvas.drawCircle(
        Offset(dx, y),
        2,
        Paint()..color = dx <= x ? contrast : accent,
      );
    }
    void bar(double width, Color color) => canvas.drawLine(
      Offset(x, y - 19),
      Offset(x, y + 19),
      stroke
        ..strokeWidth = width
        ..color = color,
    );
    bar(13, contrast);
    bar(5, accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ToolTrack old) =>
      old.fraction != fraction ||
      old.rtl != rtl ||
      old.accent != accent ||
      old.inactive != inactive;
}

const _palette = [
  0xdf4f42,
  0xefa332,
  0xffec63,
  0x60c35d,
  0x317344,
  0x5ec4d7,
  0x4797f4,
  0x1925c4,
  0xeb32bf,
  0x951aba,
  0xa15bc5,
  0x906839,
  0x000000,
  0x999999,
  0xd9d9d9,
  0xffffff,
];

Future<int?> pickTextColor(
  BuildContext context,
  EditorController controller,
  EditorLabel label,
  int selected,
) => showAppDialog<int>(
  rounded: false,
  context: context,
  builder: (ctx) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: _ColorGrid(controller, label, const {}, draftColor: selected),
      ),
    ),
  ),
);

class _ColorGrid extends StatefulWidget {
  const _ColorGrid(this.controller, this.label, this.labels, {this.draftColor});
  final int? draftColor;
  final EditorController controller;
  final EditorLabel label;
  final Map<int, String> labels;
  @override
  State<_ColorGrid> createState() => _ColorGridState();
}

class _ColorGridState extends State<_ColorGrid> {
  int page = 0;
  bool custom = false;
  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final controller = widget.controller;
    final selected = widget.draftColor ?? controller.color;
    if (custom) {
      return CustomColorPicker(
        initial: selected == autoInk ? 0 : selected,
        label: label,
        onBack: () => setState(() => custom = false),
      );
    }
    final recent = {
      if (selected != autoInk) selected,
      ...controller.recentColors,
      ...controller.swatches,
    }.take(6);
    final pages = [
      _palette,
      for (final lightness in [.76, .54, .32])
        [
          for (var i = 0; i < 16; i++)
            HSLColor.fromAHSL(
                  1,
                  i * 22.5,
                  .75,
                  lightness,
                ).toColor().toARGB32() &
                0xffffff,
        ],
    ];
    Widget swatch(int rgb) => IconButton(
      tooltip:
          widget.labels[rgb] ??
          '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}',
      padding: EdgeInsets.zero,
      onPressed: () => Navigator.pop(context, rgb),
      icon: _disc(
        context,
        const SizedBox.shrink(),
        selected == rgb,
        fill: Color(0xff000000 | rgb),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label('Colors', 'צבעים'),
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            if (widget.draftColor != null)
              IconButton(
                tooltip: label('Auto Ink', 'דיו אוטומטי'),
                onPressed: () => Navigator.pop(context, autoInk),
                icon: _disc(
                  context,
                  const SizedBox.square(
                    dimension: 24,
                    child: DecoratedBox(decoration: autoInkDisc),
                  ),
                  selected == autoInk,
                ),
              )
            else
              IconButton(
                tooltip: label('Sample from page', 'דגימת צבע מהדף'),
                icon: const Icon(AppIcons.pipette),
                onPressed: () => Navigator.pop(context, -1),
              ),
            IconButton(
              tooltip: label('Custom color', 'צבע מותאם אישית'),
              icon: const DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: [
                      Colors.red,
                      Colors.yellow,
                      Colors.green,
                      Colors.cyan,
                      Colors.blue,
                      Colors.purple,
                      Colors.red,
                    ],
                  ),
                ),
                child: SizedBox.square(dimension: 26),
              ),
              onPressed: () => setState(() => custom = true),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: label('Recent colors', 'צבעים אחרונים'),
                child: const Icon(AppIcons.clock),
              ),
            ),
            for (final rgb in recent) Expanded(child: swatch(rgb)),
            if (recent.length < 7) Spacer(flex: 7 - recent.length),
          ],
        ),
        const Divider(height: 16),
        SizedBox(
          height: 100,
          child: PageView.builder(
            itemCount: pages.length,
            onPageChanged: (index) => setState(() => page = index),
            itemBuilder: (_, index) => Column(
              children: [
                for (var row = 0; row < 2; row++)
                  Expanded(
                    child: Row(
                      children: [
                        for (final rgb in pages[index].skip(row * 8).take(8))
                          Expanded(child: swatch(rgb)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < pages.length; i++)
              Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.circle,
                  size: 8,
                  color: i == page
                      ? Theme.of(context).colorScheme.onSurface
                      : Colors.grey.shade300,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
