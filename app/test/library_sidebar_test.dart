import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/folder_badge.dart';
import 'package:rust_note/features/library/library_sidebar.dart';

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
          (rtl ? 'תיקיית משנה חדשה' : 'New subfolder', 'new a'),
          (rtl ? 'עריכת תיקייה' : 'Edit folder', 'edit a'),
          (rtl ? 'מחיקת תיקייה' : 'Delete folder', 'delete a'),
        ]) {
          final previous = action;
          await tester.longPress(badge('a'));
          await tester.pumpAndSettle();
          expect(action, previous);
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
          expect(action, result);
        }
      },
    );
  }
}
