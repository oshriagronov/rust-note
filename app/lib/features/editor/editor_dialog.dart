import 'package:material_ui/material_ui.dart';

import '../../popup_menu.dart';

Future<T?> showEditorDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showFadingPopup<T>(
  context: context,
  dialog: true,
  barrierDismissible: barrierDismissible,
  builder: (context) {
    final menu = Theme.of(context).popupMenuTheme;
    return DialogTheme(
      data: DialogTheme.of(context).copyWith(
        backgroundColor: menu.color,
        surfaceTintColor: menu.surfaceTintColor,
        shape: menu.shape,
        elevation: menu.elevation,
      ),
      child: Builder(builder: builder),
    );
  },
);
