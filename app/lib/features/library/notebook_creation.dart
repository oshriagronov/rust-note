import 'package:material_ui/material_ui.dart';

import '../../popup_menu.dart';
import 'library_settings.dart';

enum NotebookType { pages, canvas }

class NotebookCreationButton extends StatelessWidget {
  const NotebookCreationButton({super.key, required this.onSelected});

  final ValueChanged<NotebookType>? onSelected;

  static const _diameter = 72.0;
  static const _blue = Color(0xff5da9f3);

  Future<void> _choose(BuildContext context) async {
    final type = await showFadingPopup<NotebookType>(
      context: context,
      builder: (context) => SafeArea(
        child: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              kFloatingActionButtonMargin,
              0,
              kFloatingActionButtonMargin,
              kFloatingActionButtonMargin + _diameter + 10,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              textDirection: TextDirection.ltr,
              spacing: 10,
              children: [
                _action(
                  context,
                  NotebookType.canvas,
                  Icons.border_outer,
                  libraryLabel(context, 'Infinite canvas', 'קנבס אינסופי'),
                ),
                _action(
                  context,
                  NotebookType.pages,
                  Icons.edit_square,
                  libraryLabel(context, 'Create Note', 'יצירת מחברת'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (type != null && context.mounted) onSelected?.call(type);
  }

  Widget _action(
    BuildContext context,
    NotebookType type,
    IconData icon,
    String label,
  ) {
    final pages = type == NotebookType.pages;
    return ElevatedButton.icon(
      onPressed: () => Navigator.pop(context, type),
      style: ElevatedButton.styleFrom(
        backgroundColor: pages ? _blue : const Color(0xff132330),
        foregroundColor: pages ? Colors.black : Colors.white,
        iconColor: pages ? Colors.black : _blue,
        iconSize: 26,
        minimumSize: const Size(0, 66),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: TextStyle(
          fontSize: 18,
          fontWeight: pages ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      icon: Icon(icon),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _diameter,
    child: FloatingActionButton(
      tooltip: libraryLabel(context, 'New notebook', 'מחברת חדשה'),
      onPressed: onSelected == null ? null : () => _choose(context),
      shape: const CircleBorder(),
      backgroundColor: _blue,
      foregroundColor: Colors.black,
      child: const Icon(Icons.add, size: 30),
    ),
  );
}
