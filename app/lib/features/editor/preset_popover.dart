part of 'editor_toolbar.dart';

const _blue = Color(0xff4576ff);

Future<T?> _popover<T>(BuildContext context, Widget child) {
  final button = context.findRenderObject()! as RenderBox;
  final anchor = button.localToGlobal(button.size.bottomCenter(Offset.zero));
  return showDialog<T>(
    context: context,
    barrierColor: Colors.transparent,
    useSafeArea: false,
    builder: (ctx) => LayoutBuilder(
      builder: (ctx, bounds) {
        final insets = MediaQuery.paddingOf(ctx);
        final width = (bounds.maxWidth - insets.horizontal - 16).clamp(
          0.0,
          440.0,
        );
        final left = (anchor.dx - width / 2).clamp(
          insets.left + 8,
          bounds.maxWidth - insets.right - width - 8,
        );
        final top = anchor.dy.clamp(
          insets.top,
          bounds.maxHeight - insets.bottom - 100,
        );
        final surface = Theme.of(ctx).colorScheme.surface;
        return Stack(
          children: [
            Positioned(
              top: top,
              left: left,
              width: width,
              child: Column(
                children: [
                  SizedBox(
                    height: 14,
                    width: width,
                    child: CustomPaint(
                      painter: _Arrow(
                        (anchor.dx - left).clamp(28, width - 28),
                        surface,
                      ),
                    ),
                  ),
                  Material(
                    color: surface,
                    elevation: 12,
                    shadowColor: Colors.black38,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: bounds.maxHeight - top - insets.bottom - 22,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: child,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _Arrow extends CustomPainter {
  const _Arrow(this.x, this.color);
  final double x;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(x - 14, 15)
        ..lineTo(x, 0)
        ..lineTo(x + 14, 15)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Arrow old) => x != old.x || color != old.color;
}

Widget _disc(Widget child, bool selected, {Color? fill}) => Container(
  width: 32,
  height: 32,
  padding: const EdgeInsets.all(1),
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    border: Border.all(
      color: selected ? _blue : Colors.transparent,
      width: 1.7,
    ),
  ),
  child: DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: fill,
      border: Border.all(color: const Color(0x22000000)),
    ),
    child: Center(child: child),
  ),
);

class _WidthTrack extends CustomPainter {
  const _WidthTrack(this.fraction, this.rtl);
  final bool rtl;
  final double fraction;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final y = size.height / 2;
    final x = 10 + fraction * (size.width - 20);
    final stroke = Paint()
      ..strokeWidth = 17
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(10, y),
      Offset(size.width - 10, y),
      stroke..color = const Color(0xffecf1ff),
    );
    canvas.drawLine(Offset(10, y), Offset(x, y), stroke..color = _blue);
    for (var i = 0; i <= 12; i++) {
      final dx = 10 + (size.width - 20) * i / 12;
      canvas.drawCircle(
        Offset(dx, y),
        2,
        Paint()..color = dx <= x ? Colors.white : _blue,
      );
    }
    void bar(double width, Color color) => canvas.drawLine(
      Offset(x, y - 19),
      Offset(x, y + 19),
      stroke
        ..strokeWidth = width
        ..color = color,
    );
    bar(13, Colors.white);
    bar(5, _blue);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WidthTrack old) =>
      old.fraction != fraction || old.rtl != rtl;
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

class _ColorGrid extends StatefulWidget {
  const _ColorGrid(this.controller, this.label, this.labels);
  final EditorController controller;
  final EditorLabel label;
  final Map<int, String> labels;
  @override
  State<_ColorGrid> createState() => _ColorGridState();
}

class _ColorGridState extends State<_ColorGrid> {
  int page = 0;
  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final controller = widget.controller;
    final recent = {
      controller.color,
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
        const SizedBox.shrink(),
        controller.color == rgb,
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
            IconButton(
              tooltip: label('Sample from page', 'דגימת צבע מהדף'),
              icon: const Icon(Icons.colorize),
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
              onPressed: () => Navigator.pop(context, -2),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: label('Recent colors', 'צבעים אחרונים'),
                child: const Icon(Icons.schedule),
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
