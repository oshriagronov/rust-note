import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

ColorScheme appColors(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? const Color(0xff202020) : Colors.white;
  return ColorScheme.fromSeed(
    seedColor: Colors.grey,
    dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
    brightness: brightness,
  ).copyWith(
    primary: dark ? Colors.white : const Color(0xff191919),
    onPrimary: surface,
    surface: surface,
    surfaceTint: Colors.transparent,
  );
}

ThemeData appTheme(ColorScheme colors, {bool monochrome = true}) {
  final dark = colors.brightness == Brightness.dark;
  final surface = !monochrome
      ? colors.surface
      : dark
      ? const Color(0xff151515)
      : Colors.white;
  final ink = !monochrome
      ? colors.onSurface
      : dark
      ? const Color(0xfffafafa)
      : const Color(0xff151515);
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
    return AppMenuButton<T>(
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

Duration popupDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 160);

Future<T?> showFadingPopup<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool dialog = false,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: dialog ? Colors.black54 : Colors.transparent,
    transitionDuration: popupDuration(context),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: child,
    ),
    pageBuilder: (ctx, _, _) =>
        dialog ? SafeArea(child: Builder(builder: builder)) : builder(ctx),
  );
}

Future<T?> showAppDialog<T>({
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

/// Lay out the complete panel before fading it in. Flutter's default popup
/// route animates width, height and each entry independently.
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required List<Widget> items,
  PopupMenuPosition position = PopupMenuPosition.over,
  Offset offset = Offset.zero,
}) {
  final box = context.findRenderObject()! as RenderBox;
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final origin = box.localToGlobal(offset, ancestor: overlay);
  final anchor = origin & box.size;
  final strings = MaterialLocalizations.of(context);
  final padding =
      PopupMenuTheme.of(context).menuPadding ??
      const EdgeInsets.symmetric(vertical: 8);
  return showFadingPopup<T>(
    context: context,
    builder: (ctx) {
      final media = MediaQuery.of(ctx);
      return CustomSingleChildLayout(
        delegate: _MenuPlacement(
          anchor,
          position,
          media.viewPadding + media.viewInsets + const EdgeInsets.all(8),
        ),
        child: themes.wrap(
          Semantics(
            role: SemanticsRole.menu,
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: strings.popupMenuLabel,
            child: PopupSurface(
              child: SingleChildScrollView(
                padding: padding,
                child: IntrinsicWidth(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: items,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MenuPlacement extends SingleChildLayoutDelegate {
  const _MenuPlacement(this.anchor, this.position, this.insets);
  final Rect anchor;
  final PopupMenuPosition position;
  final EdgeInsets insets;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints
          .deflate(insets)
          .loosen()
          .enforce(const BoxConstraints(minWidth: 112, maxWidth: 280));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = anchor.center.dx < size.width / 2
        ? anchor.left
        : anchor.right - childSize.width;
    final bottom = size.height - insets.bottom - childSize.height;
    var y = anchor.top;
    if (position == PopupMenuPosition.under) {
      y = anchor.bottom;
      if (y > bottom && anchor.top - childSize.height >= insets.top) {
        y = anchor.top - childSize.height;
      }
    }
    final right = size.width - insets.right - childSize.width;
    return Offset(
      x.clamp(insets.left, math.max(insets.left, right)).toDouble(),
      y.clamp(insets.top, math.max(insets.top, bottom)).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_MenuPlacement old) =>
      anchor != old.anchor || position != old.position || insets != old.insets;
}

class AppMenuButton<T> extends StatelessWidget {
  const AppMenuButton({
    super.key,
    required this.itemBuilder,
    required this.onSelected,
    this.enabled = true,
    this.position = PopupMenuPosition.over,
    this.offset = Offset.zero,
    this.icon,
    this.child,
    this.style,
    this.tooltip,
  }) : assert((child == null) != (icon == null));
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T>? onSelected;
  final bool enabled;
  final PopupMenuPosition position;
  final Offset offset;
  final Widget? icon, child;
  final ButtonStyle? style;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    Future<void> open() async {
      final result = await showAppMenu<T>(
        context: context,
        items: itemBuilder(context),
        position: position,
        offset: offset,
      );
      if (context.mounted && result != null) onSelected?.call(result);
    }

    return Semantics(
      button: true,
      child: child != null
          ? InkWell(onTap: enabled ? open : null, child: child)
          : IconButton(
              tooltip: tooltip,
              style: style,
              onPressed: enabled ? open : null,
              icon: icon!,
            ),
    );
  }
}
