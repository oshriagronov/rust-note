import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'menu_action_icon.dart';
import 'studio_theme.dart';

export 'menu_action_icon.dart' show MenuGlyph, MenuActionIcon;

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

ThemeData appTheme(
  ColorScheme colors, {
  bool monochrome = true,
  bool studio = false,
}) {
  final dark = colors.brightness == Brightness.dark;
  final surface = studio
      ? colors.surfaceContainerLowest
      : !monochrome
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
    fontFamily: uiFont,
    fontFamilyFallback: uiFallback,
    textTheme: studioTypography(),
    canvasColor: studio ? colors.surfaceContainerLowest : colors.surface,
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(AppIcons.arrowLeft),
      closeButtonIconBuilder: (_) => const Icon(AppIcons.x),
    ),
    dividerTheme: DividerThemeData(
      thickness: 1,
      color: colors.outlineVariant.withValues(alpha: .55),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 4,
      splashColor: colors.onPrimary.withValues(alpha: .12),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: colors.onSurfaceVariant,
      selectedColor: colors.onSecondaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: frame,
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      menuPadding: const EdgeInsets.symmetric(vertical: 8),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: uiFont,
          fontFamilyFallback: uiFallback,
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

/// Shared by the library, Settings and notebook management surfaces.
ThemeData roundedPopupTheme(ThemeData theme) {
  final colors = theme.colorScheme;
  final menu = theme.popupMenuTheme;
  return theme.copyWith(
    popupMenuTheme: menu.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: colors.onSurface.withValues(alpha: .12),
          width: .8,
        ),
      ),
      elevation: 8,
      shadowColor: Colors.black.withValues(
        alpha: theme.brightness == Brightness.dark ? .5 : .17,
      ),
      menuPadding: const EdgeInsets.symmetric(vertical: 9),
    ),
  );
}

const compactMenuWidth = 340.0;
const wideMenuWidth = 420.0;
const actionDivider = PopupMenuDivider(
  height: 16,
  thickness: .8,
  indent: 9,
  endIndent: 9,
);

