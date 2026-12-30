import 'package:material_ui/material_ui.dart';

class InlineChoice<T> extends StatelessWidget {
  const InlineChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.showLabel = true,
  });
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    assert(options.length == 2 && options.containsKey(value));
    final colors = Theme.of(context).colorScheme;
    final track = Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Material(
        color: colors.surfaceContainerHighest,
        shape: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in options.entries)
                Flexible(
                  child: Semantics(
                    selected: value == option.key,
                    inMutuallyExclusiveGroup: true,
                    button: true,
                    child: Material(
                      shape: const StadiumBorder(),
                      elevation: value == option.key ? 2 : 0,
                      color: value == option.key
                          ? colors.primary
                          : Colors.transparent,
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: onChanged == null
                            ? null
                            : () {
                                if (value != option.key) onChanged!(option.key);
                              },
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: 40,
                            minWidth: 54,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Text(
                              option.value,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelLarge!
                                  .copyWith(
                                    color: value == option.key
                                        ? colors.onPrimary
                                        : colors.onSurface,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!showLabel) return track;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 12,
        overflowSpacing: 6,
        children: [
          ExcludeSemantics(
            child: Text(label, style: Theme.of(context).textTheme.titleMedium),
          ),
          track,
        ],
      ),
    );
  }
}
