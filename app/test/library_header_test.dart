import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/app_icons.dart';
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
      'Library search, ordering and view survive layout changes rtl=$rtl',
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
        expect(find.byType(ChoiceChip), findsNothing);
        expect(count(), '4');
        await tap(find.byIcon(AppIcons.arrowUp));
        await tap(find.text(rtl ? 'רשימה' : 'List'));
        expect(gallery().notebooks.map((b) => b.title), [
          'Math canvas',
          'Math B',
          'Math A',
        ]);
        expect(gallery().view, NotebookView.list);
        await tap(find.byIcon(AppIcons.panelLeftClose));
        expect(find.text('Rust Note'), findsNothing);
        await tap(find.byIcon(AppIcons.menu));
        expect(count(), '4');
        tester.view.physicalSize = const Size(800, 1200);
        await tester.pumpAndSettle();
        expect(gallery().notebooks.first.infiniteCanvas, isTrue);
        await tap(find.byIcon(AppIcons.menu));
        expect(find.text('Rust Note'), findsOneWidget);
        await tap(
          find.byTooltip(
            rtl ? 'סגירת ניווט בספרייה' : 'Close library navigation',
          ),
        );
        await tester.enterText(find.byType(TextField), 'unknown');
        await tester.pumpAndSettle();
        expect(count(), '0');
        await open();
        expect(gallery().view, NotebookView.list);
        tester.view.physicalSize = const Size(1200, 800);
        await tester.pumpAndSettle();
        await tap(find.text(rtl ? 'הגדרות' : 'Settings'));
        expect(find.text(rtl ? 'ספרייה' : 'Library'), findsNothing);
        expect(find.byType(InlineChoice<NotebookView>), findsNothing);
        expect(find.text(rtl ? 'מיון לפי' : 'Sort by'), findsNothing);
        expect(find.text(rtl ? 'סדר מיון' : 'Sort order'), findsNothing);
        await tap(find.byType(BackButton));
        expect(gallery().view, NotebookView.list);
        expect(find.byIcon(AppIcons.arrowDown), findsOneWidget);
        await tap(find.text(rtl ? 'רשת' : 'Grid'));
        expect(gallery().view, NotebookView.grid);
        tester.view.physicalSize = const Size(720, 600);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byIcon(AppIcons.listFilter)).dy,
          greaterThan(tester.getBottomLeft(find.byType(TextField)).dy),
        );
      },
    );
  }
}
