import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';

String libraryLabel(BuildContext context, String english, String hebrew) =>
    Localizations.localeOf(context).languageCode == 'he' ? hebrew : english;

String sortLabel(BuildContext context, NotebookSort sort) => switch (sort) {
  NotebookSort.name => libraryLabel(context, 'Name', 'שם'),
  NotebookSort.modified => libraryLabel(
    context,
    'Last modified',
    'עדכון אחרון',
  ),
  NotebookSort.created => libraryLabel(context, 'Date created', 'תאריך יצירה'),
};

extension PreferenceChanges on LocalPreferences {
  LocalPreferences withChanges({
    AppearanceMode? appearance,
    NotebookView? view,
    NotebookSort? sortBy,
    bool? ascending,
    bool? leftHanded,
    bool? fingerDrawing,
    List<ToolPresets>? presets,
  }) => LocalPreferences(
    appearance: appearance ?? this.appearance,
    view: view ?? this.view,
    sortBy: sortBy ?? this.sortBy,
    ascending: ascending ?? this.ascending,
    leftHanded: leftHanded ?? this.leftHanded,
    presets: presets ?? this.presets,
    fingerDrawing: fingerDrawing ?? this.fingerDrawing,
  );
}

class LibrarySettings extends StatefulWidget {
  const LibrarySettings({required this.initial, required this.save, super.key});

  final LocalPreferences initial;
  final Future<void> Function(LocalPreferences) save;

  @override
  State<LibrarySettings> createState() => _LibrarySettingsState();
}

class _LibrarySettingsState extends State<LibrarySettings> {
  late var _preferences = widget.initial;
  bool _saving = false;
  Object? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_preferences);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String label(String en, String he) => libraryLabel(context, en, he);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(label('Settings', 'הגדרות'))),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(
                padding: const EdgeInsetsDirectional.fromSTEB(24, 16, 24, 24),
                children: [
                  _option(
                    label('Appearance', 'מראה'),
                    _preferences.appearance,
                    {
                      AppearanceMode.system: label('System', 'לפי המערכת'),
                      AppearanceMode.light: label('Light', 'בהיר'),
                      AppearanceMode.dark: label('Dark', 'כהה'),
                    },
                    (value) => _preferences.withChanges(appearance: value),
                  ),
                  _option(
                    label('Library view', 'תצוגת ספרייה'),
                    _preferences.view,
                    {
                      NotebookView.grid: label('Grid', 'רשת'),
                      NotebookView.list: label('List', 'רשימה'),
                    },
                    (value) => _preferences.withChanges(view: value),
                  ),
                  _option(label('Sort by', 'מיון לפי'), _preferences.sortBy, {
                    for (final sort in NotebookSort.values)
                      sort: sortLabel(context, sort),
                  }, (value) => _preferences.withChanges(sortBy: value)),
                  _option(
                    label('Sort order', 'סדר מיון'),
                    _preferences.ascending,
                    {
                      true: label('Ascending', 'עולה'),
                      false: label('Descending', 'יורד'),
                    },
                    (value) => _preferences.withChanges(ascending: value),
                  ),
                  const Divider(height: 24),
                  _option(
                    label('Writing hand', 'יד כותבת'),
                    _preferences.leftHanded,
                    {
                      false: label('Right', 'ימין'),
                      true: label('Left', 'שמאל'),
                    },
                    (value) => _preferences.withChanges(leftHanded: value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(label('Draw with finger', 'כתיבה באצבע')),
                    value: _preferences.fingerDrawing,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            _preferences = _preferences.withChanges(
                              fingerDrawing: value,
                            );
                          }),
                  ),
                  if (_error case final error?)
                    Text(
                      '${label('Could not save settings', 'לא ניתן לשמור את ההגדרות')}\n$error',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(label('Save settings', 'שמירת הגדרות')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _option<T>(
    String title,
    T selected,
    Map<T, String> options,
    LocalPreferences Function(T) update,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    trailing: DropdownButton<T>(
      value: selected,
      items: [
        for (final entry in options.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: _saving
          ? null
          : (value) {
              if (value != null) setState(() => _preferences = update(value));
            },
    ),
  );
}
