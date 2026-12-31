import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/page_browser.dart';
import 'package:rust_note/features/editor/page_drafts.dart';

const _count = 80;

PageDraft _draft() =>
    PageDraft(width: 3, height: 4, rgba: Uint8List(48)..fillRange(0, 48, 255));

EditorController _controller({
  required Future<PageDraft> Function(int, int) draft,
  Future<PagePreview> Function(int)? preview,
}) => EditorController(
  page: const PageSnapshot(
    notebookId: 'drafts',
    title: 'Drafts',
    maxStrokeSamples: 16384,
    pageId: 1,
    width: 768,
    height: 1024,
    paper: PagePaper.blank,
    infiniteCanvas: false,
    canUndo: false,
    canRedo: false,
    strokes: [],
  ),
  pages: [
    for (var id = 1; id <= _count; id++)
      PageSize(id: id, width: 768, height: 1024),
  ],
  commitStroke: (_) => fail('unexpected stroke'),
  reopenPage: () => fail('unexpected reopen'),
  loadPagePreview: preview,
  loadPageDraft: draft,
);

/// Image decoding finishes outside the fake clock.
Future<void> _settle(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
}

void main() {
  testWidgets('a fast scroll shows drafts and loads only where it stops', (
    tester,
  ) async {
    final loaded = <int>[];
    final drafted = <int>{};
    final controller = _controller(
      draft: (id, _) async {
        drafted.add(id);
        return _draft();
      },
      preview: (id) async {
        loaded.add(id);
        return const PagePreview(
          width: 768,
          height: 1024,
          paper: PagePaper.blank,
          strokes: [],
        );
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: PageBrowser(
          controller: controller,
          label: (english, _) => english,
          onSelect: (_) {},
          onClose: () {},
        ),
      ),
    );
    await _settle(tester, () => drafted.length == _count);
    await tester.pump(const Duration(milliseconds: 50));
    loaded.clear();

    final grid = find.byType(GridView);
    final gesture = await tester.startGesture(tester.getCenter(grid));
    for (var step = 0; step < 30; step++) {
      await gesture.moveBy(const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        find.byType(PageDraftImage).evaluate().length,
        find.byType(PageTile).evaluate().length,
      );
    }
    expect(loaded, isEmpty);

    // Holding still counts as stopping, even with the finger down.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    await _settle(tester, () => loaded.isNotEmpty);
    final tiles = tester.widgetList<PageTile>(
      find.byType(PageTile, skipOffstage: false),
    );
    expect(tiles.map((tile) => tile.pageId), containsAll(loaded));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('an edit during painting leaves the draft outdated', (
    tester,
  ) async {
    final requests = <int>[];
    late final PageDrafts drafts;
    final controller = _controller(
      draft: (id, _) async {
        requests.add(id);
        if (id == 5 && requests.where((r) => r == 5).length == 1) {
          drafts.invalidate(5);
        }
        if (id == 7) throw StateError('unreadable page');
        return _draft();
      },
    );
    addTearDown(controller.dispose);
    drafts = PageDrafts(controller);
    addTearDown(drafts.dispose);
    drafts.start(() => true);
    await _settle(tester, () => requests.length > _count);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    // Only the edited page is painted again. A failure is not retried.
    expect(requests, hasLength(_count + 1));
    expect(requests.where((id) => id == 5), hasLength(2));
    expect(drafts[5], isNotNull);
    expect(drafts[7], isNull);

    drafts.stop();
    drafts.invalidate(9);
    drafts.refresh();
    expect(requests, hasLength(_count + 1));
  });
}
