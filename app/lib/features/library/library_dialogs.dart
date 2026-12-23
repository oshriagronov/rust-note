import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import 'library_settings.dart';

part 'folder_dialogs.dart';

typedef NameEdit = ({
  String name,
  int? color,
  String? emoji,
  bool infiniteCanvas,
});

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

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.fieldLabel,
    this.showLayout = false,
    this.initialColor,
    this.initialEmoji,
  });

  final String title;
  final String initial;
  final String fieldLabel;
  final bool showLayout;
  final int? initialColor;
  final String? initialEmoji;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  bool _canvas = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    void submit() {
      final name = _name.text.trim();
      if (name.isNotEmpty) {
        Navigator.pop(context, (
          name: name,
          color: widget.initialColor,
          emoji: widget.initialEmoji,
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
