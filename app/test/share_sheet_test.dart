import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/features/editor/share_sheet.dart';
import 'package:rust_note/platform/file_share.dart';

void main() {
  testWidgets(
    'Hebrew canvas share sheet wraps formats and shares the drawing',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 620);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      ShareChoice? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showModalBottomSheet<ShareChoice>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => Directionality(
                      textDirection: TextDirection.rtl,
                      child: ShareSheet(
                        title: 'מחברת אישית ' * 20,
                        canvas: true,
                        allowNote: true,
                        label: (_, he) => he,
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNWidgets(4));
      expect(find.text('העמוד הנוכחי'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'מחברת'));
      await tester.pumpAndSettle();
      expect(find.textContaining('.note'), findsOneWidget);
      expect(ExportFileType.note.extension, 'note');
      expect(ExportFileType.backup.extension, 'rustnote');
      await tester.tap(find.widgetWithText(ChoiceChip, 'PNG'));
      await tester.pumpAndSettle();
      expect(find.text('שיתוף הציור כולו כקובץ PNG.'), findsOneWidget);
      await tester.tap(find.text('שיתוף PNG'));
      await tester.pumpAndSettle();
      expect(result?.type, ExportFileType.png);
      expect(result?.numbers, [1]);
    },
  );
}
