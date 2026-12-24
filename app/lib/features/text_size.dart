import 'package:material_ui/material_ui.dart';

import '../popup_menu.dart';

enum NoteTextSize {
  small(16, 'Small', 'קטן'),
  medium(24, 'Medium', 'בינוני'),
  large(36, 'Large', 'גדול'),
  extraLarge(48, 'Extra Large', 'גדול מאוד');

  const NoteTextSize(this.points, this._english, this._hebrew);

  final int points;
  final String _english;
  final String _hebrew;

  // Older typing preferences allowed every integer from 8 through 72.
  static NoteTextSize nearest(int points) => values.reduce(
    (a, b) => (a.points - points).abs() <= (b.points - points).abs() ? a : b,
  );
}

class TextSizeChoice extends StatelessWidget {
  const TextSizeChoice({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final NoteTextSize value;
  final ValueChanged<NoteTextSize>? onChanged;

  @override
  Widget build(BuildContext context) {
    final hebrew = Localizations.localeOf(context).languageCode == 'he';
    return PopupChoice<NoteTextSize>(
      value: value,
      options: {
        for (final size in NoteTextSize.values)
          size: hebrew ? size._hebrew : size._english,
      },
      onChanged: onChanged,
    );
  }
}
