part of 'library_dialogs.dart';

const _palette = [
  0xa50949,
  0xba084c,
  0xe70c54,
  0xef5284,
  0xf481a7,
  0xbd1516,
  0xcd2020,
  0xdd4232,
  0xe26365,
  0xee9293,
  0xef6000,
  0xf37100,
  0xff9000,
  0xffaf41,
  0xffc875,
  0xf99e13,
  0xfbbb19,
  0xffeb30,
  0xfff074,
  0xfff496,
  0x1c7125,
  0x278232,
  0x3da545,
  0x72c077,
  0x9bd09f,
  0x005b4e,
  0x006a5d,
  0x007d70,
  0x3fac9f,
  0x74c6be,
  0x007681,
  0x008b9b,
  0x00b4cd,
  0x40c9d9,
  0x74dbe6,
  0x0b57b8,
  0x0c69cd,
  0x107de2,
  0x138bf3,
  0x57acf5,
  0x172584,
  0x202f95,
  0x3041ad,
  0x6c79c3,
  0x959fd5,
  0x33188f,
  0x451e9f,
  0x592aaf,
  0x7155a6,
  0xac96d6,
  0x600c8a,
  0x751093,
  0x94179e,
  0xb458be,
  0xcb8bd1,
  0x40251e,
  0x503129,
  0x6c473a,
  0x977c71,
  0xb5a29b,
  0x26383f,
  0x354c56,
  0x507180,
  0x859ca6,
  0xa7b8bf,
];

class _FolderPanel extends StatelessWidget {
  const _FolderPanel(this.child, {this.maxHeight = 630});
  final double maxHeight;
  final Widget child;
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Theme.of(context).brightness == Brightness.dark
        ? Colors.black
        : Colors.white,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(16),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    constraints: BoxConstraints(maxWidth: 616, maxHeight: maxHeight),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
}

Future<NameEdit?> folderDialog(
  BuildContext context, {
  LibraryFolder? folder,
  required bool nested,
  bool renameOnly = false,
  VoidCallback? onDelete,
}) => showAppDialog<NameEdit>(
  context: context,
  builder: (context) => renameOnly
      ? _NameDialog(
          title: libraryLabel(context, 'Rename folder', 'שינוי שם התיקייה'),
          initial: folder!.name,
          initialColor: folder.color,
          initialEmoji: folder.emoji,
          fieldLabel: libraryLabel(context, 'Folder name', 'שם התיקייה'),
        )
      : _FolderEditor(folder: folder, nested: nested, onDelete: onDelete),
);

class _FolderEditor extends StatefulWidget {
  const _FolderEditor({
    required this.folder,
    required this.nested,
    required this.onDelete,
  });
  final LibraryFolder? folder;
  final bool nested;
  final VoidCallback? onDelete;
  @override
  State<_FolderEditor> createState() => _FolderEditorState();
}

