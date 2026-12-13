import 'package:material_ui/material_ui.dart';

import '../../platform/file_share.dart';
import 'editor_toolbar.dart';

typedef ShareChoice = ({ExportFileType type, bool currentPage});

class ShareSheet extends StatefulWidget {
  const ShareSheet({
    required this.title,
    required this.canvas,
    required this.allowNote,
    required this.label,
    super.key,
  });

  final String title;
  final bool canvas;
  final bool allowNote;
  final EditorLabel label;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  ExportFileType type = ExportFileType.pdf;
  bool pageOnly = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final theme = Theme.of(context);
    final options = {
      ExportFileType.pdf: ('PDF', Icons.picture_as_pdf_outlined),
      if (widget.allowNote)
        ExportFileType.backup: (label('Note', 'מחברת'), Icons.book_outlined),
      ExportFileType.jpg: ('JPG', Icons.landscape_outlined),
      ExportFileType.png: ('PNG', Icons.image_outlined),
    };
    final format = options[type]!.$1;
    final currentPage =
        !widget.canvas &&
        switch (type) {
          ExportFileType.pdf => pageOnly,
          ExportFileType.backup => false,
          ExportFileType.jpg || ExportFileType.png => true,
        };
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label('Share “${widget.title}”', 'שיתוף ״${widget.title}״'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              label('Export as', 'ייצוא בפורמט'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                for (final entry in options.entries)
                  ChoiceChip(
                    showCheckmark: false,
                    avatar: Icon(entry.value.$2, size: 20),
                    label: Text(entry.value.$1),
                    selected: entry.key == type,
                    onSelected: (_) => setState(() => type = entry.key),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (type == ExportFileType.pdf && !widget.canvas)
              RadioGroup<bool>(
                groupValue: pageOnly,
                onChanged: (value) => setState(() => pageOnly = value!),
                child: Column(
                  children: [
                    for (final (value, name) in [
                      (true, label('Current page', 'העמוד הנוכחי')),
                      (false, label('Entire notebook', 'כל המחברת')),
                    ])
                      RadioListTile<bool>(
                        value: value,
                        title: Text(name),
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  type == ExportFileType.backup
                      ? label(
                          'Share the entire notebook as an editable .rustnote file.',
                          'שיתוף המחברת כולה כקובץ ‎.rustnote הניתן לעריכה.',
                        )
                      : widget.canvas
                      ? label(
                          'Share the full drawing as a $format file.',
                          'שיתוף הציור כולו כקובץ $format.',
                        )
                      : label(
                          'Share the current page as a $format image.',
                          'שיתוף העמוד הנוכחי כתמונת $format.',
                        ),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            const Divider(height: 32),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 12,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(label('Cancel', 'ביטול')),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, (
                    type: type,
                    currentPage: currentPage,
                  )),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: Text(label('Share $format', 'שיתוף $format')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
