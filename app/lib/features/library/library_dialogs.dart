import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import 'library_settings.dart';

typedef NameEdit = ({String name, int? color, bool infiniteCanvas});

Future<NameEdit?> notebookTitleDialog(
  BuildContext context, {
  String? initial,
  String suggestedTitle = "",
}) async {
  return showDialog<NameEdit>(
    context: context,
    builder: (context) => _NameDialog(
      title: initial == null
          ? libraryLabel(context, 'New notebook', 'מחברת חדשה')
          : libraryLabel(context, 'Rename notebook', 'שינוי שם המחברת'),
      showLayout: initial == null,
      initial: initial ?? suggestedTitle,
      fieldLabel: libraryLabel(context, 'Notebook title', 'שם המחברת'),
    ),
  );
}

Future<NameEdit?> folderDialog(
  BuildContext context, {
  LibraryFolder? folder,
  required bool nested,
  bool renameOnly = false,
}) => showDialog<NameEdit>(
  context: context,
  builder: (context) => _NameDialog(
    title: renameOnly
        ? libraryLabel(context, 'Rename folder', 'שינוי שם התיקייה')
        : folder != null
        ? libraryLabel(context, 'Edit folder', 'עריכת תיקייה')
        : nested
        ? libraryLabel(context, 'New subfolder', 'תיקיית משנה חדשה')
        : libraryLabel(context, 'New folder', 'תיקייה חדשה'),
    initial: folder?.name ?? '',
    fieldLabel: libraryLabel(context, 'Folder name', 'שם התיקייה'),
    showColor: !renameOnly,
    initialColor: folder?.color,
  ),
);

Future<FolderDeletionMode?> confirmFolderDeletion(
  BuildContext context, {
  required LibraryFolder folder,
  required LibraryFolder? parent,
  required bool hasContents,
}) => showDialog<FolderDeletionMode>(
  context: context,
  builder: (context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    final colors = Theme.of(context).colorScheme;
    final destination = parent == null
        ? label('Unfiled', 'ללא תיקייה')
        : '“${parent.name}”';
    return AlertDialog(
      scrollable: true,
      title: Text(
        label('Delete “${folder.name}”?', 'למחוק את ״${folder.name}״?'),
      ),
      content: hasContents
          ? Text(
              label(
                'Move its notebooks and subfolders to $destination, or delete them with this folder. '
                    'Deleted notebooks can be recovered from Recently deleted.',
                'אפשר להעביר את המחברות ותיקיות המשנה אל $destination או למחוק אותן עם התיקייה. '
                    'אפשר לשחזר מחברות שנמחקו דרך ״נמחקו לאחרונה״.',
              ),
            )
          : null,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('Cancel', 'ביטול')),
        ),
        if (hasContents)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, FolderDeletionMode.moveContentsUp),
            child: Text(
              label('Move contents and delete folder', 'העברה ומחיקת התיקייה'),
            ),
          ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: colors.error),
          onPressed: () => Navigator.pop(
            context,
            hasContents
                ? FolderDeletionMode.deleteContents
                : FolderDeletionMode.moveContentsUp,
          ),
          child: Text(
            hasContents
                ? label('Delete folder and contents', 'מחיקת התיקייה ותכולתה')
                : label('Delete folder', 'מחיקת תיקייה'),
          ),
        ),
      ],
    );
  },
);

Future<({String? folder})?> moveNotebookDialog(
  BuildContext context,
  WorkspaceBook book,
  List<LibraryFolder> folders,
) {
  final byId = {for (final folder in folders) folder.id: folder};
  final paths = <String, String>{};
  String path(LibraryFolder folder) {
    final existing = paths[folder.id];
    if (existing != null) return existing;
    final parent = byId[folder.parentId];
    final value = parent == null
        ? folder.name
        : '${path(parent)} / ${folder.name}';
    paths[folder.id] = value;
    return value;
  }

  final ordered = folders.toList()
    ..sort((a, b) => path(a).toLowerCase().compareTo(path(b).toLowerCase()));
  return showDialog<({String? folder})>(
    context: context,
    builder: (context) {
      String label(String en, String he) => libraryLabel(context, en, he);
      return SimpleDialog(
        title: Text(label('Move notebook', 'העברת מחברת')),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, (folder: null)),
            child: Text(
              label('Unfiled', 'ללא תיקייה'),
              style: book.folderId == null
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
          ),
          for (final folder in ordered)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, (folder: folder.id)),
              child: Text(
                path(folder),
                style: book.folderId == folder.id
                    ? const TextStyle(fontWeight: FontWeight.bold)
                    : null,
              ),
            ),
        ],
      );
    },
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.fieldLabel,
    this.showLayout = false,
    this.showColor = false,
    this.initialColor,
  });

  final String title;
  final String initial;
  final String fieldLabel;
  final bool showLayout;
  final bool showColor;
  final int? initialColor;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  bool _canvas = false;
  late int? _color = widget.initialColor;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    final colors = Theme.of(context).colorScheme;
    final options = <int?, String>{
      null: label('No color', 'ללא צבע'),
      0x7155a6: label('Purple', 'סגול'),
      0x276a96: label('Blue', 'כחול'),
      0x26785e: label('Green', 'ירוק'),
      0x9a511a: label('Orange', 'כתום'),
      if (_color != null &&
          !const {0x7155a6, 0x276a96, 0x26785e, 0x9a511a}.contains(_color))
        _color: label('Current color', 'הצבע הנוכחי'),
    };

    void submit() {
      final name = _name.text.trim();
      if (name.isNotEmpty) {
        Navigator.pop(context, (
          name: name,
          color: _color,
          infiniteCanvas: _canvas,
        ));
      }
    }

    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textInputAction: TextInputAction.done,
            maxLength: 256,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: widget.fieldLabel,
              counterText: '',
            ),
          ),
          if (widget.showLayout)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label('Infinite canvas', 'קנבס אינסופי')),
              subtitle: Text(
                _canvas
                    ? label('One large drawing area', 'משטח כתיבה אחד גדול')
                    : label('Continuous pages', 'עמודים רציפים'),
              ),
              value: _canvas,
              onChanged: (value) => setState(() => _canvas = value),
            ),
          if (widget.showColor) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 4,
              children: [
                for (final entry in options.entries)
                  IconButton(
                    tooltip: entry.value,
                    isSelected: _color == entry.key,
                    onPressed: () => setState(() => _color = entry.key),
                    icon: Icon(
                      entry.key == null ? Icons.block : Icons.circle_outlined,
                      color: entry.key == null
                          ? colors.onSurfaceVariant
                          : Color(0xff000000 | entry.key!),
                    ),
                    selectedIcon: Icon(
                      Icons.check_circle,
                      color: entry.key == null
                          ? colors.onSurfaceVariant
                          : Color(0xff000000 | entry.key!),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('Cancel', 'ביטול')),
        ),
        ValueListenableBuilder(
          valueListenable: _name,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : submit,
            child: Text(
              widget.showLayout || widget.initial.isEmpty
                  ? label('Create', 'יצירה')
                  : label('Save', 'שמירה'),
            ),
          ),
        ),
      ],
    );
  }
}
