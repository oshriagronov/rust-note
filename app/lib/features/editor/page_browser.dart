import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/artwork_images.dart';
import '../../rendering/ink_path.dart';
import '../../rendering/paper.dart';
import 'editor_controller.dart';
import 'editor_toolbar.dart';

class PageBrowser extends StatelessWidget {
  const PageBrowser({
    required this.controller,
    required this.label,
    required this.onSelect,
    required this.onClose,
    super.key,
  });

  final EditorController controller;
  final EditorLabel label;
  final ValueChanged<int> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainer,
      elevation: 5,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label('Pages', 'עמודים'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: label('Close pages', 'סגירת עמודים'),
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Scrollbar(
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: controller.pageCount,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final id = controller.pageIdAt(index);
                  final number = index + 1;
                  final current = controller.pageNumber == number;
                  return _PageTile(
                    key: ValueKey((
                      id,
                      current ? controller.committed.value : null,
                      controller.paperRevision,
                      current ? controller.paper : null,
                    )),
                    load: () => controller.loadPagePreview!(id),
                    number: number,
                    name: label('Open page $number', 'פתיחת עמוד $number'),
                    unavailable: label(
                      'Preview unavailable',
                      'התצוגה המקדימה לא זמינה',
                    ),
                    current: current,
                    onTap: controller.canReopen ? () => onSelect(number) : null,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PageTile extends StatefulWidget {
  const _PageTile({
    required this.load,
    required this.number,
    required this.name,
    required this.unavailable,
    required this.current,
    required this.onTap,
    super.key,
  });

  final Future<PagePreview> Function() load;
  final int number;
  final String name;
  final String unavailable;
  final bool current;
  final VoidCallback? onTap;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  late final _preview = widget.load();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final outline = widget.current ? colors.primary : colors.outlineVariant;
    return Semantics(
      label: widget.name,
      selected: widget.current,
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            children: [
              FutureBuilder<PagePreview>(
                future: _preview,
                builder: (context, snapshot) {
                  final page = snapshot.data;
                  return AspectRatio(
                    aspectRatio: (page == null ? .75 : page.width / page.height)
                        .clamp(.45, 2.2),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: page != null
                              ? Builder(
                                  builder: (_) {
                                    final marks = page.strokes
                                        .map(InkPath.committed)
                                        .toList();
                                    return ArtworkImages(
                                      marks: marks,
                                      builder: (images) => CustomPaint(
                                        painter: _ThumbnailPainter(
                                          page,
                                          marks,
                                          images,
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : Center(
                                  child: snapshot.hasError
                                      ? Text(
                                          widget.unavailable,
                                          textAlign: TextAlign.center,
                                        )
                                      : const SizedBox.square(
                                          dimension: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                ),
                        ),
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: outline,
                                width: widget.current ? 2 : 1,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 5),
              ExcludeSemantics(
                child: Text(
                  '${widget.number}',
                  style: TextStyle(
                    color: widget.current
                        ? colors.primary
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailPainter extends CustomPainter {
  _ThumbnailPainter(this.page, this.ink, this.images);
  final PagePreview page;
  final List<InkPath> ink;
  final Map<int, ui.Image> images;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = applyBoxFit(
      BoxFit.contain,
      Size(page.width, page.height),
      size,
    ).destination;
    canvas.save();
    canvas.translate(
      (size.width - scale.width) / 2,
      (size.height - scale.height) / 2,
    );
    canvas.scale(scale.width / page.width);
    final bounds = Rect.fromLTWH(0, 0, page.width, page.height);
    canvas.clipRect(bounds);
    paintPaper(canvas, bounds, page.paper);
    for (final stroke in ink) {
      stroke.draw(canvas, images);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailPainter oldDelegate) =>
      oldDelegate.page != page || oldDelegate.images != images;
}
