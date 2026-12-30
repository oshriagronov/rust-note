import 'dart:math' as math;

import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../rendering/deferred_preview.dart';
import '../../rendering/page_thumbnail.dart';
import 'folder_badge.dart';
import 'notebook_cover.dart';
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
    final folderHeight = math.max(104.0, 80 + textScaler.scale(15) * 1.4);
    final headerHeight = math.max(52.0, textScaler.scale(22) + 16);
    final footerHeight = math.max(40.0, textScaler.scale(18) + 14);
    Widget notebookItem(BuildContext context, int index) {
      final book = notebooks[index];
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
    return CustomScrollView(
      key: PageStorageKey((location, view)),
      slivers: [
        if (childFolders.isNotEmpty)
          SliverPadding(
            padding: padding.copyWith(bottom: notebooks.isEmpty ? 88 : 16),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 180,
                mainAxisExtent: folderHeight,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
              ),
              itemCount: childFolders.length,
              itemBuilder: (context, index) {
                final folder = childFolders[index];
                return _FolderTile(
                  key: ValueKey(('folder', folder.id)),
                  folder: folder,
                  onTap: interactive ? () => onOpenFolder(folder) : null,
                );
              },
            ),
          ),
        if (notebooks.isNotEmpty)
          SliverPadding(
            padding: padding,
            sliver: grid
                ? SliverLayoutBuilder(
                    builder: (context, constraints) {
                      const spacing = 12.0;
                      final width = constraints.crossAxisExtent;
                      final columns = math.max(
                        1,
                        ((width + spacing) / (250 + spacing)).ceil(),
                      );
                      final paperSize =
                          (width - spacing * (columns - 1)) / columns;
                      return SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent:
                              headerHeight + paperSize + footerHeight,
                          crossAxisSpacing: spacing,
                          mainAxisSpacing: spacing,
                        ),
                        itemCount: notebooks.length,
                        itemBuilder: notebookItem,
                      );
                    },
                  )
                : SliverList.separated(
                    itemCount: notebooks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: notebookItem,
                  ),
          ),
      ],
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({required this.folder, this.onTap, super.key});

  final LibraryFolder folder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = folder.color == null
        ? colors.onSurfaceVariant
        : Color(0xff000000 | folder.color!);
    Color tint(double strength) =>
        Color.lerp(colors.surfaceContainerLowest, accent, strength)!;
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: folder.name,
      child: Tooltip(
        message: folder.name,
        excludeFromSemantics: true,
        child: ClipPath(
          clipper: const _FolderOutline(),
          child: Material(
            color: tint(dark ? .52 : .56),
            child: InkWell(
              onTap: onTap,
              child: ExcludeSemantics(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: 8,
                      right: 8,
                      top: 17,
                      bottom: 8,
                      child: Ink(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 22),
                      child: Ink(
                        decoration: BoxDecoration(
                          color: tint(dark ? .24 : .16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: accent.withValues(alpha: .22),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(11),
                          child: Stack(
                            children: [
                              if (folder.emoji case final emoji?)
                                Align(
                                  alignment: Alignment.topLeft,
                                  child: Text(
                                    emoji,
                                    textScaler: TextScaler.noScaling,
                                    style: const TextStyle(
                                      fontFamilyFallback: [
                                        'Apple Color Emoji',
                                        'Noto Color Emoji',
                                      ],
                                      fontSize: 22,
                                      height: 1.2,
                                    ),
                                  ),
                                ),
                              Align(
                                alignment: AlignmentDirectional.bottomStart,
                                child: Text(
                                  folder.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.start,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                        ),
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
  }
}

class _FolderOutline extends CustomClipper<Path> {
  const _FolderOutline();

  @override
  Path getClip(Size size) {
    final w = size.width;
    final h = size.height;
    final tab = w * .35;
    return Path()
      ..moveTo(0, 10)
      ..quadraticBezierTo(0, 0, 10, 0)
      ..lineTo(tab, 0)
      ..cubicTo(tab + 8, 0, tab + 12, 11, tab + 20, 11)
      ..lineTo(w - 10, 11)
      ..quadraticBezierTo(w, 11, w, 21)
      ..lineTo(w, h - 12)
      ..quadraticBezierTo(w, h, w - 12, h)
      ..lineTo(12, h)
      ..quadraticBezierTo(0, h, 0, h - 12)
      ..close();
  }

  @override
  bool shouldReclip(_FolderOutline oldClipper) => false;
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
            style: theme.textTheme.titleSmall,
          ),
        ),
        if (book.favorite)
          SizedBox.square(
            dimension: 18,
            child: FittedBox(
              child: MenuActionIcon(MenuGlyph.unfavorite, colors.secondary),
            ),
          ),
        AppMenuButton<NotebookAction>(
          maxWidth: compactMenuWidth,
          enabled: onAction != null,
          position: PopupMenuPosition.under,
          icon: const Icon(AppIcons.ellipsis),
          tooltip: label('Notebook options', 'אפשרויות מחברת'),
          onSelected: onAction,
          itemBuilder: (_) => [
            menuAction(
              NotebookAction.rename,
              label('Rename', 'שינוי שם'),
              MenuGlyph.rename,
            ),
            menuAction(
              NotebookAction.move,
              label('Move to folder', 'העברה לתיקייה'),
              MenuGlyph.move,
              opensPicker: true,
            ),
            menuAction(
              NotebookAction.favorite,
              book.favorite
                  ? label('Remove from favorites', 'הסרה מהמועדפים')
                  : label('Add to favorites', 'הוספה למועדפים'),
              book.favorite ? MenuGlyph.unfavorite : MenuGlyph.favorite,
            ),
            actionDivider,
            menuAction(
              NotebookAction.delete,
              label('Move to trash', 'העברה לאשפה'),
              MenuGlyph.delete,
              destructive: true,
            ),
          ],
        ),
      ],
    );
    final metadataStyle = theme.textTheme.labelSmall?.copyWith(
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
      builder: (_) {
        final cover = book.cover;
        if (cover != null && (cover.pattern != 0 || cover.photo != null)) {
          return NotebookCoverView(cover: cover);
        }
        final page = _Preview(
          thumbnail: thumbnail(),
          infiniteCanvas: book.infiniteCanvas,
        );
        return cover == null
            ? page
            : NotebookCoverView(cover: cover, page: page);
      },
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .55)),
        borderRadius: BorderRadius.circular(12),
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
