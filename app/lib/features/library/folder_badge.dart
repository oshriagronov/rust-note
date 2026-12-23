import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';

class FolderBadge extends StatelessWidget {
  const FolderBadge({
    required this.folder,
    this.diameter = 24,
    this.sidebar = false,
    super.key,
  });

  final LibraryFolder folder;
  final double diameter;
  final bool sidebar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (folder.emoji case final marker?) {
      final symbol = SizedBox.square(
        dimension: diameter,
        child: FittedBox(child: Text(marker, semanticsLabel: folder.name)),
      );
      return sidebar
          ? symbol
          : Tooltip(
              message: folder.name,
              excludeFromSemantics: true,
              child: symbol,
            );
    }
    final rgb = folder.color;
    final accent = rgb == null ? colors.primary : Color(0xff000000 | rgb);
    final background = sidebar
        ? accent
        : Color.alphaBlend(accent.withValues(alpha: 0.20), colors.surface);
    final initial = folder.name.trim().toUpperCase().characters.first;
    final badge = SizedBox.square(
      dimension: diameter,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: background,
          border: sidebar
              ? null
              : Border.all(
                  color: Color.alphaBlend(
                    accent.withValues(alpha: 0.7),
                    colors.outline,
                  ),
                  width: 1.5,
                ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              initial,
              semanticsLabel: folder.name,
              style: theme.textTheme.labelSmall?.copyWith(
                color: sidebar
                    ? (accent.computeLuminance() > 0.179
                          ? Colors.black
                          : Colors.white)
                    : colors.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
    return sidebar
        ? badge
        : Tooltip(
            message: folder.name,
            excludeFromSemantics: true,
            child: badge,
          );
  }
}
