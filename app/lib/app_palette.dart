import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'popup_menu.dart';
import 'studio_theme.dart';

enum AppPalette {
  studio('Studio', 'סטודיו', null),
  monochrome('Monochrome', 'שחור ולבן', null),
  ocean('Ocean', 'אוקיינוס', 0xff00669e),
  indigo('Indigo', 'אינדיגו', 0xff4245ad),
  lavender('Lavender', 'לבנדר', 0xff8151b5),
  orchid('Orchid', 'סחלב', 0xffa33488),
  rose('Rose', 'ורד', 0xffb12f53),
  terracotta('Terracotta', 'טרקוטה', 0xffb44627),
  amber('Amber', 'ענבר', 0xffcc8500),
  olive('Olive', 'זית', 0xff76851c),
  forest('Forest', 'יער', 0xff227542),
  lagoon('Lagoon', 'לגונה', 0xff007e7a),
  slate('Slate', 'צפחה', 0xff536476);

  const AppPalette(this.english, this.hebrew, this.seed);
  final String english;
  final String hebrew;
  final int? seed;

  // Avoid generating all schemes again whenever Settings rebuilds.
  static final _schemes = <(AppPalette, Brightness), ColorScheme>{};

  ColorScheme colors(Brightness brightness) =>
      _schemes.putIfAbsent((this, brightness), () => _buildColors(brightness));

  ColorScheme _buildColors(Brightness brightness) {
    if (this == studio) return studioColors(brightness);
    final rgb = seed;
    if (rgb == null) return appColors(brightness);
    return ColorScheme.fromSeed(
      seedColor: Color(rgb),
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    ).copyWith(surfaceTint: Colors.transparent);
  }

  ThemeData theme(Brightness brightness) => appTheme(
    colors(brightness),
    monochrome: this == monochrome,
    studio: this == studio,
  );

  static const _key = 'ui.palette';
  static Future<AppPalette> load() async {
    final saved = await SharedPreferencesAsync().getString(_key);
    return values.firstWhere((p) => p.name == saved, orElse: () => studio);
  }

  Future<void> save() => SharedPreferencesAsync().setString(_key, name);
}

class PaletteScope extends InheritedWidget {
  const PaletteScope({
    super.key,
    required this.value,
    required this.select,
    required super.child,
  });
  final AppPalette value;
  final ValueChanged<AppPalette> select;

  static PaletteScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaletteScope>();

  @override
  bool updateShouldNotify(PaletteScope oldWidget) => value != oldWidget.value;
}

class PalettePicker extends StatefulWidget {
  const PalettePicker({super.key});

  @override
  State<PalettePicker> createState() => _PalettePickerState();
}

class _PalettePickerState extends State<PalettePicker> {
  bool _saving = false;

  Future<void> _choose(PaletteScope scope, AppPalette palette) async {
    if (_saving || palette == scope.value) return;
    _saving = true;
    try {
      await palette.save();
      scope.select(palette);
    } catch (_) {
      if (mounted) {
        final he = Localizations.localeOf(context).languageCode == 'he';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              he ? 'שמירת ערכת הצבעים נכשלה' : 'Could not save color theme',
            ),
          ),
        );
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = PaletteScope.of(context);
    if (scope == null) return const SizedBox.shrink();
    final he = Localizations.localeOf(context).languageCode == 'he';
    String label(AppPalette p) => he ? p.hebrew : p.english;
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            he
                ? 'ערכת צבעים · ${label(scope.value)}'
                : 'Color theme · ${label(scope.value)}',
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final palette in AppPalette.values)
                Semantics(
                  selected: palette == scope.value,
                  inMutuallyExclusiveGroup: true,
                  child: IconButton(
                    tooltip: label(palette),
                    onPressed: () => _choose(scope, palette),
                    icon: _swatch(
                      palette.colors(brightness),
                      palette == scope.value,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _swatch(ColorScheme colors, bool selected) => CircleAvatar(
    radius: 16,
    backgroundColor: colors.primary,
    child: selected
        ? Icon(AppIcons.check, size: 20, color: colors.onPrimary)
        : null,
  );
}
