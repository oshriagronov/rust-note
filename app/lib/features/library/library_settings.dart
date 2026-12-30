import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../bridge/generated/api.dart';
import '../../inline_choice.dart';
import '../../popup_menu.dart';
import '../../platform/app_updates.dart';
import '../../platform/file_share.dart';
import 'editor_settings.dart';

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
    EditorDefaults? editor,
    AppearanceMode? appearance,
    NotebookView? view,
    NotebookSort? sortBy,
    bool? ascending,
    bool? fingerDrawing,
    List<ToolPresets>? presets,
    List<ToolSelection>? toolSelections,
  }) => LocalPreferences(
    editor: editor ?? this.editor,
    appearance: appearance ?? this.appearance,
    view: view ?? this.view,
    sortBy: sortBy ?? this.sortBy,
    ascending: ascending ?? this.ascending,
    leftHanded: leftHanded,
    presets: presets ?? this.presets,
    toolSelections: toolSelections ?? this.toolSelections,
    fingerDrawing: fingerDrawing ?? this.fingerDrawing,
  );
}

Future<bool> confirmNotebookDeletion(
  BuildContext context,
  String title, {
  bool permanent = false,
}) async {
  String label(String en, String he) => libraryLabel(context, en, he);
  return await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            permanent
                ? label(
                    'Permanently delete “$title”?',
                    'למחוק את ״$title״ לצמיתות?',
                  )
                : label('Delete “$title”?', 'למחוק את ״$title״?'),
          ),
          content: Text(
            permanent
                ? label('This cannot be undone.', 'לא ניתן לבטל פעולה זו.')
                : label(
                    'You can recover this notebook in Settings under Recently deleted.',
                    'ניתן לשחזר את המחברת בהגדרות תחת ״נמחקו לאחרונה״.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(label('Cancel', 'ביטול')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                permanent
                    ? label('Delete permanently', 'מחיקה לצמיתות')
                    : label('Delete', 'מחיקה'),
              ),
            ),
          ],
        ),
      ) ??
      false;
}

enum _Subject { appearance, editor, about, backup, deleted }

class LibrarySettings extends StatefulWidget {
  const LibrarySettings({
    required this.initial,
    required this.save,
    required this.library,
    required this.onChanged,
    required this.warnDurability,
    this.availableUpdate,
    this.openAbout = false,
    super.key,
  });
  final LocalPreferences initial;
  final Future<void> Function(LocalPreferences) save;
  final NotebookLibrary library;
  final ValueChanged<WorkspaceState> onChanged;
  final VoidCallback warnDurability;
  final AppRelease? availableUpdate;
  final bool openAbout;

  @override
  State<LibrarySettings> createState() => _LibrarySettingsState();
}

class _LibrarySettingsState extends State<LibrarySettings> {
  late var _preferences = widget.initial;
  late var _subject = widget.openAbout ? _Subject.about : _Subject.appearance;
  late AppRelease? _availableUpdate = widget.availableUpdate;
  late final _automaticPreference = automaticUpdateChecks();
  bool? _automaticOverride;
  bool _savingAutomatic = false;
  bool _checkingUpdate = false;
  bool _openingUpdate = false;
  double _downloadProgress = 0;
  String? _updateStatus;
  bool _busy = false;
  EditorSection? _section;
  bool _saving = false;
  late var _saved = widget.initial;