PopupMenuItem<T> menuAction<T>(
  T value,
  String title,
  MenuGlyph icon, {
  bool enabled = true,
  bool destructive = false,
  bool opensPicker = false,
  String? semanticsLabel,
}) => PopupMenuItem<T>(
  value: value,
  enabled: enabled,
  height: popupRowHeight,
  padding: popupRowPadding,
  child: Builder(
    builder: (context) {
      final colors = Theme.of(context).colorScheme;
      final ink = !enabled
          ? colors.onSurface.withValues(alpha: .38)
          : destructive
          ? colors.error
          : colors.onSurface;
      final detail = enabled ? colors.onSurfaceVariant : ink;
      return SizedBox(
        width: wideMenuWidth - popupRowPadding.horizontal,
        child: Row(
          children: [
            MenuActionIcon(icon, destructive ? ink : detail),
            const SizedBox(width: 15),
            Expanded(
              child: Text(
                title,
                semanticsLabel: semanticsLabel,
                style: TextStyle(
                  fontFamily: uiFont,
                  fontFamilyFallback: uiFallback,
                  color: ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            if (opensPicker) ...[
              const SizedBox(width: 12),
              Icon(AppIcons.chevronRight, size: 21, color: detail),
            ],
          ],
        ),
      );
    },
  ),
);

class PopupSurface extends StatelessWidget {
  const PopupSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menu = Theme.of(context).popupMenuTheme;
    return Material(
      color: menu.color,
      elevation: menu.elevation ?? 3,
      shadowColor: menu.shadowColor,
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

/// Single-choice lists share the same rows, including icon-only sort menus.
List<PopupMenuItem<T>> choiceItems<T>(
  BuildContext context,
  T value,
  Map<T, String> options,
) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  return [
    for (final entry in options.entries)
      PopupMenuItem<T>(
        value: entry.key,
        height: popupRowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Semantics(
          selected: entry.key == value,
          inMutuallyExclusiveGroup: true,
          child: Ink(
            decoration: BoxDecoration(
              color: entry.key == value
                  ? colors.secondaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Container(
              constraints: const BoxConstraints(minWidth: 184, minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.value,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: entry.key == value
                            ? colors.onSecondaryContainer
                            : colors.onSurface,
                        fontWeight: entry.key == value
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox.square(
                    dimension: 20,
                    child: entry.key == value
                        ? Icon(
                            AppIcons.check,
                            size: 20,
                            color: colors.onSecondaryContainer,
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
  ];
}

class PopupChoice<T> extends StatelessWidget {
  const PopupChoice({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.expanded = false,
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = Text(
      options[value]!,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelLarge?.copyWith(
        color: onChanged == null ? theme.disabledColor : colors.onSurface,
      ),
    );
    return Theme(
      data: roundedPopupTheme(theme),
      child: AppMenuButton<T>(
        enabled: onChanged != null,
        onSelected: onChanged,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 4),
        itemBuilder: (context) => choiceItems(context, value, options),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Ink(
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 10, 6),
              child: Row(
                mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (expanded)
                    Expanded(child: text)
                  else
                    Flexible(child: text),
                  const SizedBox(width: 10),
                  Icon(
                    AppIcons.chevronDown,
                    size: 17,
                    color: onChanged == null
                        ? theme.disabledColor
                        : colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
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
  bool rounded = true,
}) => showFadingPopup<T>(
  context: context,
  dialog: true,
  barrierDismissible: barrierDismissible,
  builder: (context) {
    final theme = rounded
        ? roundedPopupTheme(Theme.of(context))
        : Theme.of(context);
    final menu = theme.popupMenuTheme;
    final dialog = DialogTheme(
      data: DialogTheme.of(context).copyWith(
        backgroundColor: menu.color,
        surfaceTintColor: menu.surfaceTintColor,
        shape: menu.shape,
        elevation: menu.elevation,
        shadowColor: menu.shadowColor,
      ),
      child: Builder(builder: builder),
    );
    return rounded ? Theme(data: theme, child: dialog) : dialog;
  },
);

/// Lay out the complete panel before fading it in. Flutter's default popup
/// route animates width, height and each entry independently.
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required List<Widget> items,
  PopupMenuPosition position = PopupMenuPosition.over,
  Offset offset = Offset.zero,
  double maxWidth = 280,
}) {
  final box = context.findRenderObject()! as RenderBox;
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final origin = box.localToGlobal(offset, ancestor: overlay);
  final anchor = origin & box.size;
  final bounds = BoxConstraints(minWidth: 112, maxWidth: maxWidth);
  return showFadingPopup<T>(
    context: context,
    builder: (ctx) {
      final media = MediaQuery.of(ctx);
      return CustomSingleChildLayout(
        delegate: _MenuPlacement(
          anchor,
          position,
          bounds,
          media.viewPadding + media.viewInsets + const EdgeInsets.all(8),
        ),
        child: themes.wrap(AppMenuSurface(items: items)),
      );
    },
  );
}

class AppMenuSurface extends StatelessWidget {
  const AppMenuSurface({required this.items, super.key});
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final strings = MaterialLocalizations.of(context);
    final padding =
        PopupMenuTheme.of(context).menuPadding ??
        const EdgeInsets.symmetric(vertical: 8);
    return Semantics(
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
    );
  }
}

class _MenuPlacement extends SingleChildLayoutDelegate {
  const _MenuPlacement(this.anchor, this.position, this.bounds, this.insets);
  final Rect anchor;
  final PopupMenuPosition position;
  final BoxConstraints bounds;
  final EdgeInsets insets;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      bounds.enforce(constraints.deflate(insets).loosen());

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
      bounds != old.bounds ||
      anchor != old.anchor ||
      position != old.position ||
      insets != old.insets;
}

class AppMenuButton<T> extends StatelessWidget {
  const AppMenuButton({
    super.key,
    required this.itemBuilder,
    required this.onSelected,
    this.enabled = true,
    this.position = PopupMenuPosition.over,
    this.offset = Offset.zero,
    this.maxWidth = 280,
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
  final double maxWidth;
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
        maxWidth: maxWidth,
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
