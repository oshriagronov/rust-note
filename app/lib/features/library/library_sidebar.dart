import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import 'library_settings.dart';

enum LibraryFilter { all, recent, favorites, unfiled }

extension FilterLabel on LibraryFilter {
  String label(BuildContext context) => switch (this) {
    LibraryFilter.all => libraryLabel(context, 'All notebooks', 'כל המחברות'),
    LibraryFilter.recent => libraryLabel(context, 'Recent', 'אחרונות'),
    LibraryFilter.favorites => libraryLabel(context, 'Favorites', 'מועדפות'),
    LibraryFilter.unfiled => libraryLabel(context, 'Unfiled', 'ללא תיקייה'),
  };
}

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    required this.search,
    required this.folders,
    required this.filter,
    required this.selectedFolder,
    required this.expanded,
    required this.onFilter,
    required this.onFolder,
    required this.onExpand,
    required this.onEditFolder,
    required this.onNewFolder,
    required this.onSettings,
    required this.onSearchSubmitted,
    required this.enabled,
    super.key,
  });

  final TextEditingController search;
  final List<LibraryFolder> folders;
  final LibraryFilter filter;
  final String? selectedFolder;
  final Set<String> expanded;
  final ValueChanged<LibraryFilter> onFilter;
  final ValueChanged<LibraryFolder> onFolder;
  final ValueChanged<String> onExpand;
  final ValueChanged<LibraryFolder> onEditFolder;
  final ValueChanged<String?> onNewFolder;
  final VoidCallback onSettings;
  final VoidCallback onSearchSubmitted;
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

    Iterable<Widget> rows(String? parent, int depth) sync* {
      for (final folder
          in childrenByParent[parent] ?? const <LibraryFolder>[]) {
        final open = expanded.contains(folder.id);
        final selected = selectedFolder == folder.id;
        yield Padding(
          padding: EdgeInsetsDirectional.only(
            start: (depth * 12).clamp(0, 60).toDouble(),
          ),
          child: ListTile(
            key: ValueKey('folder-${folder.id}'),
            contentPadding: const EdgeInsetsDirectional.only(start: 2),
            minLeadingWidth: 40,
            horizontalTitleGap: 4,
            dense: true,
            selected: selected,
            selectedTileColor: colors.secondaryContainer,
            selectedColor: colors.onSecondaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onTap: enabled ? () => onFolder(folder) : null,
            leading: childrenByParent.containsKey(folder.id)
                ? IconButton(
                    tooltip: open
                        ? label('Collapse folder', 'כיווץ תיקייה')
                        : label('Expand folder', 'הרחבת תיקייה'),
                    onPressed: enabled ? () => onExpand(folder.id) : null,
                    icon: Icon(
                      open ? Icons.expand_more : Icons.chevron_right,
                      textDirection: Directionality.of(context),
                    ),
                  )
                : const SizedBox(width: 40),
            title: Row(
              children: [
                Icon(
                  selected ? Icons.folder_open_outlined : Icons.folder_outlined,
                  size: 20,
                  color: selected
                      ? colors.onSecondaryContainer
                      : colors.onSurfaceVariant,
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
                if (folder.color case final color?)
                  Icon(Icons.circle, size: 8, color: Color(0xff000000 | color)),
              ],
            ),
            trailing: PopupMenuButton<bool>(
              enabled: enabled,
              tooltip: label('Folder options', 'אפשרויות תיקייה'),
              onSelected: (newFolder) {
                if (newFolder) {
                  onNewFolder(folder.id);
                } else {
                  onEditFolder(folder);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: true,
                  child: Text(label('New subfolder', 'תיקיית משנה חדשה')),
                ),
                PopupMenuItem(
                  value: false,
                  child: Text(label('Edit folder', 'עריכת תיקייה')),
                ),
              ],
            ),
          ),
        );
        if (open) yield* rows(folder.id, depth + 1);
      }
    }

    return Material(
      color: colors.surface,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 8),
          child: Column(
            children: [
              ValueListenableBuilder(
                valueListenable: search,
                builder: (context, value, _) => TextField(
                  controller: search,
                  enabled: enabled,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => onSearchSubmitted(),
                  decoration: InputDecoration(
                    labelText: label('Search notebooks', 'חיפוש מחברות'),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: value.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: label('Clear search', 'ניקוי החיפוש'),
                            onPressed: enabled ? search.clear : null,
                            icon: const Icon(Icons.clear),
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  primary: false,
                  children: [
                    for (final location in LibraryFilter.values)
                      ListTile(
                        dense: true,
                        leading: Icon(switch (location) {
                          LibraryFilter.all => Icons.auto_stories_outlined,
                          LibraryFilter.recent => Icons.schedule,
                          LibraryFilter.favorites => Icons.star_outline,
                          LibraryFilter.unfiled => Icons.inbox_outlined,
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
                        tooltip: label('New folder', 'תיקייה חדשה'),
                        onPressed: enabled ? () => onNewFolder(null) : null,
                        icon: const Icon(Icons.create_new_folder_outlined),
                      ),
                    ),
                    ...rows(null, 0),
                  ],
                ),
              ),
              const Divider(height: 12),
              ListTile(
                dense: true,
                leading: const Icon(Icons.settings_outlined),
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
