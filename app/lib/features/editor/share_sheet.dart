import 'package:material_ui/material_ui.dart';

import '../../platform/file_share.dart';
import 'editor_toolbar.dart';
import '../../popup_menu.dart';
import 'editor_controller.dart';
import 'page_browser.dart';

typedef ShareChoice = ({ExportFileType type, List<int> numbers});

class ShareSheet extends StatefulWidget {
  const ShareSheet({
    this.controller,
    required this.title,
    required this.canvas,
    required this.allowNote,
    required this.label,
    super.key,
  });

  final EditorController? controller;
  final String title;
  final bool canvas;
  final bool allowNote;
  final EditorLabel label;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  ExportFileType type = ExportFileType.pdf;
  int get count => widget.controller?.pageCount ?? 1;
  late final selected = List.filled(count, true);
  List<int> get numbers => [
    for (int i = 0; i < count; i++)
      if (selected[i]) i + 1,
  ];
  Future<void> _choose() async {
    final controller = widget.controller!;
    final label = widget.label;
    await showAppDialog<void>(
      context: context,
      builder: (context) => Dialog(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: StatefulBuilder(
            builder: (context, refresh) {
              final total = numbers.length;
              return FractionallySizedBox(
                heightFactor: .82,
                child: SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const BackButton(),
                        title: Text(
                          label('Page range', 'טווח עמודים'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Expanded(
                        child: GridView.builder(
                          padding: const EdgeInsets.all(16),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                childAspectRatio: .7,
                                crossAxisSpacing: 16,
                                mainAxisSpacing: 12,
                              ),
                          itemCount: count,
                          itemBuilder: (_, i) => PageTile(
                            selectable: true,
                            number: i + 1,
                            name: label(
                              'Select page ${i + 1}',
                              'בחירת עמוד ${i + 1}',
                            ),
                            unavailable: label(
                              'Preview unavailable',
                              'אין תצוגה מקדימה',
                            ),
                            load: () => controller.loadPagePreview!(
                              controller.pageIdAt(i),
                            ),
                            current: selected[i],
                            onTap: () =>
                                refresh(() => selected[i] = !selected[i]),
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            TextButton(
                              onPressed: () => refresh(
                                () => selected.fillRange(
                                  0,
                                  count,
                                  total != count,
                                ),
                              ),
                              child: Text(
                                total == count
                                    ? label('Deselect All', 'ביטול בחירת הכול')
                                    : label('Select All', 'בחירת הכול'),
                              ),
                            ),
                            Text(
                              label(
                                '$total of $count selected',
                                'נבחרו $total מתוך $count',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final theme = Theme.of(context);
    final options = {
      ExportFileType.pdf: ('PDF', Icons.picture_as_pdf_outlined),
      if (widget.allowNote)
        ExportFileType.note: (label('Note', 'מחברת'), Icons.book_outlined),
      ExportFileType.jpg: ('JPG', Icons.landscape_outlined),
      ExportFileType.png: ('PNG', Icons.image_outlined),
    };
    final format = options[type]!.$1;
    final pages = numbers;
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
            if (type == ExportFileType.note)
              Text(
                label(
                  'Share an editable .note file with its editing history. Import it in Rust Note on Android or iPad.',
                  'שיתוף קובץ ‎.note לעריכה עם היסטוריית העריכה. אפשר לייבא אותו ל־Rust Note באנדרואיד או באייפד.',
                ),
              ),
            if (!widget.canvas)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copy_outlined),
                title: Text(label('Page range', 'טווח עמודים')),
                subtitle: Text(
                  pages.length == count
                      ? label('All', 'הכול')
                      : label(
                          '${pages.length} of $count selected',
                          'נבחרו ${pages.length} מתוך $count',
                        ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _choose,
              )
            else if (type != ExportFileType.note)
              Text(
                label(
                  'Share the full drawing as a $format file.',
                  'שיתוף הציור כולו כקובץ $format.',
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
                  onPressed: pages.isEmpty
                      ? null
                      : () => Navigator.pop(context, (
                          type: type,
                          numbers: pages,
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
