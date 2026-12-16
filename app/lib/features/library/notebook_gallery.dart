import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../rendering/artwork_images.dart';
import '../../rendering/ink_path.dart';
import 'folder_badge.dart';
import 'library_settings.dart';

enum NotebookAction { favorite, move, rename, backup, delete }

class NotebookGallery extends StatelessWidget {
  const NotebookGallery({
    required this.notebooks,
    required this.folders,
    required this.view,
    required this.thumbnail,
    required this.onOpen,
    required this.onAction,
    required this.interactive,
    required this.location,
    super.key,
  });

  final List<WorkspaceBook> notebooks;
  final List<LibraryFolder> folders;
  final NotebookView view;
  final Future<NotebookThumbnail> Function(WorkspaceBook) thumbnail;
  final ValueChanged<WorkspaceBook> onOpen;
  final void Function(WorkspaceBook, NotebookAction, Rect) onAction;
  final bool interactive;
  final String location;

  @override
  Widget build(BuildContext context) {
    final grid = view == NotebookView.grid;
    final foldersById = {for (final folder in folders) folder.id: folder};
    final textScaler = MediaQuery.textScalerOf(context);
    final headerHeight = math.max(52.0, textScaler.scale(22) + 16);
    final footerHeight = math.max(40.0, textScaler.scale(18) + 14);
    Widget item(BuildContext context, int index) {
      final book = notebooks[index];
      return _NotebookTile(
        key: ValueKey(book.id),
        book: book,
        folder: foldersById[book.folderId],
        grid: grid,
        headerHeight: headerHeight,
        footerHeight: footerHeight,
        thumbnail: thumbnail(book),
        onOpen: interactive ? () => onOpen(book) : null,
        onAction: interactive
            ? (action, origin) => onAction(book, action, origin)
            : null,
      );
    }

    // Let the last notebook scroll clear of the floating create button.
    const padding = EdgeInsetsDirectional.fromSTEB(20, 8, 20, 88);
    return grid
        ? LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 12.0;
              final availableWidth = math.max(
                0.0,
                constraints.maxWidth - padding.horizontal,
              );
              final columns = math.max(
                1,
                ((availableWidth + spacing) / (250 + spacing)).ceil(),
              );
              final paperSize =
                  (availableWidth - spacing * (columns - 1)) / columns;
              return GridView.builder(
                key: PageStorageKey((location, view)),
                padding: padding,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: headerHeight + paperSize + footerHeight,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: spacing,
                ),
                itemCount: notebooks.length,
                itemBuilder: item,
              );
            },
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
    required this.folder,
    required this.grid,
    required this.headerHeight,
    required this.footerHeight,
    required this.thumbnail,
    this.onOpen,
    this.onAction,
    super.key,
  });

  final WorkspaceBook book;
  final LibraryFolder? folder;
  final bool grid;
  final double headerHeight;
  final double footerHeight;
  final Future<NotebookThumbnail> thumbnail;
  final VoidCallback? onOpen;
  final void Function(NotebookAction, Rect)? onAction;

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = Row(
      children: [
        Expanded(
          child: Text(
            book.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (book.favorite)
          Icon(Icons.star_rounded, size: 18, color: colors.primary),
        Builder(
          builder: (menuContext) => PopupMenuButton<NotebookAction>(
            enabled: onAction != null,
            position: PopupMenuPosition.under,
            icon: const Icon(Icons.more_horiz_rounded),
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: colors.outlineVariant.withValues(alpha: .5),
              ),
            ),
            tooltip: label('Notebook options', 'אפשרויות מחברת'),
            onSelected: (action) {
              final box = menuContext.findRenderObject() as RenderBox;
              onAction?.call(action, box.localToGlobal(Offset.zero) & box.size);
            },
            itemBuilder: (_) => [
              for (final (action, icon, name) in [
                (
                  NotebookAction.favorite,
                  book.favorite
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  book.favorite
                      ? label('Remove from favorites', 'הסרה מהמועדפים')
                      : label('Add to favorites', 'הוספה למועדפים'),
                ),
                (
                  NotebookAction.move,
                  Icons.drive_file_move_outline,
                  label('Move notebook', 'העברת מחברת'),
                ),
                (
                  NotebookAction.rename,
                  Icons.edit_outlined,
                  label('Rename notebook', 'שינוי שם המחברת'),
                ),
                (
                  NotebookAction.backup,
                  Icons.file_download_outlined,
                  label('Export notebook backup', 'ייצוא גיבוי מחברת'),
                ),
                (
                  NotebookAction.delete,
                  Icons.delete_outline,
                  label('Delete notebook', 'מחיקת מחברת'),
                ),
              ]) ...[
                if (action == NotebookAction.backup) const PopupMenuDivider(),
                PopupMenuItem(
                  value: action,
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 21,
                        color: action == NotebookAction.delete
                            ? colors.error
                            : colors.primary,
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(name)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final metadataStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final subtitle = book.infiniteCanvas
        ? label('Infinite canvas', 'קנבס אינסופי')
        : grid
        ? MaterialLocalizations.of(context).formatShortDate(
            DateTime.fromMillisecondsSinceEpoch(book.modifiedMs.toInt()),
          )
        : book.pageCount == 1
        ? label('1 page', 'עמוד אחד')
        : label('${book.pageCount} pages', '${book.pageCount} עמודים');
    final metadata = Row(
      children: [
        Expanded(
          child: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metadataStyle,
          ),
        ),
        if (folder case final folder?)
          FolderBadge(
            folder: folder,
            key: const ValueKey('notebook-folder-label'),
          ),
      ],
    );
    final preview = _Preview(
      thumbnail: thumbnail,
      infiniteCanvas: book.infiniteCanvas,
    );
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
        child: grid
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: headerHeight,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 12,
                        end: 4,
                      ),
                      child: title,
                    ),
                  ),
                  Expanded(child: preview),
                  SizedBox(
                    height: footerHeight,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 12,
                      ),
                      child: metadata,
                    ),
                  ),
                ],
              )
            : Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 6, 8),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 56,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: preview,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [title, metadata],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.thumbnail, required this.infiniteCanvas});
  final bool infiniteCanvas;

  final Future<NotebookThumbnail> thumbnail;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ColoredBox(
        key: const ValueKey('notebook-paper-preview'),
        color: const Color(0xfffffefa),
        child: FutureBuilder(
          future: thumbnail,
          builder: (context, snapshot) {
            final preview = snapshot.data;
            if (preview == null ||
                preview.strokes.isEmpty && preview.paperRgb == null) {
              return const SizedBox.expand();
            }
            final marks = preview.strokes.map(InkPath.committed).toList();
            return ArtworkImages(
              key: ObjectKey(preview),
              marks: marks,
              builder: (images) => CustomPaint(
                painter: _ThumbnailInk(preview, marks, images, infiniteCanvas),
                child: const SizedBox.expand(),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ThumbnailInk extends CustomPainter {
  _ThumbnailInk(this.preview, this.strokes, this.images, this.infiniteCanvas);
  final bool infiniteCanvas;

  final NotebookThumbnail preview;
  final List<InkPath> strokes;
  final Map<int, ui.Image> images;

  @override
  void paint(Canvas canvas, Size size) {
    if (preview.paperRgb case final rgb?) {
      canvas.drawColor(Color(0xff000000 | rgb), BlendMode.srcOver);
    }
    if (strokes.isEmpty) return;
    final area = infiniteCanvas
        ? strokes
              .map((mark) => mark.bounds)
              .reduce((a, b) => a.expandToInclude(b))
              .inflate(48)
        : Rect.fromLTWH(0, 0, preview.width, preview.height);
    final scale = math.min(size.width / area.width, size.height / area.height);
    canvas.save();
    canvas.translate(
      size.width / 2 - area.center.dx * scale,
      size.height / 2 - area.center.dy * scale,
    );
    canvas.scale(scale);
    for (final stroke in strokes) {
      stroke.draw(canvas, images);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailInk oldDelegate) =>
      oldDelegate.preview != preview || oldDelegate.images != images;
}
