import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app_icons.dart';
import '../../bridge/generated/api.dart';
import '../../platform/photo_picker.dart';
import '../../popup_menu.dart';
import '../custom_color_picker.dart';
import 'library_settings.dart';
import 'notebook_cover.dart';

typedef NotebookDraft = ({String title, NotebookCover cover});

Future<NotebookDraft?> notebookDialog(
  BuildContext context, {
  required String initial,
  required bool canvas,
}) => showAppDialog<NotebookDraft>(
  context: context,
  builder: (_) => _NotebookDialog(initial: initial, canvas: canvas),
);

class _NotebookDialog extends StatefulWidget {
  const _NotebookDialog({required this.initial, required this.canvas});
  final String initial;
  final bool canvas;

  @override
  State<_NotebookDialog> createState() => _NotebookDialogState();
}

class _NotebookDialogState extends State<_NotebookDialog> {
  static const colors = [
    0x375f92,
    0x26364a,
    0x657483,
    0xc0b5a2,
    0xb04e5c,
    0xc66c39,
    0xd8ad4a,
    0x638257,
    0x247971,
    0x5297b7,
    0x7963a5,
    0xb46592,
  ];
  late final title = TextEditingController(text: widget.initial);
  int rgb = colors.first;
  int pattern = 0;
  Uint8List? photo;
  bool picking = false;
  bool imageError = false;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  String l(String en, String he) => libraryLabel(context, en, he);
  NotebookCover get cover =>
      NotebookCover(rgb: rgb, pattern: pattern, photo: photo);

  Future<void> customColor() async {
    final value = await showAppDialog<int>(
      context: context,
      builder: (context) => Dialog(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: CustomColorPicker(
            initial: rgb,
            label: l,
            onBack: () => Navigator.pop(context),
          ),
        ),
      ),
    );
    if (value != null && mounted) setState(() => rgb = value);
  }

  Future<void> choosePhoto() async {
    setState(() {
      picking = true;
      imageError = false;
    });
    try {
      final image = await pickPhoto(PhotoSource.gallery);
      if (mounted && image != null) {
        setState(() {
          photo = image;
          pattern = 0;
        });
      }
    } catch (_) {
      if (mounted) setState(() => imageError = true);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Widget choice(
    String label,
    bool selected,
    VoidCallback action,
    Widget child,
  ) {
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: picking ? null : action,
          child: Container(
            width: 48,
            height: 52,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              border: Border.all(
                width: 2,
                color: selected
                    ? Theme.of(context).colorScheme.onSurface
                    : Colors.transparent,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = title.text.trim();
    final tooLong = utf8.encode(name).length > 1024;
    final styles = [
      l('No cover', 'ללא כריכה'),
      l('Lines', 'שורות'),
      l('Grid', 'משבצות'),
      l('Dots', 'נקודות'),
      l('Stripes', 'פסים'),
      l('Rings', 'טבעות'),
      l('Waves', 'גלים'),
      l('Mountains', 'הרים'),
      l('Frame', 'מסגרת'),
    ];
    final theme = Theme.of(context);
    final custom = !colors.contains(rgb);
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.canvas
                  ? l('New infinite canvas', 'קנבס אינסופי חדש')
                  : l('New notebook', 'מחברת חדשה'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                SizedBox(
                  width: 76,
                  height: 96,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: NotebookCoverView(cover: cover),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: title,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: l('Name', 'שם'),
                      errorText: tooLong
                          ? l('Name is too long', 'השם ארוך מדי')
                          : null,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(l('Color', 'צבע'), style: theme.textTheme.titleSmall),
            Wrap(
              children: [
                for (final color in colors)
                  choice(
                    '${l("Color", "צבע")} #${color.toRadixString(16).padLeft(6, "0")}',
                    rgb == color,
                    () => setState(() => rgb = color),
                    Center(
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Color(0xff000000 | color),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                choice(
                  l('Custom color', 'צבע מותאם אישית'),
                  custom,
                  customColor,
                  custom
                      ? ColoredBox(
                          color: Color(0xff000000 | rgb),
                          child: const Icon(AppIcons.pipette),
                        )
                      : const Icon(AppIcons.pipette),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(l('Cover', 'כריכה'), style: theme.textTheme.titleSmall),
            Wrap(
              children: [
                for (var i = 0; i < styles.length; i++)
                  choice(
                    styles[i],
                    photo == null && pattern == i,
                    () => setState(() {
                      pattern = i;
                      photo = null;
                      imageError = false;
                    }),
                    i == 0
                        ? const Icon(AppIcons.ban)
                        : NotebookCoverView(
                            cover: NotebookCover(rgb: rgb, pattern: i),
                          ),
                  ),
                choice(
                  l('Choose photo', 'בחירת תמונה'),
                  photo != null,
                  choosePhoto,
                  picking
                      ? const CircularProgressIndicator()
                      : const Icon(AppIcons.image),
                ),
              ],
            ),
            if (imageError)
              Text(
                l(
                  'Could not load this photo. Try another.',
                  'לא ניתן לטעון את התמונה. נסו תמונה אחרת.',
                ),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 12,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l('Cancel', 'ביטול')),
                ),
                FilledButton(
                  onPressed: picking || name.isEmpty || tooLong
                      ? null
                      : () =>
                            Navigator.pop(context, (title: name, cover: cover)),
                  child: Text(l('Create', 'יצירה')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
