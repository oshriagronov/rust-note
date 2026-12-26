import 'package:material_ui/material_ui.dart';

/// Occupies the writing surface until the first editable snapshot is ready.
class LoadingPage extends StatefulWidget {
  const LoadingPage({super.key});

  @override
  State<LoadingPage> createState() => _LoadingPageState();
}

class _LoadingPageState extends State<LoadingPage>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
      _sweep.value = .5;
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hebrew = Directionality.of(context) == TextDirection.rtl;
    return Scaffold(
      backgroundColor: dark ? const Color(0xff191919) : const Color(0xffededed),
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              liveRegion: true,
              label: hebrew ? 'פותח מחברת…' : 'Opening notebook…',
              child: RepaintBoundary(
                child: CustomPaint(painter: _PaperPainter(_sweep, dark)),
              ),
            ),
            PositionedDirectional(
              start: 12,
              top: 12,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                elevation: 2,
                shape: const CircleBorder(),
                child: const BackButton(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaperPainter extends CustomPainter {
  _PaperPainter(this.sweep, this.dark) : super(repaint: sweep);

  final Animation<double> sweep;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final paper = dark ? const Color(0xff303030) : const Color(0xfffafafa);
    final highlight = dark ? const Color(0xff424242) : const Color(0xffffffff);
    final rect = Offset.zero & size;
    final y = size.height * (sweep.value * 2 - .5);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [paper, highlight, paper],
        ).createShader(rect.shift(Offset(0, y - size.height / 2))),
    );
    final rule = Paint()
      ..color = dark ? const Color(0x16ffffff) : const Color(0x12000000);
    for (double row = 96; row < size.height; row += 36) {
      canvas.drawLine(Offset(0, row), Offset(size.width, row), rule);
    }
  }

  @override
  bool shouldRepaint(_PaperPainter old) =>
      old.dark != dark || old.sweep != sweep;
}
