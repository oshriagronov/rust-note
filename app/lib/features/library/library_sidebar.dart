import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import 'folder_badge.dart';
import 'library_settings.dart';

enum _FolderAction { newFolder, edit, rename, move, delete }

enum LibraryFilter { all, recent, favorites }

extension FilterLabel on LibraryFilter {
  String label(BuildContext context) => switch (this) {
    LibraryFilter.all => libraryLabel(context, 'All notebooks', 'כל המחברות'),
    LibraryFilter.recent => libraryLabel(context, 'Recent', 'אחרונות'),
    LibraryFilter.favorites => libraryLabel(context, 'Favorites', 'מועדפות'),
  };
}

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    required this.notebookCounts,
    this.reserveCreateSpace = false,
    required this.folders,
    required this.filter,
    required this.selectedFolder,
    required this.expanded,
    required this.onFilter,
    required this.onFolder,
    required this.onExpansionChanged,
    required this.onEditFolder,
    required this.onRenameFolder,
    required this.onMoveFolder,
    required this.onDeleteFolder,
    required this.onNewFolder,
    required this.onSettings,
    required this.enabled,
    super.key,
  });

  final Map<String, int> notebookCounts;
  final bool reserveCreateSpace;
  final List<LibraryFolder> folders;
  final LibraryFilter filter;
  final String? selectedFolder;
  final Set<String> expanded;
  final ValueChanged<LibraryFilter> onFilter;
  final ValueChanged<LibraryFolder> onFolder;
  final ValueChanged<Set<String>> onExpansionChanged;
  final ValueChanged<LibraryFolder> onEditFolder;
  final ValueChanged<LibraryFolder> onRenameFolder;
  final ValueChanged<LibraryFolder> onMoveFolder;
  final ValueChanged<LibraryFolder> onDeleteFolder;
  final ValueChanged<String?> onNewFolder;
  final VoidCallback onSettings;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final childrenByParent = <String?, List<LibraryFolder>>{};
    for (final folder in folders) {
      (childrenByParent[folder.parentId] ??= []).add(folder);
    }
    for (final children in childrenByParent.values) {
      children.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    }

    void toggle(String id) {
      final next = {...expanded};
      // Reopening a branch reveals only its immediate children.
      void collapse(String parent) {
        next.remove(parent);
        for (final child
            in childrenByParent[parent] ?? const <LibraryFolder>[]) {
          collapse(child.id);
        }
      }

      if (!next.add(id)) collapse(id);
      onExpansionChanged(next);
    }

    Future<void> showActions(
      BuildContext rowContext,
      LibraryFolder folder,
    ) async {
      final action = await showAppMenu<_FolderAction>(
        context: rowContext,
        maxWidth: wideMenuWidth,
        items: [
          menuAction(
            _FolderAction.newFolder,
            label('Create folder', 'יצירת תיקייה'),
            MenuGlyph.createFolder,
          ),
          actionDivider,
          menuAction(
            _FolderAction.edit,
            label('Edit', 'עריכה'),
            MenuGlyph.edit,
          ),
          menuAction(
            _FolderAction.rename,
            label('Rename', 'שינוי שם'),
            MenuGlyph.rename,
          ),
          menuAction(
            _FolderAction.move,
            label('Move folder', 'העברת תיקייה'),
            MenuGlyph.move,
            opensPicker: true,
          ),
          actionDivider,
          menuAction(
            _FolderAction.delete,
            label('Delete', 'מחיקה'),
            MenuGlyph.delete,
            destructive: true,
          ),
        ],
      );
      if (!rowContext.mounted) return;
      switch (action) {
        case _FolderAction.newFolder:
          onNewFolder(folder.id);
        case _FolderAction.edit:
          onEditFolder(folder);
        case _FolderAction.rename:
          onRenameFolder(folder);
        case _FolderAction.move:
          onMoveFolder(folder);
        case _FolderAction.delete:
          onDeleteFolder(folder);
        case null:
          return;
      }
    }

    Iterable<Widget> rows(String? parent, int depth) sync* {
      for (final folder
          in childrenByParent[parent] ?? const <LibraryFolder>[]) {
        final open = expanded.contains(folder.id);
        final selected = selectedFolder == folder.id;
        final count = MaterialLocalizations.of(context)
            .formatDecimal(notebookCounts[folder.id] ?? 0);
        yield Padding(
          padding: EdgeInsetsDirectional.only(
            start: (depth * 12).clamp(0, 60).toDouble(),
          ),
          child: Builder(
            // Let the pointer finish before pushing a route, so the next
            // long press can immediately reopen the same folder's menu.
            builder: (rowContext) => GestureDetector(
              onLongPressEnd: enabled
                  ? (_) => showActions(rowContext, folder)
                  : null,
              child: ListTile(
                key: ValueKey('folder-${folder.id}'),
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 10,
                  end: 2,
                ),
                minLeadingWidth: 24,
                horizontalTitleGap: 4,
                dense: true,
                selected: selected,
                selectedTileColor: colors.secondaryContainer,
                selectedColor: colors.onSecondaryContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                onTap: enabled ? () => onFolder(folder) : null,
                title: Row(
                  children: [
                    ExcludeSemantics(
                      child: FolderBadge(
                        folder: folder,
                        diameter: 22,
                        sidebar: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: selected
                            ? const TextStyle(fontWeight: FontWeight.w600)
                            : null,
                      ),
                    ),
                  ],
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((notebookCounts[folder.id] ?? 0) > 0)
                      Text(
                        count,
                        semanticsLabel: label(
                          '$count notebooks',
                          '$count מחברות',
                        ),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: selected
                              ? colors.onSecondaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    if (childrenByParent.containsKey(folder.id))
                      IconButton(
                        tooltip: open
                            ? label('Collapse folder', 'כיווץ תיקייה')
                            : label('Expand folder', 'הרחבת תיקייה'),
                        onPressed: enabled ? () => toggle(folder.id) : null,
                        icon: Icon(
                          open ? AppIcons.chevronDown : AppIcons.chevronRight,
                          textDirection: Directionality.of(context),
                        ),
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
              ),
            ),
          ),
        );
        if (open) yield* rows(folder.id, depth + 1);
      }
    }

    return Material(
      color: colors.surfaceContainerLow,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 8),
          child: Column(
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Text(
                    'Rust Note',
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  primary: false,
                  children: [
                    for (final location in LibraryFilter.values)
                      ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        selectedTileColor: colors.secondaryContainer,
                        selectedColor: colors.onSecondaryContainer,
                        leading: Icon(switch (location) {
                          LibraryFilter.all => AppIcons.bookOpen,
                          LibraryFilter.recent => AppIcons.history,
                          LibraryFilter.favorites => AppIcons.star,
                        }),
                        title: Text(location.label(context)),
                        selected: selectedFolder == null && filter == location,
                        onTap: enabled ? () => onFilter(location) : null,
                      ),
                    const Divider(height: 22),
                    ListTile(
                      dense: true,
                      title: Text(
                        label('Folders', 'תיקיות'),
                        style: theme.textTheme.titleSmall,
                      ),
                      trailing: IconButton(
                        tooltip: label('Create folder', 'יצירת תיקייה'),
                        onPressed: enabled ? () => onNewFolder(null) : null,
                        icon: const Icon(AppIcons.plus),
                      ),
                    ),
                    ...rows(null, 0),
                  ],
                ),
              ),
              const Divider(height: 12),
              ListTile(
                dense: true,
                // The create button stays at the physical right in Hebrew.
                contentPadding: reserveCreateSpace
                    ? const EdgeInsetsDirectional.only(start: 80, end: 8)
                    : null,
                leading: const Icon(AppIcons.settings),
                title: Text(label('Settings', 'הגדרות')),
                onTap: enabled ? onSettings : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