  // Coalesce rapid edits without letting an older write finish last.
  Future<void> _change(LocalPreferences next) async {
    setState(() => _preferences = next);
    if (_saving) return;
    setState(() => _saving = true);
    try {
      while (mounted && !identical(_saved, _preferences)) {
        final snapshot = _preferences;
        await widget.save(snapshot);
        _saved = snapshot;
      }
    } catch (error) {
      if (!mounted) return;
      final retry = _preferences;
      final failedAt = _saved;
      setState(() => _preferences = _saved);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            label('Could not save settings', 'לא ניתן לשמור את ההגדרות'),
          ),
          action: SnackBarAction(
            label: label('Retry', 'ניסיון חוזר'),
            onPressed: () {
              if (mounted &&
                  identical(_saved, _preferences) &&
                  identical(_saved, failedAt)) {
                _change(retry);
              }
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<List<LibraryEntry>>? _deleted;

  String label(String en, String he) => libraryLabel(context, en, he);

  Future<void> _run(Future<void> Function() action, String failure) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$failure\n$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _refreshDeleted() {
    final request = widget.library.recentlyDeleted();
    setState(() {
      _deleted = request;
    });
  }

  Future<void> _changeDeleted(
    LibraryEntry book, {
    required bool permanent,
  }) async {
    if (permanent &&
        !await confirmNotebookDeletion(context, book.title, permanent: true)) {
      return;
    }
    if (!mounted) return;
    await _run(() async {
      final library = widget.library;
      try {
        final durable = permanent
            ? await library.purgeDeleted(id: book.id)
            : await library.recoverDeleted(id: book.id);
        if (!mounted) return;
        if (!durable) widget.warnDurability();
        if (!permanent) {
          final workspace = await library.workspace();
          if (mounted) widget.onChanged(workspace);
        }
      } finally {
        if (mounted) _refreshDeleted();
      }
    }, label('Could not update the library', 'לא ניתן לעדכן את הספרייה'));
  }

  @override
  Widget build(BuildContext context) {
    final dark = switch (_preferences.appearance) {
      AppearanceMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
      AppearanceMode.dark => true,
      AppearanceMode.light => false,
    };
    final colors = appColors(dark ? Brightness.dark : Brightness.light);
    final ink = colors.primary;
    final background = dark ? const Color(0xff111111) : const Color(0xfff5f5f5);
    final subjects = {
      _Subject.appearance: (
        Icons.contrast_rounded,
        label('Appearance', 'מראה'),
      ),
      _Subject.editor: (
        Icons.edit_note_rounded,
        label('Note editor', 'עורך המחברות'),
      ),
      _Subject.about: (Icons.info_outline_rounded, label('About', 'אודות')),
      _Subject.backup: (
        Icons.settings_backup_restore,
        label('Backup and restore', 'גיבוי ושחזור'),
      ),
      _Subject.deleted: (
        Icons.delete_outline_rounded,
        label('Recently deleted', 'נמחקו לאחרונה'),
      ),
    };
    final narrow = MediaQuery.sizeOf(context).width < 640;
    return PopScope(
      canPop: !_busy && !_saving && _section == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _section != null) setState(() => _section = null);
      },
      child: Theme(
        data: appTheme(colors),
        child: Scaffold(
          backgroundColor: background,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(8, 10, 20, 10),
                  child: Row(
                    children: [
                      BackButton(
                        onPressed: () {
                          if (_section != null) {
                            setState(() => _section = null);
                          } else if (!_busy && !_saving) {
                            Navigator.pop(context);
                          }
                        },
                      ),
                      Expanded(
                        child: Text(
                          label('Settings', 'הגדרות'),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: ink.withValues(alpha: .10)),
                Expanded(
                  child: Row(
                    children: [
                      SizedBox(
                        width: narrow
                            ? 72
                            : MediaQuery.sizeOf(context).width
                                      .clamp(720, 1000) *
                                  .27,
                        child: ListView(
                          padding: EdgeInsets.symmetric(
                            horizontal: narrow ? 8 : 14,
                            vertical: 24,
                          ),
                          children: [
                            for (final entry in subjects.entries)
                              _menuItem(
                                entry.key,
                                entry.value.$1,
                                entry.value.$2,
                                narrow,
                                ink,
                              ),
                          ],
                        ),
                      ),
                      VerticalDivider(
                        width: 1,
                        color: ink.withValues(alpha: .10),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: ListView(
                              key: ValueKey((_subject, _section)),
                              padding: EdgeInsets.symmetric(
                                horizontal: narrow ? 12 : 28,
                                vertical: 28,
                              ),
                              children: [
                                if (_section != null)
                                  Text(
                                    _section!.nameFor(label),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  )
                                else
                                  Text(
                                    subjects[_subject]!.$2,
                                    style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -.5,
                                    ),
                                  ),
                                const SizedBox(height: 24),
                                ...switch (_subject) {
                                  _Subject.appearance => _appearance(),
                                  _Subject.editor => _editor(),
                                  _Subject.about => _about(),
                                  _Subject.backup => _backup(),
                                  _Subject.deleted => [_recentlyDeleted()],
                                },
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuItem(
    _Subject subject,
    IconData icon,
    String name,
    bool narrow,
    Color ink,
  ) {
    final selected = subject == _subject;
    void select() => setState(() {
      _subject = subject;
      _section = null;
      if (subject == _Subject.deleted) {
        _deleted = widget.library.recentlyDeleted();
      }
    });
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? ink.withValues(alpha: .10) : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          clipBehavior: Clip.antiAlias,
          child: narrow
              ? IconButton(
                  tooltip: name,
                  onPressed: _busy ? null : select,
                  icon: Icon(icon),
                )
              : InkWell(
                  onTap: _busy ? null : select,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 15,
                      horizontal: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(icon, size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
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

  Widget _themeChoice(AppearanceMode mode, String name, IconData icon) {
    final selected = _preferences.appearance == mode;
    return Expanded(
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          final foreground = selected ? scheme.onPrimary : scheme.onSurface;
          return Semantics(
            selected: selected,
            button: true,
            child: Material(
              color: selected ? scheme.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _busy
                    ? null
                    : () => _change(_preferences.withChanges(appearance: mode)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    children: [
                      Icon(icon, color: foreground),
                      const SizedBox(height: 6),
                      Text(
                        name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: foreground,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _group(String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
        child: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      Material(
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (index, row) in rows.indexed) ...[
              if (index > 0)
                const Divider(height: 1, indent: 16, endIndent: 16),
              row,
            ],
          ],
        ),
      ),
      const SizedBox(height: 26),
    ],
  );

  Widget _appearanceSwitch(
    String en,
    String he,
    bool value,
    EditorDefaults Function(EditorDefaults, bool) update,
  ) => SwitchListTile(
    title: Text(label(en, he)),
    value: value,
    onChanged: _busy
        ? null
        : (enabled) => _change(
            _preferences.withChanges(
              editor: update(_preferences.editor ?? defaultEditor, enabled),
            ),
          ),
  );

  List<Widget> _appearance() {
    final d = _preferences.editor ?? defaultEditor;
    return [
      _group(label('Theme', 'ערכת נושא'), [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _themeChoice(
                AppearanceMode.system,
                label('System', 'לפי המערכת'),
                Icons.brightness_auto_outlined,
              ),
              _themeChoice(
                AppearanceMode.light,
                label('Light', 'בהיר'),
                Icons.light_mode_outlined,
              ),
              _themeChoice(
                AppearanceMode.dark,
                label('Dark', 'כהה'),
                Icons.dark_mode_outlined,
              ),
            ],
          ),
        ),
      ]),
      _group(label('Note view', 'תצוגת המחברת'), [
        _option(
          label('Notebook toolbar', 'סרגל המחברת'),
          d.toolbarAtTop,
          {false: label('Side', 'בצד'), true: label('Top', 'למעלה')},
          (value) =>
              _preferences.withChanges(editor: d.copyWith(toolbarAtTop: value)),
        ),
        _appearanceSwitch(
          'Content matches theme',
          'תוכן בהתאם לערכת הנושא',
          d.contentMatchesTheme,
          (d, v) => d.copyWith(contentMatchesTheme: v),
        ),
        _appearanceSwitch(
          'Keep device awake',
          'השארת המכשיר ער',
          d.keepDeviceAwake,
          (d, v) => d.copyWith(keepDeviceAwake: v),
        ),
        _appearanceSwitch(
          'Hide status bar in note view',
          'הסתרת שורת המצב בתצוגת המחברת',
          d.hideStatusBar,
          (d, v) => d.copyWith(hideStatusBar: v),
        ),
        _appearanceSwitch(
          'Hide navigation bar in note view',
          'הסתרת סרגל הניווט בתצוגת המחברת',
          d.hideNavigationBar,
          (d, v) => d.copyWith(hideNavigationBar: v),
        ),
      ]),
      _group(label('Library', 'ספרייה'), [
        _option(label('Library view', 'תצוגת ספרייה'), _preferences.view, {
          NotebookView.grid: label('Grid', 'רשת'),
          NotebookView.list: label('List', 'רשימה'),
        }, (value) => _preferences.withChanges(view: value)),
        _option(label('Sort by', 'מיון לפי'), _preferences.sortBy, {
          for (final sort in NotebookSort.values)
            sort: sortLabel(context, sort),
        }, (value) => _preferences.withChanges(sortBy: value)),
        _option(label('Sort order', 'סדר מיון'), _preferences.ascending, {
          true: label('Ascending', 'עולה'),
          false: label('Descending', 'יורד'),
        }, (value) => _preferences.withChanges(ascending: value)),
      ]),
    ];
  }

  List<Widget> _editor() {
    final defaults = _preferences.editor ?? defaultEditor;
    if (_section case final section?) {
      return [
        EditorSettings(
          section: section,
          defaults: defaults,
          fingerDrawing: _preferences.fingerDrawing,
          onChanged: (value) =>
              _change(_preferences.withChanges(editor: value)),
          onFinger: (value) =>
              _change(_preferences.withChanges(fingerDrawing: value)),
        ),
      ];
    }
    Widget link(EditorSection section, {String? value}) => ListTile(
      title: Text(section.nameFor(label)),
      subtitle: value == null
          ? null
          : Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => setState(() => _section = section),
    );
    return [
      _group(label('Document defaults', 'ברירות מחדל למסמכים'), [
        link(EditorSection.template, value: paperName(defaults.paper, label)),
        link(EditorSection.title, value: defaults.noteTitle(context)),
      ]),
      _group(label('More options', 'אפשרויות נוספות'), [
        link(EditorSection.typing),
        link(EditorSection.handwriting),
        link(EditorSection.gestures),
      ]),
    ];
  }

  static const _repositoryUrl = 'https://github.com/oshriagronov/rust-note';

  Future<void> _openProjectLink({bool privacy = false}) async {
    try {
      if (await launchUrl(
        Uri.parse(
          privacy ? '$_repositoryUrl/blob/main/PRIVACY.md' : _repositoryUrl,
        ),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on PlatformException {
      // Keep the address visible if the system cannot open a browser.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          privacy
              ? label(
                  'Could not open the privacy policy.',
                  'לא ניתן לפתוח את מדיניות הפרטיות.',
                )
              : label(
                  'Could not open the GitHub repository.',
                  'לא ניתן לפתוח את מאגר הקוד ב-GitHub.',
                ),
        ),
      ),
    );
  }

  Future<void> _setAutomaticChecks(bool enabled) async {
    setState(() => _savingAutomatic = true);
    try {
      await setAutomaticUpdateChecks(enabled);
      if (mounted) setState(() => _automaticOverride = enabled);
    } catch (_) {
      if (mounted) {
        setState(
          () => _updateStatus = label(
            'Could not save update settings.',
            'לא ניתן לשמור את הגדרות העדכון.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingAutomatic = false);
    }
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _checkingUpdate = true;
      _updateStatus = null;
    });
    try {
      final release = await checkForAppUpdate();
      if (!mounted) return;
      setState(() {
        _availableUpdate = release;
        if (release == null) {
          _updateStatus = label(
            'Rust Note is up to date.',
            'Rust Note מעודכנת.',
          );
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _updateStatus = label(
            'Could not check for updates. Try again.',
            'לא ניתן לבדוק עדכונים. נסו שוב.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openUpdate(AppRelease release) async {
    setState(() {
      _openingUpdate = true;
      _downloadProgress = 0;
      _updateStatus = null;
    });
    try {
      final opened = await installAndroidUpdate(release, (progress) {
        if (mounted && (progress == 1 || progress - _downloadProgress >= .01)) {
          setState(() => _downloadProgress = progress);
        }
      });
      if (mounted && !opened) {
        setState(
          () => _updateStatus = label(
            'Allow installs from Rust Note to continue.',
            'כדי להמשיך, אפשרו התקנה מ-Rust Note.',
          ),
        );
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(
        () => _updateStatus = error.code == 'incompatible_update'
            ? label(
                'This update is incompatible with the installed copy.',
                'העדכון אינו תואם לגרסה המותקנת.',
              )
            : label(
                'Could not open the installer.',
                'לא ניתן לפתוח את המתקין.',
              ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _updateStatus = label(
            'Could not prepare the update. Try again.',
            'לא ניתן להכין את העדכון. נסו שוב.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingUpdate = false);
    }
  }

  Widget _updates() => _group(label('Updates', 'עדכונים'), [
    FutureBuilder<bool>(
      future: _automaticPreference,
      builder: (context, snapshot) => SwitchListTile(
        title: Text(
          label(
            'Check for new version automatically',
            'בדיקה אוטומטית של גרסאות חדשות',
          ),
        ),
        value: _automaticOverride ?? snapshot.data ?? false,
        onChanged: snapshot.hasData && !_savingAutomatic
            ? _setAutomaticChecks
            : null,
      ),
    ),
    ListTile(
      title: Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton(
          onPressed: _checkingUpdate || _openingUpdate ? null : _checkForUpdate,
          child: Text(
            _checkingUpdate
                ? label('Checking for updates…', 'מתבצעת בדיקת עדכונים…')
                : label('Check for update', 'בדיקה אם יש עדכון'),
          ),
        ),
      ),
      subtitle: _updateStatus == null
          ? null
          : Semantics(liveRegion: true, child: Text(_updateStatus!)),
    ),
    if (_availableUpdate case final release?)
      ListTile(
        title: Text(
          label(
            'Version ${release.version} is available',
            'גרסה ${release.version} זמינה',
          ),
        ),
        subtitle: _openingUpdate
            ? LinearProgressIndicator(
                value: _downloadProgress == 1 ? null : _downloadProgress,
                semanticsLabel: label('Preparing update', 'העדכון בהכנה'),
              )
            : null,
        trailing: TextButton(
          onPressed: _openingUpdate || _checkingUpdate
              ? null
              : () => _openUpdate(release),
          child: Text(label('Download update', 'הורדת עדכון')),
        ),
      ),
  ]);

  Future<void> _exportLibrary(BuildContext tile, {required bool pdf}) {
    final box = tile.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    return _run(() async {
      final state = await widget.library.workspace();
      if (!mounted) return;
      if (state.notebooks.isEmpty &&
          state.unreadableNotebooks == 0 &&
          (pdf || state.folders.isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(label('Nothing to export', 'אין מה לייצא'))),
        );
        return;
      }
      await exportFile(
        type: pdf ? ExportFileType.zip : ExportFileType.backup,
        title: pdf ? 'Rust Note PDFs' : 'Rust Note Backup',
        saveBackup: true,
        origin: origin,
        write: (file, _) =>
            widget.library.exportLibrary(destination: file.path, pdf: pdf),
      );
    }, label('Could not export the library', 'לא ניתן לייצא את הספרייה'));
  }

  Future<void> _restoreLibrary() => _run(
    () async {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            extensions: ['rustnote'],
            mimeTypes: ['application/octet-stream', 'application/zip'],
            uniformTypeIdentifiers: ['org.rustnote.notebook-backup'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final name = file.name.toLowerCase();
      // Some Android providers rename .rustnote files using their MIME type.
      if (!name.endsWith('.rustnote') &&
          !(Platform.isAndroid &&
              (name.endsWith('.zip') || name.endsWith('.bin')))) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              label(
                'Choose a .rustnote library backup. To import a notebook, use + → Import.',
                'יש לבחור גיבוי ספרייה מסוג ‎.rustnote. לייבוא מחברת יש לבחור ב־+ ואז בייבוא.',
              ),
            ),
          ),
        );
        return;
      }
      final durable = await widget.library.restoreLibrary(source: file.path);
      final state = await widget.library.workspace();
      if (!mounted) return;
      widget.onChanged(state);
      if (!durable) {
        widget.warnDurability();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(label('Library restored', 'הספרייה שוחזרה'))),
      );
    },
    label(
      'Could not restore the library backup',
      'לא ניתן לשחזר את גיבוי הספרייה',
    ),
  );

  List<Widget> _backup() => [
    if (_busy) const LinearProgressIndicator(),
    _group(label('Editable backup', 'גיבוי לעריכה'), [
      Builder(
        builder: (tile) => ListTile(
          leading: const Icon(Icons.save_alt),
          title: Text(label('Back up library', 'גיבוי הספרייה')),
          subtitle: Text(
            label(
              'Save all notebooks, canvases and folders in one .rustnote file. Recently deleted items are excluded.',
              'שמירת כל המחברות, הקנבסים והתיקיות בקובץ ‎.rustnote אחד, ללא פריטים שנמחקו לאחרונה.',
            ),
          ),
          onTap: _busy || _saving
              ? null
              : () => _exportLibrary(tile, pdf: false),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.restore),
        title: Text(label('Restore library', 'שחזור הספרייה')),
        subtitle: Text(
          label(
            'Add copies from a .rustnote library backup made on Android or iPad. Existing notebooks and folders stay unchanged.',
            'הוספת עותקים מגיבוי ספרייה מסוג ‎.rustnote שנוצר באנדרואיד או באייפד. המחברות והתיקיות הקיימות יישארו ללא שינוי.',
          ),
        ),
        onTap: _busy || _saving ? null : _restoreLibrary,
      ),
    ]),
    _group(label('PDF export', 'ייצוא PDF'), [
      Builder(
        builder: (tile) => ListTile(
          leading: const Icon(Icons.picture_as_pdf_outlined),
          title: Text(label('Export all as PDFs', 'ייצוא הכול כקובצי PDF')),
          subtitle: Text(
            label(
              'Save one PDF per notebook in a ZIP file. PDFs cannot restore editable notes.',
              'שמירת PDF לכל מחברת בקובץ ZIP אחד. אי אפשר לשחזר ממנו מחברות לעריכה.',
            ),
          ),
          onTap: _busy || _saving
              ? null
              : () => _exportLibrary(tile, pdf: true),
        ),
      ),
    ]),
  ];

  List<Widget> _about() => [
    if (supportsAppUpdates) _updates(),
    _group('Rust Note', [
      ListTile(
        title: Text(
          label(
            'An open-source notebook for handwriting on tablets.',
            'מחברת בקוד פתוח לכתיבה ביד בטאבלט.',
          ),
        ),
        subtitle: Text(
          label(
            'Your notebooks stay on this device. Export backups to keep a separate copy.',
            'המחברות נשמרות במכשיר הזה. מומלץ לייצא גיבויים כדי לשמור עותק נוסף.',
          ),
        ),
      ),
      ListTile(
        title: Text(label('GitHub repository', 'מאגר הקוד ב-GitHub')),
        subtitle: const Text(
          'github.com/oshriagronov/rust-note',
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.start,
        ),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => _openProjectLink(),
      ),
      ListTile(
        title: Text(label('Privacy policy', 'מדיניות פרטיות')),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => _openProjectLink(privacy: true),
      ),
      Builder(
        builder: (context) => ListTile(
          title: Text(label('Open-source licenses', 'רישיונות קוד פתוח')),
          trailing: const Icon(Icons.open_in_new),
          onTap: () =>
              showLicensePage(context: context, applicationName: 'Rust Note'),
        ),
      ),
    ]),
  ];

  Widget _recentlyDeleted() => FutureBuilder(
    future: _deleted,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return TextButton(
          onPressed: _refreshDeleted,
          child: Text(
            label(
              'Could not load notebooks. Try again',
              'טעינת המחברות נכשלה. נסו שוב',
            ),
          ),
        );
      }
      final books = snapshot.requireData;
      if (books.isEmpty) {
        return Padding(
          padding: const EdgeInsets.only(top: 64),
          child: Column(
            children: [
              const Icon(Icons.delete_outline_rounded, size: 48),
              const SizedBox(height: 12),
              Text(
                label(
                  'No recently deleted notebooks',
                  'אין מחברות שנמחקו לאחרונה',
                ),
              ),
            ],
          ),
        );
      }
      return _group(label('Notebooks', 'מחברות'), [
        for (final book in books)
          ListTile(
            key: ValueKey(book.id),
            title: Text(book.title),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: label('Recover', 'שחזור'),
                  onPressed: _busy
                      ? null
                      : () => _changeDeleted(book, permanent: false),
                  icon: const Icon(Icons.restore),
                ),
                IconButton(
                  tooltip: label('Delete permanently', 'מחיקה לצמיתות'),
                  onPressed: _busy
                      ? null
                      : () => _changeDeleted(book, permanent: true),
                  icon: Icon(
                    Icons.delete_forever_outlined,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ),
          ),
      ]);
    },
  );

  Widget _option<T>(
    String title,
    T selected,
    Map<T, String> options,
    LocalPreferences Function(T) update,
  ) => options.length == 2
      ? InlineChoice<T>(
          label: title,
          value: selected,
          options: options,
          onChanged: _busy ? null : (value) => _change(update(value)),
        )
      : ListTile(
          title: Text(title),
          trailing: PopupChoice<T>(
            value: selected,
            options: options,
            icon: const Icon(Icons.unfold_more_rounded, size: 20),
            onChanged: _busy ? null : (value) => _change(update(value)),
          ),
        );
}
