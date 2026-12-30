import 'dart:async';

import 'package:rust_note/app_palette.dart';
import 'package:rust_note/main.dart';
import 'package:rust_note/popup_menu.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_screen.dart';
import 'package:rust_note/features/library/notebook_gallery.dart';
import 'package:rust_note/features/editor/loading_page.dart';
import 'package:rust_note/features/editor/editor_screen.dart';

class _Session extends Fake implements NotebookSession {
  bool disposed = false;
  @override
  void dispose() => disposed = true;
  @override
  Future<List<PageSize>> pageSizes() async => const [
    PageSize(id: 1, width: 600, height: 800),
  ];
  @override
  Future<bool> hasSelectionClipboard() async => false;
  @override
  Future<PageSnapshot> loadSnapshot() async => const PageSnapshot(
    infiniteCanvas: false,
    notebookId: 'one',
    title: 'Algebra',
    pageId: 1,
    width: 600,
    height: 800,
    maxStrokeSamples: 10000,
    paper: PagePaper.blank,
    canUndo: false,
    canRedo: false,
    strokes: [],
  );
}

class _Library extends Fake implements NotebookLibrary {
  final pending = Completer<NotebookSession>();
  int attempts = 0;
  @override
  Future<bool> markOpened({required String id}) async => true;

  @override
  Future<NotebookSession> openNotebook({required String id}) {
    attempts++;
    return pending.future;
  }

  @override
  Future<NotebookThumbnail> thumbnail({required String id}) async =>
      const NotebookThumbnail(
        paper: PagePaper.blank,
        width: 600,
        height: 800,
        strokes: [],
      );

  @override
  Future<WorkspaceState> workspace() async => const WorkspaceState(
    notebooks: [
      WorkspaceBook(
        id: 'one',
        folderId: 'school',
        title: 'Algebra',
        favorite: false,
        createdMs: 1,
        modifiedMs: 1,
        infiniteCanvas: false,
        pageCount: 1,
      ),
    ],
    folders: [
      LibraryFolder(id: 'school', name: 'School'),
      LibraryFolder(id: 'math', name: 'Math', parentId: 'school'),
      LibraryFolder(id: 'lab', name: 'Lab', parentId: 'math'),
    ],
    unreadableNotebooks: 0,
    preferences: LocalPreferences(
      appearance: AppearanceMode.system,
      view: NotebookView.grid,
      sortBy: NotebookSort.name,
      ascending: true,
      leftHanded: false,
      fingerDrawing: false,
      presets: [],
      toolSelections: [],
    ),
  );

  @override
  void dispose() {}
}

Future<_Library> _startOpening(
  WidgetTester tester, {
  bool reduced = false,
}) async {
  final library = _Library();
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: LibraryScreen(open: () async => library, onPreferences: (_) {}),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Algebra'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  expect(find.byType(LoadingPage), findsOneWidget);
  await tester.pump(const Duration(milliseconds: 600));
  expect(find.byType(LinearProgressIndicator), findsNothing);
  expect(library.attempts, 1);
  return library;
}

