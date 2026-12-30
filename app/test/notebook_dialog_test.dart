import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/notebook_gallery.dart';
import 'package:rust_note/features/library/notebook_dialog.dart';
import 'package:rust_note/features/library/notebook_cover.dart';

void main() {
  for (final view in NotebookView.values) {
    testWidgets('a designed cover replaces the page preview in $view', (
      tester,
    ) async {
      const cover = NotebookCover(rgb: 0x375f92, pattern: 7);
      const book = WorkspaceBook(
        id: 'blue',
        title: 'Geometry',
        favorite: false,
        createdMs: 0,
        modifiedMs: 0,
        infiniteCanvas: false,
        pageCount: 1,
        cover: cover,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotebookGallery(
              notebooks: const [book],
              folders: const [],
              childFolders: const [],
              view: view,
              onOpenFolder: (_) {},
              onOpen: (_) {},
              onAction: (_, _) {},
              thumbnail: (_) => throw StateError('Unexpected page load'),
              interactive: true,
              location: 'All',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<NotebookCoverView>(find.byType(NotebookCoverView)).cover,
        cover,
      );
    });
  }

  for (final he in [false, true]) {
    testWidgets(
      'create, customize and cancel in ${he ? "Hebrew" : "English"}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = he
            ? const Size(600, 900)
            : const Size(970, 600);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        NotebookDraft? result;
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(he ? 'he' : 'en'),
            supportedLocales: const [Locale('he'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: he ? ThemeData.dark() : ThemeData.light(),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await notebookDialog(
                      ctx,
                      initial: 'Biology',
                      canvas: he,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        final open = find.text('Open');
        final create = find.widgetWithText(
          FilledButton,
          he ? 'יצירה' : 'Create',
        );
        await tap(open);
        expect(find.text('Biology'), findsOneWidget);
        expect(create.hitTestable(), findsOneWidget);
        await tap(create);
        expect(result!.title, 'Biology');
        expect(result!.cover.pattern, 0);
        await tap(open);
        await tester.enterText(find.byType(TextField), '  ');
        await tester.pump();
        expect(tester.widget<FilledButton>(create).onPressed, isNull);
        final name = 'מתמטיקה applied science ' * 12;
        await tester.enterText(find.byType(TextField), name);
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        await tap(find.byTooltip(he ? 'צבע #b04e5c' : 'Color #b04e5c'));
        await tap(find.byTooltip(he ? 'גלים' : 'Waves'));
        final preview = tester.widget<NotebookCoverView>(
          find.byType(NotebookCoverView).first,
        );
        expect(preview.cover.rgb, 0xb04e5c);
        expect(preview.cover.pattern, 6);
        await tap(create);
        expect(result!.title, name.trim());
        expect(result!.cover, preview.cover);
        tester.view.resetViewInsets();
        await tap(open);
        await tap(find.text(he ? 'ביטול' : 'Cancel'));
        expect(result, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
