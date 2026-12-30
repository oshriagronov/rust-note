import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'app_palette.dart';
import 'bridge/generated/api.dart';
import 'bridge/local_notebook.dart';
import 'features/library/library_screen.dart';

void main() {
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'Red Hat Text': 'RedHatText-OFL',
      'Instrument Sans': 'InstrumentSans-OFL',
      'Source Code Pro': 'SourceCodePro-OFL',
      'Noto Sans Hebrew': 'NotoSansHebrew-OFL',
      'Lucide': 'Lucide-LICENSE',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString('assets/fonts/${entry.value}.txt'));
    }
  });
  runApp(const RustNoteApp());
}

class RustNoteApp extends StatefulWidget {
  const RustNoteApp({super.key, this.open = openLocalLibrary});

  final Future<NotebookLibrary> Function() open;

  @override
  State<RustNoteApp> createState() => _RustNoteAppState();
}

class _RustNoteAppState extends State<RustNoteApp> {
  ThemeMode _themeMode = ThemeMode.system;
  AppPalette _palette = AppPalette.studio;
  bool _chosen = false;

  @override
  void initState() {
    super.initState();
    _restorePalette();
  }

  Future<void> _restorePalette() async {
    try {
      final saved = await AppPalette.load();
      if (mounted && !_chosen && saved != _palette) {
        setState(() => _palette = saved);
      }
    } catch (_) {
      // A missing platform store must not prevent opening the library.
    }
  }

  void _selectPalette(AppPalette value) {
    if (!mounted) return;
    _chosen = true;
    setState(() => _palette = value);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rust Note',
      debugShowCheckedModeBanner: false,
      theme: _palette.theme(Brightness.light),
      darkTheme: _palette.theme(Brightness.dark),
      builder: (_, child) =>
          PaletteScope(value: _palette, select: _selectPalette, child: child!),
      themeMode: _themeMode,
      supportedLocales: const [Locale('en'), Locale('he')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: LibraryScreen(
        open: widget.open,
        onPreferences: (preferences) {
          final theme = switch (preferences.appearance) {
            AppearanceMode.system => ThemeMode.system,
            AppearanceMode.light => ThemeMode.light,
            AppearanceMode.dark => ThemeMode.dark,
          };
          if (theme != _themeMode) setState(() => _themeMode = theme);
        },
      ),
    );
  }
}
