import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/inline_choice.dart';
import 'package:rust_note/features/library/library_screen.dart';
import 'package:rust_note/features/library/notebook_gallery.dart';

class _Library extends Fake implements NotebookLibrary {
  var prefs = const LocalPreferences(
    appearance: AppearanceMode.system,
    view: NotebookView.grid,
    sortBy: NotebookSort.name,
    ascending: true,
    leftHanded: false,
    fingerDrawing: false,
    presets: [],
    toolSelections: [],
  );
  @override
  Future<bool> setPreferences({required LocalPreferences preferences}) async {
    prefs = preferences;
    return true;
  }

  @override
  Future<WorkspaceState> workspace() async => WorkspaceState(
    notebooks: [
      for (final title in ['Math A', 'Math B', 'Math canvas', 'History'])
        WorkspaceBook(
          id: title,
          title: title,
          favorite: false,
          createdMs: 1,
          modifiedMs: 2,
          infiniteCanvas: title.endsWith('canvas'),
          pageCount: 1,
        ),
    ],
    unreadableNotebooks: 0,
    folders: const [LibraryFolder(id: 'f', name: 'Math folder')],
    preferences: prefs,
  );
  @override
  Future<NotebookThumbnail> thumbnail({required String id}) async =>
      const NotebookThumbnail(
        paper: PagePaper.blank,
        width: 600,
        height: 800,
        strokes: [],
      );
  @override
  void dispose() {}
}

void main() {
  for (final rtl in [false, true]) {
    testWidgets(
      'Library search, filters, ordering and view survive layout changes rtl=$rtl',
      (tester) async {
        final lib = _Library();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.reset);
        Future<void> open() async {
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: ThemeData(
                brightness: rtl ? Brightness.dark : Brightness.light,
              ),
              locale: Locale(rtl ? 'he' : 'en'),
              supportedLocales: const [Locale('en'), Locale('he')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: LibraryScreen(open: () async => lib, onPreferences: (_) {}),
            ),
          );
          await tester.pumpAndSettle();
        }

        Future<void> tap(Finder target) async {
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        String? count() => tester
            .widget<Text>(find.byKey(const ValueKey('library-count')))
            .data;
        NotebookGallery gallery() =>
            tester.widget<NotebookGallery>(find.byType(NotebookGallery));
        await open();
        expect(count(), '4');
        await tester.enterText(find.byType(TextField), 'math');
        await tester.pumpAndSettle();
        expect(gallery().childFolders.single.id, 'f');
        await tap(find.text(rtl ? 'מחברת' : 'Notebook'));
        expect(count(), '2');
        await tap(find.byIcon(Icons.arrow_upward));
        await tap(find.text(rtl ? 'רשימה' : 'List'));
        expect(gallery().notebooks.map((b) => b.title), ['Math B', 'Math A']);
        expect(gallery().view, NotebookView.list);
        await tap(find.byIcon(Icons.menu_open));
        expect(find.text('Rust Note'), findsNothing);
        await tap(find.byIcon(Icons.menu));
        expect(count(), '2');
        await tap(find.text(rtl ? 'קנבס' : 'Canvas'));
        expect(count(), '1');
        tester.view.physicalSize = const Size(800, 1200);
        await tester.pumpAndSettle();
        expect(gallery().notebooks.single.infiniteCanvas, isTrue);
        await tap(find.byIcon(Icons.menu));
        expect(find.text('Rust Note'), findsOneWidget);
        await tap(find.byIcon(Icons.close));
        await tester.enterText(find.byType(TextField), 'unknown');
        await tester.pumpAndSettle();
        expect(count(), '0');
        await open();
        expect(gallery().view, NotebookView.list);
        tester.view.physicalSize = const Size(1200, 800);
        await tester.pumpAndSettle();
        await tap(find.text(rtl ? 'הגדרות' : 'Settings'));
        expect(
          tester
              .widget<InlineChoice<NotebookView>>(
                find.byType(InlineChoice<NotebookView>),
              )
              .value,
          NotebookView.list,
        );
        final grid = find.text(rtl ? 'רשת' : 'Grid');
        await tester.ensureVisible(grid);
        await tester.pumpAndSettle();
        await tap(grid);
        await tap(find.byType(BackButton));
        expect(gallery().view, NotebookView.grid);
        tester.view.physicalSize = const Size(720, 600);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byIcon(Icons.sort)).dy,
          greaterThan(tester.getBottomLeft(find.byType(TextField)).dy),
        );
      },
    );
  }
}
