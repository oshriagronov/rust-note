import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_dialogs.dart';
import 'package:rust_note/features/library/library_settings.dart';
import 'package:rust_note/popup_menu.dart';

const school = LibraryFolder(id: 'a', name: 'School', color: 0x7155a6);
const lab = LibraryFolder(id: 'b', name: 'Lab', parentId: 'a', emoji: '🚀');
const book = WorkspaceBook(
  id: 'book',
  title: 'Notes',
  folderId: 'b',
  favorite: false,
  createdMs: 0,
  modifiedMs: 0,
  infiniteCanvas: false,
  pageCount: 1,
);

void main() {
  for (final rtl in [false, true]) {
    Future<void> launch(
      WidgetTester tester,
      VoidCallback Function(BuildContext) open,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = rtl
          ? const Size(800, 1200)
          : const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final locale = Locale(rtl ? 'he' : 'en');
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(
            rtl ? const ColorScheme.light() : const ColorScheme.dark(),
          ),
          locale: locale,
          supportedLocales: [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: open(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    void expectDialogSurface(WidgetTester tester) {
      final dialog = find.byType(AlertDialog);
      final menu = Theme.of(tester.element(dialog)).popupMenuTheme;
      final surface = tester.widget<Material>(
        find.descendant(of: dialog, matching: find.byType(Material)).first,
      );
      expect(surface.shape, menu.shape);
      expect(surface.color, menu.color);
      expect(surface.surfaceTintColor, menu.surfaceTintColor);
    }

    testWidgets('rename uses the shared dialog and trims titles, RTL $rtl', (
      tester,
    ) async {
      NameEdit? result;
      await launch(
        tester,
        (context) => () async {
          result = await notebookTitleDialog(context, initial: book.title);
        },
      );
      expectDialogSurface(tester);
      await tester.enterText(find.byType(TextField), '  Canvas  ');
      await tester.pump();
      await tester.tap(find.text(rtl ? 'שמירה' : 'Save'));
      await tester.pumpAndSettle();
      expect(result?.name, 'Canvas');
    });

    testWidgets('cancel folder and notebook deletion, RTL $rtl', (
      tester,
    ) async {
      FolderDeletionMode? mode;
      bool? deleted;
      await launch(
        tester,
        (context) => () async {
          mode = await confirmFolderDeletion(
            context,
            folder: lab,
            parent: school,
            hasContents: true,
          );
        },
      );
      expectDialogSurface(tester);
      await tester.tap(find.text(rtl ? 'ביטול' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(mode, isNull);
      await launch(
        tester,
        (context) => () async {
          deleted = await confirmNotebookDeletion(context, book.title);
        },
      );
      expectDialogSurface(tester);
      await tester.tap(find.text(rtl ? 'ביטול' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(deleted, isFalse);
    });

    testWidgets('switch an existing emoji marker to a color, RTL $rtl', (
      tester,
    ) async {
      NameEdit? result;
      await launch(
        tester,
        (context) => () async {
          result = await folderDialog(context, folder: lab, nested: false);
        },
      );
      expect(find.text('🚀'), findsNWidgets(2));
      await tester.tap(find.byIcon(Icons.brush_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(rtl ? 'סגול' : 'Purple'));
      await tester.pumpAndSettle();
      expect(find.text('🚀'), findsNothing);
      await tester.tap(find.byTooltip(rtl ? 'שמירה' : 'Save'));
      await tester.pumpAndSettle();
      expect(result?.name, 'Lab');
      expect(result?.color, 0x7155a6);
      expect(result?.emoji, isNull);
    });
    testWidgets('create with a marker, clear and add emoji, RTL $rtl', (
      tester,
    ) async {
      NameEdit? result;
      await launch(
        tester,
        (context) => () async {
          result = await folderDialog(context, nested: false);
        },
      );
      final save = find.byTooltip(rtl ? 'יצירה' : 'Create');
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(of: save, matching: find.byType(IconButton)),
            )
            .onPressed,
        isNull,
      );
      expect(find.byType(CircleAvatar), findsNWidgets(67));
      await tester.tap(find.byTooltip(rtl ? 'סגול' : 'Purple'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'First');
      await tester.tap(find.byTooltip(rtl ? 'ניקוי השם' : 'Clear name'));
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Test');
      await tester.tap(find.byIcon(Icons.sentiment_satisfied_alt));
      await tester.pumpAndSettle();
      await tester.tap(find.text('⭐'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 400);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(result?.name, 'Test');
      expect(result?.emoji, '⭐');
      expect(result?.color, isNull);
    });
    testWidgets(
      'folder moves exclude the subtree and allow top level, RTL $rtl',
      (tester) async {
        ({String? folder})? result;
        await launch(
          tester,
          (context) => () async {
            result = await moveDestinationDialog(
              context,
              [
                school,
                lab,
                const LibraryFolder(id: 'c', name: 'Child', parentId: 'b'),
              ],
              current: school.id,
              movingFolderId: lab.id,
              createFolder: () async => [
                school,
                lab,
                const LibraryFolder(id: 'd', name: 'New'),
              ],
            );
          },
        );
        expect(find.text('Lab'), findsNothing);
        expect(find.byIcon(Icons.chevron_right), findsNothing);
        expect(find.byIcon(Icons.check), findsOneWidget);
        await tester.tap(
          find.text(rtl ? 'יצירת תיקייה חדשה' : 'Create a new folder'),
        );
        await tester.pumpAndSettle();
        expect(find.text('New'), findsOneWidget);
        expect(find.byIcon(Icons.chevron_right), findsNothing);
        await tester.tap(find.text(rtl ? 'רמה ראשית' : 'Top level'));
        await tester.pumpAndSettle();
        expect(result, (folder: null));
      },
    );

    testWidgets(
      'move picker reveals current folder and refreshes after creation, RTL $rtl',
      (tester) async {
        ({String? folder})? result;
        await launch(
          tester,
          (context) => () async {
            result = await moveDestinationDialog(
              context,
              [school, lab],
              current: book.folderId,
              createFolder: () async => [
                school,
                lab,
                const LibraryFolder(id: 'new', name: 'Added'),
              ],
            );
          },
        );
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.text('🚀'), findsOneWidget);
        expect(
          (tester.getCenter(find.text('Lab')).dx -
                  tester.getCenter(find.text('School')).dx) *
              (rtl ? -1 : 1),
          greaterThan(0),
        );
        await tester.tap(find.byIcon(Icons.expand_more));
        await tester.pumpAndSettle();
        expect(find.text('Lab'), findsNothing);
        await tester.tap(find.byIcon(Icons.chevron_right));
        await tester.pumpAndSettle();
        expect(find.text('Lab'), findsOneWidget);
        await tester.tap(
          find.text(rtl ? 'יצירת תיקייה חדשה' : 'Create a new folder'),
        );
        await tester.pumpAndSettle();
        expect(result, isNull);
        await tester.tap(find.text('Added'));
        await tester.pumpAndSettle();
        expect(result?.folder, 'new');
      },
    );
  }
}
