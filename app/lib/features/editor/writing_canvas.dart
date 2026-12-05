import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'editor_controller.dart';

const writingSurfaceKey = ValueKey('writing-surface');

class WritingCanvas extends StatelessWidget {
  const WritingCanvas({
    required this.controller,
    required this.accessibilityLabel,
    super.key,
  });

  final EditorController controller;
  final String accessibilityLabel;

  @override
  Widget build(BuildContext context) {
    final pageSize = controller.page.size;
    return LayoutBuilder(
      builder: (context, bounds) {
        final surface = applyBoxFit(
          BoxFit.contain,
          pageSize,
          bounds.biggest,
        ).destination;
        if (surface.isEmpty) return const SizedBox.shrink();

        return Center(
          child: SizedBox.fromSize(
            size: surface,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xfffffefa),
                borderRadius: BorderRadius.circular(3),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    offset: const Offset(0, 6),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: Semantics(
                label: accessibilityLabel,
                child: Listener(
                  key: writingSurfaceKey,
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => controller.start(event, surface),
                  onPointerMove: (event) => controller.move(event, surface),
                  onPointerUp: (event) => controller.end(event, surface),
                  onPointerCancel: controller.cancel,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (controller.paper != PagePaper.blank)
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: _PaperPainter(
                                controller.paper,
                                pageSize,
                              ),
                            ),
                          ),
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: _InkPainter(
                              controller.committed,
                              pageSize,
                            ),
                          ),
                        ),
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: _InkPainter(controller.preview, pageSize),
                            willChange: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.ink, this.pageSize) : super(repaint: ink);

  final ValueListenable<List<InkPath>> ink;
  final Size pageSize;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / pageSize.width, size.height / pageSize.height);
    for (final stroke in ink.value) {
      canvas.drawPath(stroke.path, stroke.paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.pageSize != pageSize;
}

class _PaperPainter extends CustomPainter {
  _PaperPainter(this.paper, this.pageSize);

  final PagePaper paper;
  final Size pageSize;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / pageSize.width, size.height / pageSize.height);
    final line = Paint()
      ..color = const Color(0xffd8dde9)
      ..strokeWidth = 0.9;
    const spacing = 32.0;
    for (var y = spacing; y < pageSize.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(pageSize.width, y), line);
    }
    if (paper == PagePaper.grid) {
      for (var x = spacing; x < pageSize.width; x += spacing) {
        canvas.drawLine(Offset(x, 0), Offset(x, pageSize.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) =>
      oldDelegate.paper != paper || oldDelegate.pageSize != pageSize;
}
