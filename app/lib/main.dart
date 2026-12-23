import 'package:material_ui/material_ui.dart';

import 'bridge/generated/api.dart';
import 'bridge/local_notebook.dart';
import 'features/library/library_screen.dart';
import 'popup_menu.dart';

void main() => runApp(const RustNoteApp());

class RustNoteApp extends StatefulWidget {
  const RustNoteApp({super.key, this.open = openLocalLibrary});

  final Future<NotebookLibrary> Function() open;

  @override
  State<RustNoteApp> createState() => _RustNoteAppState();
}

class _RustNoteAppState extends State<RustNoteApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => appTheme(
      ColorScheme.fromSeed(
        seedColor: const Color(0xff564a83),
        brightness: brightness,
      ),
    );

    return MaterialApp(
      title: 'Rust Note',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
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