class _FolderEditorState extends State<_FolderEditor> {
  late final name = TextEditingController(text: widget.folder?.name);
  late int? color = widget.folder == null
      ? _palette.first
      : widget.folder!.color;
  late String? marker = widget.folder?.emoji;
  late bool showEmoji = marker != null;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void save() {
    final title = name.text.trim();
    if (title.isNotEmpty && title.characters.length <= 256) {
      Navigator.pop(context, (name: title, color: color, emoji: marker));
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String en, String he) => libraryLabel(context, en, he);
    final title = widget.folder != null
        ? l('Edit folder', 'עריכת תיקייה')
        : widget.nested
        ? l('New subfolder', 'תיקיית משנה חדשה')
        : l('New folder', 'תיקייה חדשה');
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(9),
      borderSide: const BorderSide(color: Color(0xff737373), width: 1.5),
    );
    return _FolderPanel(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder(
            valueListenable: name,
            builder: (context, value, _) => Row(
              children: [
                IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: Text(
                    value.text.trim().isEmpty ? title : value.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: widget.folder == null
                      ? l('Create', 'יצירה')
                      : l('Save', 'שמירה'),
                  color: Theme.of(context).colorScheme.primary,
                  onPressed: value.text.trim().isEmpty ? null : save,
                  icon: const Icon(Icons.check, size: 28),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: ShapeDecoration(shape: outline),
                        alignment: Alignment.center,
                        child: marker != null
                            ? Text(
                                marker!,
                                style: const TextStyle(fontSize: 24),
                              )
                            : CircleAvatar(
                                radius: 9,
                                backgroundColor: color == null
                                    ? Colors.grey
                                    : Color(0xff000000 | color!),
                              ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextField(
                          controller: name,
                          maxLength: 256,
                          onSubmitted: (_) => save(),
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            hintText: l('Folder name', 'שם התיקייה'),
                            counterText: '',
                            border: outline,
                            enabledBorder: outline,
                            contentPadding: const EdgeInsets.all(18),
                            suffixIcon: IconButton(
                              tooltip: l('Clear name', 'ניקוי השם'),
                              onPressed: name.clear,
                              icon: const Icon(
                                Icons.cancel,
                                size: 20,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  ToggleButtons(
                    isSelected: [!showEmoji, showEmoji],
                    onPressed: (i) => setState(() => showEmoji = i == 1),
                    borderRadius: BorderRadius.circular(24),
                    constraints: const BoxConstraints(
                      minHeight: 42,
                      minWidth: 110,
                    ),
                    selectedColor: Theme.of(context).colorScheme.onSurface,
                    fillColor: Colors.grey.withValues(alpha: .24),
                    borderColor: Colors.grey,
                    selectedBorderColor: Colors.grey,
                    children: [
                      Tooltip(
                        message: l('Colors', 'צבעים'),
                        child: const Icon(Icons.brush_outlined),
                      ),
                      Tooltip(
                        message: l('Emoji', 'אימוג׳י'),
                        child: const Icon(Icons.sentiment_satisfied_alt),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _markers(context),
                  const SizedBox(height: 14),
                  if (widget.onDelete != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onDelete!();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor:
                            Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xfffa547a)
                            : const Color(0xffc51d47),
                      ),
                      icon: const Icon(Icons.delete_outline),
                      label: Text(l('Delete folder', 'מחיקת תיקייה')),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _markers(BuildContext context) {
    String l(String en, String he) => libraryLabel(context, en, he);
    final colors = <int?>[
      ..._palette,
      if (color != null && !_palette.contains(color)) color,
      null,
    ];
    const emojis = [
      '😀',
      '🙂',
      '😎',
      '🤓',
      '🥳',
      '❤️',
      '⭐',
      '🌈',
      '🌱',
      '🌸',
      '☀️',
      '📚',
      '📒',
      '📝',
      '✏️',
      '🎓',
      '🎨',
      '🎵',
      '⚽',
      '🏠',
      '💼',
      '💻',
      '📅',
      '🧪',
      '🔬',
      '🧮',
      '💡',
      '🚀',
      '✈️',
      '🌍',
      '🐾',
      '🍎',
      '✅',
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = (bounds.maxWidth / 48).floor().clamp(1, 11);
        return Wrap(
          children: [
            if (showEmoji)
              for (final symbol in emojis)
                SizedBox.square(
                  dimension: bounds.maxWidth / columns,
                  child: IconButton(
                    icon: Text(symbol, style: const TextStyle(fontSize: 22)),
                    isSelected: marker == symbol,
                    style: IconButton.styleFrom(
                      backgroundColor: marker == symbol
                          ? Theme.of(context).colorScheme.primary
                                .withValues(alpha: .22)
                          : null,
                    ),
                    onPressed: () => setState(() {
                      marker = symbol;
                      color = null;
                    }),
                  ),
                )
            else
              for (final rgb in colors)
                SizedBox(
                  width: bounds.maxWidth / columns,
                  height: 51,
                  child: IconButton(
                    tooltip: rgb == null
                        ? l('No color', 'ללא צבע')
                        : rgb == 0x7155a6
                        ? l('Purple', 'סגול')
                        : '#${rgb.toRadixString(16).padLeft(6, '0')}',
                    padding: EdgeInsets.zero,
                    onPressed: () => setState(() {
                      color = rgb;
                      marker = null;
                    }),
                    icon: CircleAvatar(
                      radius: 17,
                      backgroundColor: rgb == null
                          ? Colors.grey
                          : Color(0xff000000 | rgb),
                      child: marker == null && rgb == color
                          ? Icon(
                              Icons.check,
                              color:
                                  rgb != null &&
                                      Color(0xff000000 | rgb)
                                              .computeLuminance() >
                                          .4
                                  ? Colors.black
                                  : Colors.white,
                            )
                          : rgb == null
                          ? const Icon(Icons.block, color: Colors.white)
                          : null,
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

Future<({String? folder})?> moveDestinationDialog(
  BuildContext context,
  List<LibraryFolder> folders, {
  required String? current,
  String? movingFolderId,
  required Future<List<LibraryFolder>> Function() createFolder,
}) => showFadingPopup<({String? folder})>(
  context: context,
  dialog: true,
  builder: (_) => _DestinationPicker(
    current: current,
    movingFolderId: movingFolderId,
    folders: folders,
    createFolder: createFolder,
  ),
);

class _DestinationPicker extends StatefulWidget {
  const _DestinationPicker({
    required this.current,
    required this.movingFolderId,
    required this.folders,
    required this.createFolder,
  });
  final String? current;
  final String? movingFolderId;
  final List<LibraryFolder> folders;
  final Future<List<LibraryFolder>> Function() createFolder;
  @override
  State<_DestinationPicker> createState() => _DestinationPickerState();
}

class _DestinationPickerState extends State<_DestinationPicker> {
  late List<LibraryFolder> folders = widget.folders;
  final expanded = <String>{};
  static const rowHeight = 54.0;
  final scroll = ScrollController();
  bool creating = false;
  @override
  void initState() {
    super.initState();
    final parents = {for (final f in folders) f.id: f.parentId};
    var id = parents[widget.current];
    while (id != null && expanded.add(id)) {
      id = parents[id];
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> create() async {
    setState(() => creating = true);
    try {
      final previous = {for (final f in folders) f.id};
      final updated = await widget.createFolder();
      if (!mounted) return;
      setState(() => folders = updated);
      final roots = updated.where((f) => f.parentId == null).toList()
        ..sort(_sort);
      final added = roots.indexWhere((f) => !previous.contains(f.id));
      if (added >= 0) {
        setState(expanded.clear);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scroll.hasClients) {
            scroll.jumpTo(
              ((added + 1) * rowHeight).clamp(
                0.0,
                scroll.position.maxScrollExtent,
              ),
            );
          }
        });
      }
    } finally {
      if (mounted) setState(() => creating = false);
    }
  }

  int _sort(LibraryFolder a, LibraryFolder b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  @override
  Widget build(BuildContext context) {
    String l(String en, String he) => libraryLabel(context, en, he);
    final movingFolder = widget.movingFolderId;
    final children = <String?, List<LibraryFolder>>{};
    for (final f in folders) {
      // Omitting this edge also makes all descendants unreachable from the root.
      if (f.id == movingFolder) continue;
      (children[f.parentId] ??= []).add(f);
    }
    for (final list in children.values) {
      list.sort(_sort);
    }
    final rows = <(LibraryFolder?, int)>[(null, 0)];
    void append(String? parent, int depth) {
      for (final f in children[parent] ?? const <LibraryFolder>[]) {
        rows.add((f, depth));
        if (expanded.contains(f.id)) append(f.id, depth + 1);
      }
    }

    append(null, 0);
    return _FolderPanel(
      Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  movingFolder == null
                      ? l('Select a folder', 'בחירת תיקייה')
                      : l('Move folder', 'העברת תיקייה'),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 22,
                  ),
                ),
              ),
              CloseButton(onPressed: () => Navigator.pop(context)),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              itemCount: rows.length,
              itemExtent: rowHeight,
              itemBuilder: (context, index) {
                final (folder, depth) = rows[index];
                final id = folder?.id;
                final current = id == widget.current;
                final open = expanded.contains(id);
                return Column(
                  children: [
                    if (index != 0)
                      const Divider(height: 1, color: Colors.grey),
                    Expanded(
                      child: InkWell(
                        key: ValueKey('destination-${id ?? "unfiled"}'),
                        onTap: creating
                            ? null
                            : () => Navigator.pop(context, (folder: id)),
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: 16 + (depth * 26).clamp(0, 78).toDouble(),
                            end: 8,
                          ),
                          child: Row(
                            children: [
                              if (folder?.emoji case final symbol?)
                                SizedBox.square(
                                  dimension: 16,
                                  child: FittedBox(child: Text(symbol)),
                                )
                              else
                                CircleAvatar(
                                  radius: 8,
                                  backgroundColor: folder?.color == null
                                      ? const Color(0xff666666)
                                      : Color(0xff000000 | folder!.color!),
                                ),
                              const SizedBox(width: 24),
                              Expanded(
                                child: Text(
                                  folder?.name ??
                                      (movingFolder == null
                                          ? l('Unfiled', 'ללא תיקייה')
                                          : l('Top level', 'רמה ראשית')),
                                  style: const TextStyle(fontSize: 16),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (current)
                                Icon(
                                  Icons.check,
                                  color: Theme.of(context).colorScheme.primary,
                                  semanticLabel: l(
                                    'Current folder',
                                    'התיקייה הנוכחית',
                                  ),
                                ),
                              if (id != null && children.containsKey(id))
                                IconButton(
                                  tooltip: open
                                      ? l('Collapse folder', 'כיווץ תיקייה')
                                      : l('Expand folder', 'הרחבת תיקייה'),
                                  onPressed: () => setState(() {
                                    if (!expanded.add(id)) expanded.remove(id);
                                  }),
                                  icon: Icon(
                                    open
                                        ? Icons.expand_more
                                        : Icons.chevron_right,
                                  ),
                                )
                              else if (current)
                                const SizedBox(width: 12),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          TextButton(
            onPressed: creating ? null : create,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.primary,
            ),
            child: Text(
              l('Create a new folder', 'יצירת תיקייה חדשה'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ),
      maxHeight: 562,
    );
  }
}
