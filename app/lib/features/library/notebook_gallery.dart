import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../rendering/deferred_preview.dart';
import '../../rendering/page_thumbnail.dart';
import 'folder_badge.dart';
import 'library_settings.dart';

enum NotebookAction { favorite, move, rename, delete }

class NotebookGallery extends StatelessWidget {
  const NotebookGallery({
    required this.notebooks,
    required this.folders,
    required this.childFolders,
    required this.onOpenFolder,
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
  final List<LibraryFolder> childFolders;
  final ValueChanged<LibraryFolder> onOpenFolder;
  final NotebookView view;
  final Future<NotebookThumbnail> Function(WorkspaceBook) thumbnail;
  final ValueChanged<WorkspaceBook> onOpen;
  final void Function(WorkspaceBook, NotebookAction) onAction;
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
      if (index < childFolders.length) {
        final folder = childFolders[index];
        return InkWell(
          key: ValueKey(('folder', folder.id)),
          onTap: interactive ? () => onOpenFolder(folder) : null,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: CustomPaint(
                painter: _FolderOutline(
                  Theme.of(context).colorScheme.onSurface,
                ),
                child: SizedBox.square(
                  dimension: grid ? 192 : 88,
                  child: Align(
                    alignment: const Alignment(0, 0.125),
                    child: FolderBadge(
                      folder: folder,
                      diameter: grid ? 60 : 30,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      final book = notebooks[index - childFolders.length];
      return _NotebookTile(
        key: ValueKey(book.id),
        book: book,
        folder: foldersById[book.folderId],
        grid: grid,
        headerHeight: headerHeight,
        footerHeight: footerHeight,
        thumbnail: () => thumbnail(book),
        onOpen: interactive ? () => onOpen(book) : null,
        onAction: interactive ? (action) => onAction(book, action) : null,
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
                itemCount: childFolders.length + notebooks.length,
                itemBuilder: item,
              );
            },
          )
        : ListView.separated(
            key: PageStorageKey((location, view)),
            padding: padding,
            itemCount: childFolders.length + notebooks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: item,
          );
  }
}

class _FolderOutline extends CustomPainter {
  const _FolderOutline(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Use a 24-unit icon canvas so the outline scales with the folder.
    canvas.scale(size.width / 24, size.height / 24);
    final outline = Path()
      ..moveTo(4, 4)
      ..lineTo(10, 4)
      ..lineTo(12, 6)
      ..lineTo(20, 6)
      ..quadraticBezierTo(22, 6, 22, 8)
      ..lineTo(22, 18)
      ..quadraticBezierTo(22, 20, 20, 20)
      ..lineTo(4, 20)
      ..quadraticBezierTo(2, 20, 2, 18)
      ..lineTo(2, 6)
      ..quadraticBezierTo(2, 4, 4, 4)
      ..close();
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_FolderOutline oldDelegate) => color != oldDelegate.color;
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
  final Future<NotebookThumbnail> Function() thumbnail;
  final VoidCallback? onOpen;
  final ValueChanged<NotebookAction>? onAction;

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
        AppMenuButton<NotebookAction>(
          enabled: onAction != null,
          position: PopupMenuPosition.under,
          icon: const Icon(Icons.more_horiz_rounded),
          tooltip: label('Notebook options', 'אפשרויות מחברת'),
          onSelected: onAction,
          itemBuilder: (_) => [
            popupAction(
              NotebookAction.favorite,
              book.favorite
                  ? label('Remove from favorites', 'הסרה מהמועדפים')
                  : label('Add to favorites', 'הוספה למועדפים'),
            ),
            popupAction(
              NotebookAction.move,
              label('Move notebook', 'העברת מחברת'),
            ),
            popupAction(
              NotebookAction.rename,
              label('Rename notebook', 'שינוי שם המחברת'),
            ),
            popupDivider,
            popupAction(
              NotebookAction.delete,
              label('Delete notebook', 'מחיקת מחברת'),
            ),
          ],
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
    final preview = DeferredPreview(
      builder: (_) =>
          _Preview(thumbnail: thumbnail(), infiniteCanvas: book.infiniteCanvas),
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
            if (preview == null) {
              return const SizedBox.expand();
            }
            return PageThumbnail(
              size: Size(preview.width, preview.height),
              strokes: preview.strokes,
              paper: preview.paper,
              paperRgb: preview.paperRgb,
              infiniteCanvas: infiniteCanvas,
            );
          },
        ),
      ),
    );
  }
}
