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
  bool custom = false;
  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final controller = widget.controller;
    if (custom) {
      return _CustomColor(
        initial: controller.color,
        label: label,
        onBack: () => setState(() => custom = false),
      );
    }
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
        context,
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
              onPressed: () => setState(() => custom = true),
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

class _CustomColor extends StatefulWidget {
  const _CustomColor({
    required this.initial,
    required this.label,
    required this.onBack,
  });
  final int initial;
  final EditorLabel label;
  final VoidCallback onBack;
  @override
  State<_CustomColor> createState() => _CustomColorState();
}

class _CustomColorState extends State<_CustomColor> {
  late HSVColor hsv = HSVColor.fromColor(Color(0xff000000 | widget.initial));
  late final hex = TextEditingController(text: _digits);
  bool valid = true;
  String get _digits => (hsv.toColor().toARGB32() & 0xffffff)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void _change(HSVColor color) {
    setState(() {
      hsv = color;
      valid = true;
      hex.text = _digits;
    });
  }

  void _enter(String text) {
    final digits = text.trim();
    setState(() {
      valid = RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(digits);
      if (valid) {
        hsv = HSVColor.fromColor(
          Color(0xff000000 | int.parse(digits, radix: 16)),
        );
      }
    });
  }

  void _confirm() {
    if (valid) Navigator.pop(context, hsv.toColor().toARGB32() & 0xffffff);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: label('Back to colors', 'חזרה לצבעים'),
              onPressed: widget.onBack,
              icon: const Icon(Icons.arrow_back_ios_new, size: 18),
            ),
            const Spacer(),
            Flexible(
              flex: 2,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 124),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: TextField(
                    controller: hex,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'^#')),
                    ],
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      prefixText: '# ',
                      hintText: 'RRGGBB',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 10,
                      ),
                      errorText: valid ? null : 'RRGGBB',
                    ),
                    onChanged: _enter,
                    onSubmitted: (_) => _confirm(),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: hsv.toColor(),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
            ),
            IconButton(
              tooltip: label('Use color', 'אישור צבע'),
              onPressed: valid ? _confirm : null,
              icon: const Icon(Icons.check, size: 28),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              _ColorSurface(
                label: label('Saturation and brightness', 'רוויה ובהירות'),
                position: Offset(hsv.saturation, 1 - hsv.value),
                onPick: (p) =>
                    _change(hsv.withSaturation(p.dx).withValue(1 - p.dy)),
                child: AspectRatio(
                  aspectRatio: 2.4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white,
                          hsv.withSaturation(1).withValue(1).toColor(),
                        ],
                      ),
                    ),
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _ColorSurface(
                label: label('Hue', 'גוון'),
                position: Offset(hsv.hue / 360, .5),
                onPick: (p) => _change(hsv.withHue(p.dx * 360)),
                hue: true,
                child: const SizedBox(
                  height: 44,
                  child: Center(
                    child: SizedBox(
                      height: 9,
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.all(Radius.circular(5)),
                          gradient: LinearGradient(
                            colors: [
                              Color(0xffff0000),
                              Color(0xffffff00),
                              Color(0xff00ff00),
                              Color(0xff00ffff),
                              Color(0xff0000ff),
                              Color(0xffff00ff),
                              Color(0xffff0000),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorSurface extends StatelessWidget {
  const _ColorSurface({
    required this.label,
    required this.position,
    required this.onPick,
    required this.child,
    this.hue = false,
  });
  final String label;
  final Offset position;
  final ValueChanged<Offset> onPick;
  final Widget child;
  final bool hue;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, bounds) {
      final width = bounds.maxWidth;
      final height = hue ? 44.0 : width / 2.4;
      void select(Offset point) => onPick(
        Offset((point.dx / width).clamp(0, 1), (point.dy / height).clamp(0, 1)),
      );
      final diameter = hue ? 28.0 : 26.0;
      return Semantics(
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (event) => select(event.localPosition),
          onPanUpdate: (event) => select(event.localPosition),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(8), child: child),
              Positioned(
                left: position.dx * width - diameter / 2,
                top: position.dy * height - diameter / 2,
                child: Container(
                  width: diameter,
                  height: diameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: hue ? Colors.white : null,
                    border: Border.all(color: Colors.white, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 6,
                        blurStyle: BlurStyle.outer,
                      ),
                    ],
                  ),
                  child: hue
                      ? Center(
                          child: Icon(
                            Icons.circle,
                            size: 9,
                            color: HSVColor.fromAHSV(
                              1,
                              position.dx * 360,
                              1,
                              1,
                            ).toColor(),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
