import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/ink_path.dart';
import 'library_settings.dart';

enum NotebookAction { favorite, move, rename }

class NotebookGallery extends StatelessWidget {
  const NotebookGallery({
    required this.notebooks,
    required this.view,
    required this.thumbnail,
    required this.onOpen,
    required this.onAction,
    required this.interactive,
    required this.location,
    super.key,
  });

  final List<WorkspaceBook> notebooks;
  final NotebookView view;
  final Future<NotebookThumbnail> Function(WorkspaceBook) thumbnail;
  final ValueChanged<WorkspaceBook> onOpen;
  final void Function(WorkspaceBook, NotebookAction) onAction;
  final bool interactive;
  final String location;

  @override
  Widget build(BuildContext context) {
    final grid = view == NotebookView.grid;
    Widget item(BuildContext context, int index) {
      final book = notebooks[index];
      return _NotebookTile(
        key: ValueKey(book.id),
        book: book,
        grid: grid,
        thumbnail: thumbnail(book),
        onOpen: interactive ? () => onOpen(book) : null,
        onAction: interactive ? (action) => onAction(book, action) : null,
      );
    }

    // Let the last notebook scroll clear of the floating create button.
    const padding = EdgeInsetsDirectional.fromSTEB(20, 8, 20, 88);
    return grid
        ? GridView.builder(
            key: PageStorageKey((location, view)),
            padding: padding,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 250,
              mainAxisExtent: 234,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: notebooks.length,
            itemBuilder: item,
          )
        : ListView.separated(
            key: PageStorageKey((location, view)),
            padding: padding,
            itemCount: notebooks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: item,
          );
  }
}

class _NotebookTile extends StatelessWidget {
  const _NotebookTile({
    required this.book,
    required this.grid,
    required this.thumbnail,
    this.onOpen,
    this.onAction,
    super.key,
  });

  final WorkspaceBook book;
  final bool grid;
  final Future<NotebookThumbnail> thumbnail;
  final VoidCallback? onOpen;
  final ValueChanged<NotebookAction>? onAction;

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final details = Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              Text(
                book.pageCount == 1
                    ? label('1 page', 'עמוד אחד')
                    : label(
                        '${book.pageCount} pages',
                        '${book.pageCount} עמודים',
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (book.favorite)
          Icon(Icons.star_rounded, size: 18, color: colors.primary),
        PopupMenuButton<NotebookAction>(
          enabled: onAction != null,
          tooltip: label('Notebook options', 'אפשרויות מחברת'),
          onSelected: onAction,
          itemBuilder: (_) => [
            PopupMenuItem(
              value: NotebookAction.favorite,
              child: Text(
                book.favorite
                    ? label('Remove from favorites', 'הסרה מהמועדפים')
                    : label('Add to favorites', 'הוספה למועדפים'),
              ),
            ),
            PopupMenuItem(
              value: NotebookAction.move,
              child: Text(label('Move notebook', 'העברת מחברת')),
            ),
            PopupMenuItem(
              value: NotebookAction.rename,
              child: Text(label('Rename notebook', 'שינוי שם המחברת')),
            ),
          ],
        ),
      ],
    );
    final preview = _Preview(thumbnail: thumbnail);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 6, 8),
          child: grid
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: preview),
                    details,
                  ],
                )
              : Row(
                  children: [
                    SizedBox(width: 55, height: 60, child: preview),
                    const SizedBox(width: 12),
                    Expanded(child: details),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.thumbnail});

  final Future<NotebookThumbnail> thumbnail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(9),
        ),
        child: FutureBuilder(
          future: thumbnail,
          builder: (context, snapshot) {
            final preview = snapshot.data;
            // A blank page also gives unloaded thumbnails their final book shape.
            return Padding(
              padding: const EdgeInsets.all(5),
              child: Center(
                child: AspectRatio(
                  aspectRatio: preview == null
                      ? 0.75
                      : preview.width / preview.height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xfffffefa),
                      border: Border.all(color: colors.outlineVariant),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: preview == null || preview.strokes.isEmpty
                        ? null
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: CustomPaint(painter: _ThumbnailInk(preview)),
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ThumbnailInk extends CustomPainter {
  _ThumbnailInk(this.preview)
    : strokes = preview.strokes.map(InkPath.committed).toList();

  final NotebookThumbnail preview;
  final List<InkPath> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / preview.width, size.height / preview.height);
    for (final stroke in strokes) {
      canvas.drawPath(stroke.path, stroke.paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailInk oldDelegate) =>
      oldDelegate.preview != preview;
}
