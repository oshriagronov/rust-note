import 'package:material_ui/material_ui.dart';

ThemeData appTheme(ColorScheme colors) {
  final dark = colors.brightness == Brightness.dark;
  final surface = dark ? const Color(0xff151515) : Colors.white;
  final ink = dark ? const Color(0xfffafafa) : const Color(0xff151515);
  const frame = RoundedRectangleBorder(
    side: BorderSide(color: Color(0xff737373)),
  );
  return ThemeData(
    colorScheme: colors,
    popupMenuTheme: PopupMenuThemeData(
      shape: frame,
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      menuPadding: const EdgeInsets.symmetric(vertical: 8),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.disabled)
              ? ink.withValues(alpha: .38)
              : ink,
          fontSize: 16,
          fontWeight: FontWeight.w400,
        ),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        shape: const WidgetStatePropertyAll(frame),
        backgroundColor: WidgetStatePropertyAll(surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(3),
      ),
    ),
  );
}

class PopupSurface extends StatelessWidget {
  const PopupSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menu = Theme.of(context).popupMenuTheme;
    return Material(
      color: menu.color,
      elevation: menu.elevation ?? 3,
      surfaceTintColor: menu.surfaceTintColor,
      shape: menu.shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

const popupRowHeight = 52.0;
const popupRowPadding = EdgeInsets.symmetric(horizontal: 24);
const popupDivider = PopupMenuDivider(
  height: 16,
  thickness: 1,
  indent: 8,
  endIndent: 8,
  color: Color(0xff939393),
);

PopupMenuItem<T> popupAction<T>(T value, String title, {bool enabled = true}) =>
    PopupMenuItem<T>(
      value: value,
      enabled: enabled,
      height: popupRowHeight,
      padding: popupRowPadding,
      child: Text(title),
    );

class PopupChoice<T> extends StatelessWidget {
  const PopupChoice({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.expanded = false,
    this.icon = const Icon(Icons.arrow_drop_down),
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final bool expanded;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    final text = Text(options[value]!, overflow: TextOverflow.ellipsis);
    return PopupMenuButton<T>(
      enabled: onChanged != null,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final entry in options.entries)
          CheckedPopupMenuItem<T>(
            value: entry.key,
            checked: entry.key == value,
            child: Text(entry.value),
          ),
      ],
      child: SizedBox(
        height: expanded ? 24 : 48,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (expanded) Expanded(child: text) else Flexible(child: text),
            icon,
          ],
        ),
      ),
    );
  }
}
