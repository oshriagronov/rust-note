import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException;
import 'package:path_provider/path_provider.dart';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../inline_choice.dart';
import '../../popup_menu.dart';
import '../../platform/app_updates.dart';
import '../../platform/document_import.dart';
import '../../rendering/preview_cache.dart';
import '../editor/editor_controller.dart';
import '../editor/editor_screen.dart';
import '../editor/loading_page.dart';
import 'library_dialogs.dart';
import 'library_settings.dart';
import 'editor_settings.dart';
import 'library_sidebar.dart';
import 'notebook_gallery.dart';
import 'notebook_creation.dart';

enum _Kind { all, notebook, canvas }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    required this.open,
    required this.onPreferences,
    super.key,
  });

  final Future<NotebookLibrary> Function() open;
  final ValueChanged<LocalPreferences> onPreferences;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  _Kind _kind = _Kind.all;
  final _search = TextEditingController();
  final _expanded = <String>{};
  final _thumbnails = PreviewCache<(String, double), NotebookThumbnail>(
    80,
    (book) => strokesWeight(book.strokes),
  );
  NotebookLibrary? _library;
  WorkspaceState? _workspace;
  LocalPreferences? _preferences;
  Future<void> _workspaceSaves = Future.value();
  final _openEditors = <EditorController>{};
  final _viewedPages = <_ViewedPageSave>{};
  late final AppLifecycleListener _lifecycle;
  LibraryFilter _filter = LibraryFilter.all;
  LibraryFolder? _folder;
  Object? _loadError;
  bool _busy = false;
  AppRelease? _availableUpdate;
  bool _openingBook = false;
  bool _sidebarCollapsed = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        for (final location in _viewedPages) {
          unawaited(location.flush());
        }
      },
    );
    _inbox.setMethodCallHandler((call) async {
      if (call.method == 'available') _checkInbox();
    });
    _search.addListener(_searchChanged);
    _open();
  }

  void _searchChanged() => setState(() {});

  Future<void> _open() async {
    setState(() => _loadError = null);
    NotebookLibrary? opened;
    try {
      opened = await widget.open();
      final workspace = await opened.workspace();
      if (!mounted) return;
      _library = opened;
      opened = null;
      _showWorkspace(workspace);
      _checkInbox();
      if (supportsAppUpdates) unawaited(_checkAutomaticUpdate());
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      opened?.dispose();
    }
  }

  void _showWorkspace(WorkspaceState workspace) {
    setState(() {
      final folders = {
        for (final folder in workspace.folders) folder.id: folder,
      };
      var selected = _folder;
      while (selected != null && !folders.containsKey(selected.id)) {
        final parentId = selected.parentId;
        selected = _workspace?.folders
            .where((item) => item.id == parentId)
            .firstOrNull;
      }
      _folder = folders[selected?.id];
      _expanded.retainAll(folders.keys);
      _workspace = workspace;
      _preferences = workspace.preferences;
    });
    final revisions = workspace.notebooks
        .map((book) => (book.id, book.modifiedMs))
        .toSet();
    _thumbnails.removeWhere((key) => !revisions.contains(key));
    widget.onPreferences(workspace.preferences);
  }

  Future<void> _change(Future<bool> Function(NotebookLibrary) command) async {
    final library = _library;
    if (library == null || _busy) return;
    setState(() => _busy = true);
    try {
      final durable = await command(library);
      if (!mounted) return;
      if (!durable) _warnDurability();
      final workspace = await library.workspace();
      if (mounted) _showWorkspace(workspace);
    } catch (error) {
      if (mounted) {
        _message(
          _label('Could not update the library', 'לא ניתן לעדכן את הספרייה'),
          error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _savePreferences(LocalPreferences preferences) =>
      _updatePreferences(
        (current) => preferences.withChanges(
          presets: current.presets,
          toolSelections:
              (current.editor ?? defaultEditor).fontRgb ==
                  (preferences.editor ?? defaultEditor).fontRgb
              ? current.toolSelections
              : current.toolSelections.where((s) => s.tool != 'text').toList(),
        ),
      );

  Future<void> _updatePreferences(
    LocalPreferences Function(LocalPreferences) update,
  ) => _queueWorkspaceSave(() async {
    final preferences = update(_preferences!);
    final durable = await _library!.setPreferences(preferences: preferences);
    if (!mounted) return;
    setState(() => _preferences = preferences);
    widget.onPreferences(preferences);
    if (!durable) _warnDurability();
  });

  Future<void> _queueWorkspaceSave(Future<void> Function() write) {
    final save = _workspaceSaves.then((_) => write());
    _workspaceSaves = save.catchError((Object _) {});
    return save;
  }

  Future<void> _saveToolPreferences(
    ToolSelection selection,
    ToolPresets? preset,
  ) async {
    try {
      await _updatePreferences(
        (current) => current.withChanges(
          toolSelections: [
            for (final saved in current.toolSelections)
              if (saved.tool != selection.tool) saved,
            selection,
          ],
          presets: preset == null
              ? null
              : [
                  for (final saved in current.presets)
                    if (saved.tool != preset.tool) saved,
                  preset,
                ],
        ),
      );
    } catch (error) {
      if (mounted) {
        _message(
          _label('Could not save tool settings', 'לא ניתן לשמור הגדרות כלים'),
          error,
        );
      }
    }
  }

  Future<void> _changePreferences(LocalPreferences preferences) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _savePreferences(preferences);
    } catch (error) {
      if (mounted) {
        _message(
          _label('Could not save settings', 'לא ניתן לשמור את ההגדרות'),
          error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newNotebook(CreationAction type) async {
    if (type == CreationAction.importFile) return _importFile();
    final folder = _folder;
    final suggested = (_preferences?.editor ?? defaultEditor).noteTitle(
      context,
    );
    final title = suggested.isEmpty ? defaultEditor.title : suggested;
    String? createdId;
    await _change((library) async {
      final change = type == CreationAction.canvas
          ? await library.createCanvas(title: title, folderId: folder?.id)
          : folder == null
          ? await library.create(title: title)
          : await library.createInFolder(title: title, folderId: folder.id);
      createdId = change.entry.id;
      if (mounted) {
        _search.clear();
        if (folder == null && _filter != LibraryFilter.all) {
          setState(() => _filter = LibraryFilter.all);
        }
      }
      return change.durable;
    });
    final id = createdId;
    if (mounted && id != null) await _openBook(id);
  }

  Future<void> _editFolder({
    LibraryFolder? folder,
    String? parentId,
    bool renameOnly = false,
  }) async {
    final edit = await folderDialog(
      context,
      folder: folder,
      nested: parentId != null,
      renameOnly: renameOnly,
      onDelete: folder == null ? null : () => _deleteFolder(folder),
    );
    if (edit == null || !mounted) return;
    await _change((library) async {
      if (folder != null) {
        return library.editFolder(
          id: folder.id,
          name: edit.name,
          color: edit.color,
          emoji: edit.emoji,
        );
      }
      final durable = await library.createFolder(
        name: edit.name,
        parentId: parentId,
        color: edit.color,
        emoji: edit.emoji,
      );
      if (mounted && parentId != null) setState(() => _expanded.add(parentId));
      return durable;
    });
  }

  Future<({String? folder})?> _pickDestination(
    String? current, {
    String? movingFolderId,
  }) => moveDestinationDialog(
    context,
    _workspace!.folders,
    current: current,
    movingFolderId: movingFolderId,
    createFolder: () async {
      await _editFolder();
      return _workspace!.folders;
    },
  );

  Future<void> _moveFolder(LibraryFolder folder) async {
    final target = await _pickDestination(
      folder.parentId,
      movingFolderId: folder.id,
    );
    if (!mounted || target == null || target.folder == folder.parentId) return;
    await _change((library) async {
      final durable = await library.moveFolder(
        id: folder.id,
        parentId: target.folder,
      );
      // Reveal the new path even when the picker opened a collapsed branch.
      if (mounted) {
        final parents = {for (final f in _workspace!.folders) f.id: f.parentId};
        var id = target.folder;
        while (id != null) {
          _expanded.add(id);
          id = parents[id];
        }
      }
      return durable;
    });
  }

  Future<void> _notebookAction(
    WorkspaceBook book,
    NotebookAction action,
  ) async {
    switch (action) {
      case NotebookAction.favorite:
        await _change(
          (library) =>
              library.setFavorite(id: book.id, favorite: !book.favorite),
        );
      case NotebookAction.move:
        final target = await _pickDestination(book.folderId);
        if (target != null && mounted && target.folder != book.folderId) {
          await _change(
            (library) =>
                library.moveNotebook(id: book.id, folderId: target.folder),
          );
        }
      case NotebookAction.rename:
        final title = (await notebookTitleDialog(
          context,
          initial: book.title,
        ))?.name;
        if (title != null && mounted && title != book.title) {
          await _change(
            (library) async =>
                (await library.rename(id: book.id, title: title)).durable,
          );
        }
      case NotebookAction.delete:
        if (await confirmNotebookDeletion(context, book.title) && mounted) {
          await _change((library) => library.delete(id: book.id));
        }
    }
  }

  Future<void> _deleteFolder(LibraryFolder folder) async {
    final workspace = _workspace!;
    final mode = await confirmFolderDeletion(
      context,
      folder: folder,
      parent: workspace.folders
          .where((item) => item.id == folder.parentId)
          .firstOrNull,
      hasContents:
          workspace.folders.any((item) => item.parentId == folder.id) ||
          workspace.notebooks.any((book) => book.folderId == folder.id),
    );
    if (mode == null || !mounted) return;
    await _change((library) => library.deleteFolder(id: folder.id, mode: mode));
  }

  void _showAllAfterImport() {
    _search.clear();
    setState(() {
      _folder = null;
      _filter = LibraryFilter.all;
    });
  }

  Future<void> _importFile() async {
    final library = _library;
    if (library == null || _busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            extensions: ['pdf', 'pptx', 'note'],
            mimeTypes: [
              'application/pdf',
              'application/vnd.openxmlformats-officedocument.presentationml.presentation',
              'application/octet-stream',
              'application/gzip',
            ],
            uniformTypeIdentifiers: [
              'com.adobe.pdf',
              'org.openxmlformats.presentationml.presentation',
              'org.rustnote.editable-notebook',
              'org.rustnote.notebook-backup',
            ],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final name = file.name.toLowerCase();
      if (name.endsWith('.pdf') || name.endsWith('.pptx')) {
        await _importDocument(file, file.name, fromPicker: true);
        return;
      }
      // Android providers may give custom files a generic extension. Older
      // single-notebook .rustnote files also use the gzip archive format.
      if (!name.endsWith('.note')) {
        final header = await file
            .openRead(0, 2)
            .expand((chunk) => chunk)
            .toList();
        if (!mounted) return;
        if (header.length != 2 || header[0] != 0x1f || header[1] != 0x8b) {
          _message(
            _label(
              'Choose a PDF, PPTX or .note file. Restore library backups in Settings.',
              'יש לבחור קובץ PDF, PPTX או ‎.note. שחזור גיבוי ספרייה זמין בהגדרות.',
            ),
          );
          return;
        }
      }
      final restored = await library.restoreBackup(source: file.path);
      if (!mounted) return;
      final workspace = await library.workspace();
      if (!mounted) return;
      _showAllAfterImport();
      _showWorkspace(workspace);
      if (restored.durable) {
        _message(_label('Notebook imported', 'המחברת יובאה'));
      } else {
        _warnDurability();
      }
    } catch (error) {
      if (mounted) {
        _message(
          _label('Could not import the notebook', 'לא ניתן לייבא את המחברת'),
          error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importDocument(
    XFile file,
    String filename, {
    bool fromPicker = false,
  }) async {
    final name = filename
        .replaceFirst(RegExp(r'\.(pdf|pptx)$', caseSensitive: false), '')
        .trim();
    final title = name.isEmpty
        ? _label('Imported document', 'מסמך מיובא')
        : String.fromCharCodes(name.runes.take(250));
    ImportedDocument? created;
    await renderDocument(context, file, 256, (paths) async {
      created = await _library!.importDocument(title: title, paths: paths);
    });
    final imported = created;
    if (imported == null) return;
    if (!mounted) {
      imported.session.dispose();
      return;
    }
    if (fromPicker) _showAllAfterImport();
    if (!imported.durable) _warnDurability();
    unawaited(_showBook(imported.id, imported.session));
  }

  static const _inbox = MethodChannel('org.rustnote/inbox');
  bool _reading = false;
  bool _pending = false;

  void _checkInbox() {
    if (_library == null) return;
    _pending = true;
    if (!_reading) unawaited(_drainInbox());
  }

  Future<void> _drainInbox() async {
    _reading = true;
    try {
      while (mounted && _pending) {
        _pending = false;
        Directory? directory;
        try {
          directory = await (await getTemporaryDirectory()).createTemp(
            'rn-open-',
          );
          if (!mounted) return;
          final source = await _inbox.invokeMapMethod<String, String>(
            'take',
            directory.path,
          );
          if (source == null || !mounted) continue;
          _pending = true;
          await _importDocument(XFile(source['path']!), source['name']!);
        } on MissingPluginException {
          return;
        } catch (error) {
          if (mounted) {
            _message(
              _label('Cannot open this document', 'לא ניתן לפתוח את המסמך'),
            );
          }
        } finally {
          try {
            await directory?.delete(recursive: true);
          } on FileSystemException {
            // The system can reclaim temporary files.
          }
        }
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> _openBook(String id) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _openingBook = true;
    });
    try {
      await _showBook(id);
    } finally {
      _openingBook = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showBook(String id, [NotebookSession? imported]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final content = ValueNotifier<Widget>(const LoadingPage());
    final route = MaterialPageRoute<void>(
      builder: (_) => ValueListenableBuilder<Widget>(
        valueListenable: content,
        builder: (_, child, _) => child,
      ),
    );
    final navigator = Navigator.of(context);
    unawaited(navigator.push(route));
    try {
      final loading = _loadBook(id, imported, route, content);
      // Back during loading frees the library immediately. A late session
      // is disposed by _loadBook without installing an editor. Once editing
      // begins, wait for the normal save and shutdown sequence.
      await Future.any<void>([
        loading,
        route.completed.then((_) async {
          if (content.value is EditorScreen) await loading;
        }),
      ]);
    } finally {
      // A failed open may be underneath another incoming document.
      if (route.isActive) navigator.removeRoute(route);
      await route.completed;
      content.dispose();
    }
  }

  Future<void> _loadBook(
    String id,
    NotebookSession? imported,
    MaterialPageRoute<void> route,
    ValueNotifier<Widget> content,
  ) async {
    try {
      await _workspaceSaves.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      imported?.dispose();
      if (mounted && route.isActive) {
        _message(
          _label(
            'The library is still saving. Please try again.',
            'השמירה עדיין מתבצעת. נסו שוב.',
          ),
        );
      }
      return;
    }
    final library = _library;
    if (!mounted ||
        !route.isActive ||
        library == null ||
        _preferences == null) {
      imported?.dispose();
      return;
    }

    Object? recentError;
    try {
      final session = imported ?? await library.openNotebook(id: id);
      EditorController? editor;
      try {
        if (!mounted || !route.isActive) return;
        final pages = await session.pageSizes();
        if (!mounted || !route.isActive) return;
        final remembered = _workspace?.notebooks
            .where((book) => book.id == id)
            .firstOrNull
            ?.lastViewedPage;
        final page = remembered != null && pages.any((p) => p.id == remembered)
            ? await session.loadPage(pageId: remembered)
            : await session.loadSnapshot();
        if (!mounted || !route.isActive) return;
        final hasSelectionClipboard = await session.hasSelectionClipboard();
        if (!mounted || !route.isActive) return;
        try {
          if (!await library.markOpened(id: id) && mounted) {
            _warnDurability();
          }
        } catch (error) {
          recentError = error;
        }
        await _workspaceSaves;
        if (!mounted || !route.isActive) return;
        final preferences = _preferences!;
        late final EditorController controller;
        final defaults = preferences.editor ?? defaultEditor;
        controller = EditorController(
          editorDefaults: defaults,
          presets: preferences.presets,
          toolSelections: preferences.toolSelections,
          onToolPreferencesChanged: (selection, preset) {
            for (final other in _openEditors) {
              if (other != controller) {
                other.applyToolPreferences(selection, preset);
              }
            }
            unawaited(_saveToolPreferences(selection, preset));
          },
          page: page,
          pages: pages,
          hasSelectionClipboard: hasSelectionClipboard,
          commitStroke: (input) => session.commitPageStroke(
            pageId: controller.page.id,
            input: input,
          ),
          reopenPage: () => session.reopenPage(pageId: controller.page.id),
          loadPage: (id) => session.loadPage(pageId: id),
          loadPagePreview: (id) => session.previewPage(pageId: id),
          exportPdf: (id) => session.exportPdf(pageId: id),
          exportNote: (path, ids) => ids.length == controller.pageCount
              ? session.exportNote(destination: path)
              : session.shareNote(destination: path, ids: ids),
          sharePdf: (ids) => session.sharePdf(ids: ids),
          addPage: session.addPage,
          managePage: session.managePage,
          movePages: (ids, destination) =>
              session.movePages(pageIds: ids, destination: destination),
          deletePages: (ids) => session.deletePages(pageIds: ids),
          loadSizes: session.pageSizes,
          eraseScribble: (points) =>
              session.eraseScribble(pageId: controller.page.id, points: points),
          erase: (points, width, partial) => session.erase(
            pageId: controller.page.id,
            points: points,
            width: width,
            partial: partial,
          ),
          hitTestLasso: (points) =>
              session.selectInk(pageId: controller.page.id, polygon: points),
          editableOutline: (id) =>
              session.editableOutline(pageId: controller.page.id, id: id),
          reshape: (id, points) => session.reshape(
            pageId: controller.page.id,
            id: id,
            points: points,
          ),
          transformSelection: (ids, transform) => session.transformSelection(
            pageId: controller.page.id,
            ids: Uint32List.fromList(ids),
            transform: transform,
          ),
          transferSelection: (ids, destination, position) =>
              session.transferSelection(
                sourceId: controller.page.id,
                destinationId: destination,
                ids: Uint32List.fromList(ids),
                position: position,
              ),
          deleteSelection: (ids) => session.deleteSelection(
            pageId: controller.page.id,
            ids: Uint32List.fromList(ids),
          ),
          copySelection: (ids, cut) => session.copySelection(
            pageId: controller.page.id,
            ids: Uint32List.fromList(ids),
            cut: cut,
          ),
          pasteSelection: (position) => session.pasteSelection(
            pageId: controller.page.id,
            position: position,
          ),
          commitShape: (input) =>
              session.commitShape(pageId: controller.page.id, input: input),
          commitText: (position, text, size, rgb, format, replaceId) =>
              session.commitText(
                replaceId: replaceId,
                format:
                    format ??
                    FontFormat(
                      bold: defaults.bold,
                      italic: defaults.italic,
                      underline: defaults.underline,
                      spacing: defaults.spacing,
                    ),
                pageId: controller.page.id,
                position: position,
                text: text,
                size: size,
                rgb: rgb,
              ),
          commitImage: (position, bytes) => session.commitImage(
            pageId: controller.page.id,
            position: position,
            bytes: bytes,
          ),
          setPaper: (paper) =>
              session.setPaper(pageId: controller.page.id, paper: paper),
          stepHistory: (command) =>
              session.editHistory(pageId: controller.page.id, command: command),
          leftHanded: preferences.leftHanded,
          fingerDrawing: preferences.fingerDrawing,
        );
        editor = controller;
        _openEditors.add(controller);
        final location = controller.infiniteCanvas
            ? null
            : _ViewedPageSave(
                controller,
                (pageId) => _queueWorkspaceSave(() async {
                  if (!mounted) return;
                  final durable = await library.rememberPage(
                    id: id,
                    pageId: pageId,
                  );
                  if (!durable && mounted) _warnDurability();
                }),
              );
        if (location != null) _viewedPages.add(location);
        try {
          content.value = EditorScreen(
            controller: controller,
            showLibrary: true,
          );
          await route.popped;
          if (location != null && mounted) {
            final saved = location.flush();
            _viewedPages.remove(location);
            location.dispose();
            await saved;
            if (mounted && location.error != null) {
              _message(
                _label(
                  'Could not save the last viewed page',
                  'לא ניתן לשמור את העמוד האחרון שנצפה',
                ),
                location.error,
              );
            }
          }
          await route.completed;
        } finally {
          if (location != null && _viewedPages.remove(location)) {
            location.dispose();
          }
        }
        await _workspaceSaves;
      } finally {
        _openEditors.remove(editor);
        editor?.dispose();
        session.dispose();
      }
      if (!mounted) return;
      _thumbnails.removeWhere((key) => key.$1 == id);
      final workspace = await library.workspace();
      if (!mounted) return;
      _showWorkspace(workspace);
      if (recentError != null) {
        _message(
          _label(
            'Could not update Recent',
            'לא ניתן לעדכן את המחברות האחרונות',
          ),
          recentError,
        );
      }
    } catch (error) {
      if (mounted && (route.isActive || content.value is EditorScreen)) {
        _message(
          _label('Could not load notebook', 'לא ניתן לטעון את המחברת'),
          error,
        );
      }
    }
  }

  Future<void> _checkAutomaticUpdate() async {
    AppRelease? release;
    try {
      release = await checkForAppUpdate(automatic: true);
    } catch (_) {
      // An automatic check may fail offline.
      return;
    }
    if (!mounted || release == null) return;
    _availableUpdate = release;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _label(
            'Rust Note ${release.version} is available.',
            'גרסה ${release.version} של Rust Note זמינה.',
          ),
        ),
        action: SnackBarAction(
          label: _label('View update', 'הצגת העדכון'),
          onPressed: () => _settings(openAbout: true),
        ),
      ),
    );
  }

  Future<void> _settings({bool openAbout = false}) async {
    final preferences = _preferences;
    if (preferences == null) return;
    _scaffold.currentState?.closeDrawer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LibrarySettings(
          initial: preferences,
          save: _savePreferences,
          library: _library!,
          onChanged: _showWorkspace,
          warnDurability: _warnDurability,
          availableUpdate: _availableUpdate,
          openAbout: openAbout,
        ),
      ),
    );
  }

  String _label(String en, String he) => libraryLabel(context, en, he);

  void _warnDurability() => _message(
    _label(
      'Storage could not confirm the change will survive a restart.',
      'לא ניתן לאמת שהשינוי יישמר לאחר הפעלה מחדש.',
    ),
  );

  void _message(String message, [Object? error]) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error == null ? message : '$message\n$error')),
    );
  }

  Future<NotebookThumbnail> _thumbnail(WorkspaceBook book) => _thumbnails.get((
    book.id,
    book.modifiedMs,
  ), () => _library!.thumbnail(id: book.id));

  List<WorkspaceBook> _visibleBooks(
    WorkspaceState workspace,
    LocalPreferences preferences,
  ) {
    final query = _search.text.trim().toLowerCase();
    final folder = _folder;
    final recentSince = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    final books = workspace.notebooks.where((book) {
      if (_kind != _Kind.all &&
          book.infiniteCanvas != (_kind == _Kind.canvas)) {
        return false;
      }
      if (!book.title.toLowerCase().contains(query)) return false;
      if (folder != null) return book.folderId == folder.id;
      return switch (_filter) {
        LibraryFilter.all => true,
        LibraryFilter.recent => (book.openedMs ?? 0) >= recentSince,
        LibraryFilter.favorites => book.favorite,
      };
    }).toList();
    int byName(WorkspaceBook a, WorkspaceBook b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());
    books.sort((a, b) {
      final comparison = switch (preferences.sortBy) {
        NotebookSort.name => byName(a, b),
        NotebookSort.modified => a.modifiedMs.compareTo(b.modifiedMs),
        NotebookSort.created => a.createdMs.compareTo(b.createdMs),
      };
      if (comparison != 0) {
        return preferences.ascending ? comparison : -comparison;
      }
      final name = byName(a, b);
      return name == 0 ? a.id.compareTo(b.id) : name;
    });
    return books;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    for (final location in _viewedPages) {
      location.dispose();
    }
    _viewedPages.clear();
    _inbox.setMethodCallHandler(null);
    _search.dispose();
    _library?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = _workspace;
    final preferences = _preferences;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (workspace == null || preferences == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: _loadError == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _label(
                            'Could not open the library',
                            'לא ניתן לפתוח את הספרייה',
                          ),
                        ),
                        Text(
                          _loadError.toString(),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _open,
                          child: Text(_label('Retry', 'ניסיון חוזר')),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      );
    }

    final device = MediaQuery.sizeOf(context);
    final useDrawer = device.width <= device.height || device.width < 620;
    final showSidebar = !useDrawer && !_sidebarCollapsed;
    final notebookCounts = <String, int>{};
    for (final book in workspace.notebooks) {
      if (book.folderId case final folderId?) {
        notebookCounts.update(
          folderId,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    void openFolder(LibraryFolder folder) {
      _scaffold.currentState?.closeDrawer();
      setState(() {
        _folder = folder;
        if (folder.parentId case final parentId?) _expanded.add(parentId);
      });
    }

    final sidebar = LibrarySidebar(
      notebookCounts: notebookCounts,
      folders: workspace.folders,
      filter: _filter,
      selectedFolder: _folder?.id,
      expanded: _expanded,
      enabled: !_busy,
      onFilter: (filter) {
        _scaffold.currentState?.closeDrawer();
        setState(() {
          _folder = null;
          _filter = filter;
        });
      },
      onFolder: openFolder,
      onExpansionChanged: (ids) => setState(() {
        _expanded
          ..clear()
          ..addAll(ids);
      }),
      onNewFolder: (id) => _editFolder(parentId: id),
      onEditFolder: (folder) => _editFolder(folder: folder),
      onRenameFolder: (folder) => _editFolder(folder: folder, renameOnly: true),
      onMoveFolder: _moveFolder,
      onDeleteFolder: _deleteFolder,
      onSettings: _settings,
    );
    final books = _visibleBooks(workspace, preferences);
    final selectedFolder = _folder;
    final query = _search.text.trim().toLowerCase();
    final childFolders =
        workspace.folders
            .where(
              (folder) =>
                  _kind == _Kind.all &&
                  (selectedFolder == null
                      ? _filter == LibraryFilter.all && query.isNotEmpty
                      : folder.parentId == selectedFolder.id) &&
                  folder.name.toLowerCase().contains(query),
            )
            .toList()
          ..sort((a, b) {
            final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            if (byName == 0) return a.id.compareTo(b.id);
            return preferences.sortBy == NotebookSort.name &&
                    !preferences.ascending
                ? -byName
                : byName;
          });
    final parent = workspace.folders
        .where((folder) => folder.id == selectedFolder?.parentId)
        .firstOrNull;
    final location = _folder?.id ?? _filter.name;
    final heading = _folder?.name ?? _filter.label(context);

    return Scaffold(
      key: _scaffold,
      resizeToAvoidBottomInset: false,
      backgroundColor: colors.surfaceContainerLow,
      floatingActionButtonLocation:
          Directionality.of(context) == TextDirection.rtl
          ? FloatingActionButtonLocation.startFloat
          : FloatingActionButtonLocation.endFloat,
      floatingActionButton: NotebookCreationButton(
        onSelected: _busy ? null : _newNotebook,
      ),
      drawer: !useDrawer
          ? null
          : Drawer(
              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: IconButton(
                        tooltip: _label(
                          'Close library navigation',
                          'סגירת ניווט בספרייה',
                        ),
                        icon: const Icon(Icons.close),
                        onPressed: () => _scaffold.currentState?.closeDrawer(),
                      ),
                    ),
                    Expanded(child: sidebar),
                  ],
                ),
              ),
            ),
      body: SafeArea(
        child: Row(
          children: [
            if (showSidebar) ...[
              SizedBox(width: 256, child: sidebar),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Column(
                      spacing: 12,
                      children: [
                        _HeaderRow(
                          leading: TextField(
                            controller: _search,
                            enabled: !_busy,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: _label(
                                'Search notebooks, folders, and PDFs',
                                'חיפוש מחברות, תיקיות וקובצי PDF',
                              ),
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _search.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: _label(
                                        'Clear search',
                                        'ניקוי החיפוש',
                                      ),
                                      onPressed: _busy ? null : _search.clear,
                                      icon: const Icon(Icons.clear),
                                    ),
                              filled: true,
                              fillColor: colors.surfaceContainer,
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                          trailing: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.end,
                            children: [
                              AppMenuButton<NotebookSort>(
                                tooltip: _label('Sort by', 'מיון לפי'),
                                enabled: !_busy,
                                icon: const Icon(Icons.sort),
                                onSelected: (sort) => _changePreferences(
                                  preferences.withChanges(sortBy: sort),
                                ),
                                itemBuilder: (_) => [
                                  for (final sort in NotebookSort.values)
                                    CheckedPopupMenuItem(
                                      value: sort,
                                      checked: sort == preferences.sortBy,
                                      child: Text(sortLabel(context, sort)),
                                    ),
                                ],
                              ),
                              IconButton(
                                tooltip: preferences.ascending
                                    ? _label('Ascending order', 'סדר עולה')
                                    : _label('Descending order', 'סדר יורד'),
                                onPressed: _busy
                                    ? null
                                    : () => _changePreferences(
                                        preferences.withChanges(
                                          ascending: !preferences.ascending,
                                        ),
                                      ),
                                icon: Icon(
                                  preferences.ascending
                                      ? Icons.arrow_upward
                                      : Icons.arrow_downward,
                                ),
                              ),

                              InlineChoice<NotebookView>(
                                label: _label('Library view', 'תצוגת ספרייה'),
                                showLabel: false,
                                value: preferences.view,
                                options: {
                                  NotebookView.grid: _label('Grid', 'רשת'),
                                  NotebookView.list: _label('List', 'רשימה'),
                                },
                                onChanged: _busy
                                    ? null
                                    : (view) => _changePreferences(
                                        preferences.withChanges(view: view),
                                      ),
                              ),
                            ],
                          ),
                        ),
                        _HeaderRow(
                          leading: Row(
                            children: [
                              IconButton(
                                tooltip: useDrawer
                                    ? _label(
                                        'Library navigation',
                                        'ניווט בספרייה',
                                      )
                                    : showSidebar
                                    ? _label('Hide sidebar', 'הסתרת סרגל הצד')
                                    : _label('Show sidebar', 'הצגת סרגל הצד'),
                                icon: showSidebar
                                    ? Transform.flip(
                                        flipX:
                                            Directionality.of(context) ==
                                            TextDirection.rtl,
                                        child: const Icon(Icons.menu_open),
                                      )
                                    : const Icon(Icons.menu),
                                onPressed: () {
                                  if (useDrawer) {
                                    _scaffold.currentState?.openDrawer();
                                  } else {
                                    setState(
                                      () => _sidebarCollapsed =
                                          !_sidebarCollapsed,
                                    );
                                  }
                                },
                              ),
                              if (parent != null)
                                IconButton(
                                  tooltip: _label(
                                    'Open parent folder',
                                    'פתיחת תיקיית האב',
                                  ),
                                  icon: const BackButtonIcon(),
                                  onPressed: _busy
                                      ? null
                                      : () => openFolder(parent),
                                ),

                              Flexible(
                                child: Text(
                                  heading,
                                  key: const ValueKey('library-location'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${books.length + childFolders.length}',
                                key: const ValueKey('library-count'),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            alignment: WrapAlignment.end,
                            children: [
                              for (final kind in _Kind.values)
                                ChoiceChip(
                                  showCheckmark: false,
                                  shape: const StadiumBorder(),
                                  selected: _kind == kind,
                                  selectedColor: colors.onSurface,
                                  labelStyle: TextStyle(
                                    color: _kind == kind
                                        ? colors.surface
                                        : colors.onSurface,
                                  ),
                                  label: Text(switch (kind) {
                                    _Kind.all => _label('All', 'הכול'),
                                    _Kind.notebook => _label(
                                      'Notebook',
                                      'מחברת',
                                    ),
                                    _Kind.canvas => _label('Canvas', 'קנבס'),
                                  }),
                                  onSelected: (_) =>
                                      setState(() => _kind = kind),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 2,
                    child: _busy && !_openingBook
                        ? const LinearProgressIndicator(minHeight: 2)
                        : null,
                  ),
                  if (workspace.unreadableNotebooks > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                      child: Text(
                        _label(
                          'Some notebooks could not be read. You can restore a backup.',
                          'לא ניתן לקרוא חלק מהמחברות. אפשר לשחזר גיבוי.',
                        ),
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  Expanded(
                    child: books.isEmpty && childFolders.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                query.isNotEmpty || _kind != _Kind.all
                                    ? _label(
                                        selectedFolder == null
                                            ? 'No matching notebooks'
                                            : 'No matching items',
                                        selectedFolder == null
                                            ? 'לא נמצאו מחברות תואמות'
                                            : 'לא נמצאו פריטים תואמים',
                                      )
                                    : _label(
                                        selectedFolder == null
                                            ? 'No notebooks here yet'
                                            : 'This folder is empty',
                                        selectedFolder == null
                                            ? 'אין כאן מחברות עדיין'
                                            : 'התיקייה ריקה',
                                      ),
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : NotebookGallery(
                            notebooks: books,
                            childFolders: childFolders,
                            onOpenFolder: (folder) {
                              _search.clear();
                              openFolder(folder);
                            },
                            folders: workspace.folders,
                            view: preferences.view,
                            thumbnail: _thumbnail,
                            onOpen: (book) => _openBook(book.id),
                            onAction: _notebookAction,
                            interactive: !_busy,
                            location: location,
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewedPageSave {
  _ViewedPageSave(this.controller, this.save)
    : _viewed = controller.viewedPageId,
      _saved = controller.viewedPageId {
    controller.addListener(_onChange);
  }

  final EditorController controller;
  final Future<void> Function(int) save;
  int _viewed;
  int _saved;
  Timer? _timer;
  Future<void> _writes = Future.value();
  Object? error;

  void _onChange() {
    final page = controller.viewedPageId;
    if (page == _viewed) return;
    _viewed = page;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    final page = _viewed;
    _writes = _writes.then((_) async {
      if (page == _saved) {
        error = null;
        return;
      }
      try {
        await save(page);
        _saved = page;
        error = null;
      } catch (failure) {
        error = failure;
      }
    });
    return _writes;
  }

  void dispose() {
    _timer?.cancel();
    controller.removeListener(_onChange);
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.leading, required this.trailing});
  final Widget leading;
  final Widget trailing;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      if (bounds.maxWidth < 640 * scale.clamp(1, 2)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            leading,
            Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
          ],
        );
      }
      return Row(
        spacing: 16,
        children: [
          Expanded(child: leading),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth * .5),
            child: trailing,
          ),
        ],
      );
    },
  );
}
