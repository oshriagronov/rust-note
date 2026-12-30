import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/folder_badge.dart';
import 'package:rust_note/features/library/library_sidebar.dart';
import 'package:rust_note/features/library/library_dialogs.dart';
import 'package:rust_note/popup_menu.dart';

void main() {
  for (final rtl in [false, true]) {
    testWidgets(
      'folder navigation and actions in ${rtl ? "Hebrew" : "English"}',
      (tester) async {
        final locale = Locale(rtl ? 'he' : 'en');
        var expanded = <String>{};
        String? action;
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(
              rtl ? const ColorScheme.light() : const ColorScheme.dark(),
            ),
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: SizedBox(
                width: 280,
                child: StatefulBuilder(
                  builder: (_, update) => LibrarySidebar(
                    folders: const [
                      LibraryFolder(id: 'a', name: 'School', color: 0x8033dd),
                      LibraryFolder(id: 'b', name: 'Science', parentId: 'a'),
                      LibraryFolder(id: 'c', name: 'Lab', parentId: 'b'),
                    ],
                    notebookCounts: const {'a': 0, 'b': 2},
                    selectedFolder: null,
                    filter: LibraryFilter.all,
                    expanded: expanded,
                    onExpansionChanged: (ids) => update(() => expanded = ids),
                    onFolder: (folder) => action = 'select ${folder.id}',
                    onNewFolder: (id) => action = 'new $id',
                    onMoveFolder: (folder) => action = 'move ${folder.id}',
                    onRenameFolder: (folder) => action = 'rename ${folder.id}',
                    onEditFolder: (folder) => action = 'edit ${folder.id}',
                    onDeleteFolder: (folder) => action = 'delete ${folder.id}',
                    enabled: true,
                    onFilter: (_) {},
                    onSettings: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Finder row(String id) => find.byKey(ValueKey('folder-$id'));
        Finder inside(String id, Finder target) =>
            find.descendant(of: row(id), matching: target);
        Finder badge(String id) => inside(id, find.byType(FolderBadge));
        Future<void> toggle(String id) async {
          await tester.tap(inside(id, find.byType(IconButton)));
          await tester.pumpAndSettle();
        }

        expect(find.text('0'), findsNothing);
        expect(row('b'), findsNothing);
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      inside('a', find.byType(DecoratedBox)),
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color, const Color(0xff8033dd));
        double x(Finder finder) => tester.getCenter(finder).dx * (rtl ? -1 : 1);
        expect(x(badge('a')), lessThan(x(find.text('School'))));
        expect(
          x(find.text('School')),
          lessThan(x(inside('a', find.byType(IconButton)))),
        );
        await toggle('a');
        expect(action, isNull);
        expect(x(badge('b')), greaterThan(x(badge('a'))));
        expect(inside('b', find.text('2')), findsOneWidget);
        expect(row('c'), findsNothing);
        await toggle('b');
        expect(row('c'), findsOneWidget);
        expect(inside('c', find.byType(IconButton)), findsNothing);
        await toggle('a');
        await toggle('a');
        expect(row('c'), findsNothing);
        await tester.tap(row('b'));
        expect(action, 'select b');
        for (final (name, result) in [
          (rtl ? 'יצירת תיקייה' : 'Create folder', 'new a'),
          (rtl ? 'עריכה' : 'Edit', 'edit a'),
          (rtl ? 'שינוי שם' : 'Rename', 'rename a'),
          (rtl ? 'העברת תיקייה' : 'Move folder', 'move a'),
          (rtl ? 'מחיקה' : 'Delete', 'delete a'),
        ]) {
          final previous = action;
          await tester.longPress(badge('a'));
          await tester.pumpAndSettle();
          expect(action, previous);
          expect(find.byType(PopupMenuDivider), findsNWidgets(2));
          final labels = rtl
              ? ['יצירת תיקייה', 'עריכה', 'שינוי שם', 'העברת תיקייה', 'מחיקה']
              : ['Create folder', 'Edit', 'Rename', 'Move folder', 'Delete'];
          final positions = labels
              .map((title) => tester.getCenter(find.text(title)).dy)
              .toList();
          expect(positions[1] - positions[0], 68);
          expect(positions[2] - positions[1], 52);
          expect(positions[3] - positions[2], 52);
          expect(positions[4] - positions[3], 68);
          final surface = find.ancestor(
            of: find.text(name),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Material &&
                  w.shape is RoundedRectangleBorder &&
                  w.color == (rtl ? Colors.white : const Color(0xff151515)),
            ),
          );
          expect(surface, findsOneWidget);
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
          expect(action, result);
        }
      },
    );
  }

  testWidgets('Rename keeps the color without showing the palette', (
    tester,
  ) async {
    NameEdit? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await folderDialog(
                  context,
                  folder: const LibraryFolder(
                    id: 'a',
                    name: 'School',
                    color: 0x8033dd,
                  ),
                  nested: false,
                  renameOnly: true,
                );
              },
              child: const Text('Rename'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('No color'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Study');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved?.name, 'Study');
    expect(saved?.color, 0x8033dd);
  });
}
