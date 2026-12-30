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
          child: Theme(
            data: libraryPopupTheme(Theme.of(context)),
            child: SizedBox(
              width: 252,
              child: AppMenuSurface(
                items: [
                  libraryAction(
                    CreationAction.importFile,
                    libraryLabel(context, 'Import', 'ייבוא'),
                    LibraryGlyph.importFile,
                  ),
                  libraryAction(
                    CreationAction.canvas,
                    libraryLabel(context, 'Canvas', 'קנבס'),
                    LibraryGlyph.canvas,
                    semanticsLabel: libraryLabel(
                      context,
                      'Create infinite canvas',
                      'יצירת קנבס אינסופי',
                    ),
                  ),
                  libraryAction(
                    CreationAction.pages,
                    libraryLabel(context, 'Notebook', 'מחברת'),
                    LibraryGlyph.notebook,
                    semanticsLabel: libraryLabel(
                      context,
                      'Create notebook',
                      'יצירת מחברת',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (type != null && context.mounted) widget.onSelected?.call(type);
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    link: _anchor,
    child: SizedBox.square(
      dimension: 64,
      child: FloatingActionButton(
        tooltip: libraryLabel(context, 'Add or import', 'הוספה או ייבוא'),
        onPressed: widget.onSelected == null ? null : () => _choose(context),
        shape: const CircleBorder(),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        child: const Icon(Icons.add, size: 28),
      ),
    ),
  );
}
