import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/editor_screen.dart';
import 'package:rust_note/popup_menu.dart';

class TestPicker extends ImagePickerPlatform {
  final sources = <ImageSource>[];
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return XFile.fromData(Uint8List.fromList([0xff, 0xd8, 0xff]));
  }
}

void main() {
  testWidgets(
    'photo menu passes the chosen source and visible writing center',
    (tester) async {
      final picker = TestPicker();
      final original = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = original);
      const page = PageSnapshot(
        infiniteCanvas: false,
        paper: PagePaper.blank,
        canUndo: false,
        canRedo: false,
        notebookId: 'test',
        title: 'Test',
        pageId: 1,
        width: 768,
        height: 1024,
        maxStrokeSamples: 16384,
        strokes: [],
      );
      EraserPoint? center;
      final controller = EditorController(
        page: page,
        commitStroke: (_) async => throw StateError('unexpected stroke'),
        reopenPage: () async => page,
        commitImage: (point, _) async {
          center = point;
          return EditorUpdate(
            pageId: 1,
            removed: Uint32List(0),
            restored: [],
            paper: PagePaper.blank,
            canUndo: true,
            canRedo: false,
            durable: true,
          );
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      await tester.tap(find.byTooltip('Add photo'));
      await tester.pumpAndSettle();
      final menu = find.byType(PopupSurface);
      expect(tester.getSize(menu).width, 340);
      expect(
        (Theme.of(tester.element(menu)).popupMenuTheme.shape!
                as RoundedRectangleBorder)
            .borderRadius,
        BorderRadius.circular(22),
      );
      expect(find.byType(MenuActionIcon), findsNWidgets(3));
      final rows = ['Files', 'Photos', 'Take a photo'];
      expect(find.text('Import PDF or PowerPoint'), findsNothing);
      final positions = rows
          .map((title) => tester.getCenter(find.text(title)).dy)
          .toList();
      expect(positions, orderedEquals(positions.toList()..sort()));
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(picker.sources, [ImageSource.gallery]);
      expect(center?.x, closeTo(384, .01));
      expect(center?.y, closeTo((600 - 68) / 2 * 768 / 800, .01));
    },
  );
}
