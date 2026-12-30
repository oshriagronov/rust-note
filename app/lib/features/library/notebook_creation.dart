import 'package:material_ui/material_ui.dart';

import '../../popup_menu.dart';
import 'library_settings.dart';

enum CreationAction { pages, canvas, importFile }

class NotebookCreationButton extends StatefulWidget {
  const NotebookCreationButton({super.key, required this.onSelected});

  final ValueChanged<CreationAction>? onSelected;

  @override
  State<NotebookCreationButton> createState() => _NotebookCreationButtonState();
}

class _NotebookCreationButtonState extends State<NotebookCreationButton> {
  final _anchor = LayerLink();

  Future<void> _choose(BuildContext context) async {
    final type = await showFadingPopup<CreationAction>(
      context: context,
      builder: (context) => CompositedTransformFollower(
        link: _anchor,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topRight,
        followerAnchor: Alignment.bottomRight,
        offset: const Offset(0, -10),
        child: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.only(
              left: 2 * kFloatingActionButtonMargin,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              textDirection: TextDirection.ltr,
              spacing: 10,
              children: [
                _action(
                  context,
                  CreationAction.importFile,
                  Icons.file_open_outlined,
                  libraryLabel(context, 'Import', 'ייבוא'),
                ),
                _action(
                  context,
                  CreationAction.canvas,
                  Icons.border_outer,
                  libraryLabel(context, 'Infinite canvas', 'קנבס אינסופי'),
                ),
                _action(
                  context,
                  CreationAction.pages,
                  Icons.edit_square,
                  libraryLabel(context, 'Create notebook', 'יצירת מחברת'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (type != null && context.mounted) widget.onSelected?.call(type);
  }

  Widget _action(
    BuildContext context,
    CreationAction type,
    IconData icon,
    String label,
  ) {
    final colors = Theme.of(context).colorScheme;
    final pages = type == CreationAction.pages;
    return ElevatedButton.icon(
      onPressed: () => Navigator.pop(context, type),
      style: ElevatedButton.styleFrom(
        backgroundColor: pages
            ? colors.primary
            : colors.surfaceContainerHighest,
        foregroundColor: pages ? colors.onPrimary : colors.onSurface,

        iconSize: 24,
        minimumSize: const Size(0, 58),
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: TextStyle(
          fontSize: 16,
          fontWeight: pages ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      icon: Icon(icon),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    link: _anchor,
    child: SizedBox.square(
      dimension: 64,
      child: FloatingActionButton(
        tooltip: libraryLabel(context, 'Create notebook', 'יצירת מחברת'),
        onPressed: widget.onSelected == null ? null : () => _choose(context),
        shape: const CircleBorder(),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        child: const Icon(Icons.add, size: 28),
      ),
    ),
  );
}