void main() {
  test('all color themes keep controls, surfaces and menus readable', () {
    for (final brightness in Brightness.values) {
      final seen = <Color>{};
      for (final palette in AppPalette.values) {
        final theme = palette.theme(brightness);
        final colors = theme.colorScheme;
        expect(seen.add(colors.primary), isTrue, reason: palette.name);
        for (final (a, b) in [
          (colors.primary, colors.onPrimary),
          (colors.surface, colors.onSurface),
          (colors.surfaceContainerLow, colors.primary),
          (colors.secondaryContainer, colors.onSecondaryContainer),
          (
            theme.popupMenuTheme.color!,
            theme.popupMenuTheme.labelTextStyle!.resolve({})!.color!,
          ),
        ]) {
          final pair = [a.computeLuminance(), b.computeLuminance()]..sort();
          expect(
            (pair.last + .05) / (pair.first + .05),
            greaterThanOrEqualTo(4.5),
            reason: '${palette.name} $brightness $a $b',
          );
        }
      }
    }
  });

  for (final he in [false, true]) {
    testWidgets(
      'palette switches live, rotates and survives restart (Hebrew: $he)',
      (tester) async {
        final brightness = he ? Brightness.dark : Brightness.light;
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            brightness;
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        final previous = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({'ui.palette': 'unknown'});
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
        tester.binding.platformDispatcher.localesTestValue = [
          Locale(he ? 'he' : 'en'),
        ];
        addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(1100, 760));
        final library = _Library();
        Future<void> launch() async {
          await tester.pumpWidget(RustNoteApp(open: () async => library));
          await tester.pumpAndSettle();
        }

        await launch();
        Color primary(Finder finder) =>
            Theme.of(tester.element(finder)).colorScheme.primary;
        expect(
          primary(find.byType(LibraryScreen)),
          AppPalette.studio.colors(brightness).primary,
        );
        if (he) {
          final plus = tester.getRect(find.byType(FloatingActionButton));
          for (final target in [
            find.byIcon(AppIcons.settings),
            find.text('הגדרות'),
          ]) {
            expect(plus.overlaps(tester.getRect(target)), isFalse);
          }
        }
        await tester.tap(find.text(he ? 'הגדרות' : 'Settings'));
        await tester.pumpAndSettle();
        for (final p in AppPalette.values) {
          final swatch = find.byTooltip(he ? p.hebrew : p.english);
          await tester.ensureVisible(swatch);
          await tester.tap(swatch);
          await tester.pumpAndSettle();
          expect(primary(swatch), p.colors(brightness).primary);
        }
        await tester.binding.setSurfaceSize(const Size(760, 1100));
        await tester.pumpAndSettle();
        expect(find.byType(PalettePicker), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await launch();
        expect(
          primary(find.byType(LibraryScreen)),
          AppPalette.slate.colors(brightness).primary,
        );
      },
    );
  }
  for (final rtl in [false, true]) {
    testWidgets(
      'notebook actions and rename share a rounded panel (RTL: $rtl)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 768));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(
              appColors(rtl ? Brightness.dark : Brightness.light),
            ),
            locale: Locale(rtl ? 'he' : 'en'),
            supportedLocales: const [Locale('en'), Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: LibraryScreen(
              open: () async => _Library(),
              onPreferences: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byTooltip(rtl ? 'אפשרויות מחברת' : 'Notebook options'),
        );
        await tester.pumpAndSettle();
        final panel = find.byType(PopupSurface);
        expect(tester.getSize(panel).width, 340);
        final surface = tester.widget<Material>(
          find.descendant(of: panel, matching: find.byType(Material)).first,
        );
        expect(
          (surface.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(22),
        );
        final rename = find.text(rtl ? 'שינוי שם' : 'Rename');
        final trash = find.text(rtl ? 'העברה לאשפה' : 'Move to trash');
        expect(
          tester.getCenter(rename).dy,
          lessThan(
            tester.getCenter(find.byIcon(AppIcons.chevronRight).last).dy,
          ),
        );
        expect(
          tester
              .getCenter(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is MenuActionIcon &&
                      widget.glyph == MenuGlyph.rename,
                ),
              )
              .dx,
          rtl
              ? greaterThan(tester.getCenter(rename).dx)
              : lessThan(tester.getCenter(rename).dx),
        );
        expect(
          tester.widget<Text>(trash).style!.color,
          Theme.of(tester.element(trash)).colorScheme.error,
        );
        expect(
          tester.getCenter(trash).dy,
          greaterThan(tester.getCenter(find.byType(PopupMenuDivider)).dy),
        );
        await tester.tap(rename);
        await tester.pumpAndSettle();
        expect(
          DialogTheme.of(tester.element(find.byType(AlertDialog))).shape,
          surface.shape,
        );
      },
    );
    testWidgets(
      'sidebar reflows the gallery and retains location on rotation (RTL: $rtl)',
      (tester) async {
        final library = _Library();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 760);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(rtl ? 'he' : 'en'),
            supportedLocales: const [Locale('en'), Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: LibraryScreen(
              open: () async => library,
              onPreferences: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> tap(Finder button) async {
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        final hide = find.byTooltip(rtl ? 'הסתרת סרגל הצד' : 'Hide sidebar');
        final show = find.byTooltip(rtl ? 'הצגת סרגל הצד' : 'Show sidebar');
        final location = find.byKey(const ValueKey('library-location'));
        final sidebar = find.byKey(const ValueKey('folder-school'));
        final gallery = find.byType(NotebookGallery);
        final search = find.byType(TextField);
        void checkSearch() {
          expect(tester.widget<Text>(location).data, 'School');
          expect(tester.widget<TextField>(search).controller!.text, 'Alg');
          expect(find.text('Algebra'), findsOneWidget);
        }

        await tap(sidebar);
        await tester.enterText(search, 'Alg');
        await tester.pumpAndSettle();
        final initial = tester.getRect(gallery);
        final initialSearch = tester.getSize(search).width;
        final tile = find.byKey(const ValueKey('one'));
        final initialTile = tester.getRect(tile);
        expect(tester.getCenter(hide).dx < tester.getCenter(location).dx, !rtl);
        await tap(hide);
        expect(sidebar, findsNothing);
        checkSearch();
        expect(tester.getSize(gallery).width, 1100);
        expect(tester.getRect(tile), isNot(initialTile));
        expect(
          tester.getSize(search).width - initialSearch,
          closeTo(1100 - initial.width, 0.01),
        );
        expect(tester.getCenter(show).dx < tester.getCenter(location).dx, !rtl);

        tester.view.physicalSize = const Size(760, 1100);
        await tester.pumpAndSettle();
        await tap(find.byTooltip(rtl ? 'ניווט בספרייה' : 'Library navigation'));
        expect(sidebar, findsOneWidget);
        await tap(
          find.byTooltip(
            rtl ? 'סגירת ניווט בספרייה' : 'Close library navigation',
          ),
        );
        checkSearch();
        tester.view.physicalSize = const Size(1100, 760);
        await tester.pumpAndSettle();
        await tap(show);
        checkSearch();
        expect(tester.getRect(gallery), initial);

        final favorites = rtl ? 'מועדפות' : 'Favorites';
        await tap(find.text(favorites));
        await tap(hide);
        expect(tester.widget<Text>(location).data, favorites);
        await tap(show);
        expect(tester.widget<Text>(location).data, favorites);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final view in NotebookView.values) {
    testWidgets('RTL folder names align bottom right in $view', (tester) async {
      const folder = LibraryFolder(
        id: 'long',
        name: 'תיקייה עם שם ארוך מאוד מאוד',
        emoji: '📚',
      );
      LibraryFolder? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: NotebookGallery(
                notebooks: const [],
                folders: const [folder],
                childFolders: const [folder],
                onOpenFolder: (value) => opened = value,
                view: view,
                thumbnail: (_) => fail('unexpected preview'),
                onOpen: (_) => fail('unexpected notebook'),
                onAction: (_, _) => fail('unexpected action'),
                interactive: true,
                location: 'test',
              ),
            ),
          ),
        ),
      );
      final tile = find.byKey(const ValueKey(('folder', 'long')));
      final label = find.text(folder.name);
      expect(
        tester.getBottomRight(label),
        tester.getBottomRight(tile) + const Offset(-12, -12),
      );
      expect(tester.widget<Text>(label).textAlign, TextAlign.start);
      expect(tester.widget<Text>(label).overflow, TextOverflow.ellipsis);
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(of: tile, matching: find.byType(Tooltip)),
            )
            .message,
        folder.name,
      );
      expect(find.bySemanticsLabel(folder.name), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('📚')).dy,
        lessThan(tester.getTopLeft(label).dy),
      );
      await tester.tap(tile);
      expect(opened, folder);
    });
  }

  testWidgets('browse and search immediate folder contents', (tester) async {
    final library = _Library();
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(open: () async => library, onPreferences: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    Finder tile(String id) => find.byKey(ValueKey(('folder', id)));
    expect(tile('school'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('folder-school')));
    await tester.pumpAndSettle();
    expect(find.text('Algebra'), findsOneWidget);
    expect(tile('math'), findsOneWidget);
    final label = find.descendant(
      of: tile('math'),
      matching: find.text('Math'),
    );
    expect(label, findsOneWidget);
    final bounds = tester.getRect(tile('math'));
    expect(
      tester.getBottomLeft(label),
      bounds.bottomLeft + const Offset(12, -12),
    );
    expect(
      tester.getBottomLeft(tile('math')).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('one'))).dy),
    );
    expect(tile('lab'), findsNothing);
    await tester.enterText(find.byType(TextField), 'MATH');
    await tester.pumpAndSettle();
    expect(find.text('Algebra'), findsNothing);
    await tester.tap(tile('math'));
    await tester.pumpAndSettle();
    await tester.tap(tile('lab'));
    await tester.pumpAndSettle();
    expect(find.text('This folder is empty'), findsOneWidget);
    await tester.tap(find.byTooltip('Open parent folder'));
    await tester.pumpAndSettle();
    expect(tile('lab'), findsOneWidget);
  });

  testWidgets('editor replaces loading paper on the same route', (
    tester,
  ) async {
    final library = await _startOpening(tester);
    final route = ModalRoute.of(tester.element(find.byType(LoadingPage)));
    final session = _Session();
    library.pending.complete(session);
    await tester.pumpAndSettle();
    expect(find.byType(LoadingPage), findsNothing);
    expect(
      ModalRoute.of(tester.element(find.byType(EditorScreen))),
      same(route),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(session.disposed, isTrue);
    expect(find.text('Algebra'), findsOneWidget);
  });

  testWidgets('opens the page immediately and returns to library on error', (
    tester,
  ) async {
    final library = await _startOpening(tester);
    expect(tester.binding.hasScheduledFrame, isTrue);
    library.pending.completeError(TimeoutException('busy'));
    await tester.pumpAndSettle();
    expect(find.byType(LoadingPage), findsNothing);
    expect(find.text('Algebra'), findsOneWidget);
    expect(find.textContaining('Could not load notebook'), findsOneWidget);
  });

  testWidgets('reduced motion stays still and Back dismisses a pending open', (
    tester,
  ) async {
    final library = await _startOpening(tester, reduced: true);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final session = _Session();
    library.pending.complete(session);
    await tester.pumpAndSettle();
    expect(session.disposed, isTrue);
    expect(find.byType(LoadingPage), findsNothing);
    expect(find.text('Algebra'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });
}
