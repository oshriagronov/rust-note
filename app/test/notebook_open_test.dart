import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_screen.dart';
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
        title: 'Algebra',
        favorite: false,
        createdMs: 1,
        modifiedMs: 1,
        infiniteCanvas: false,
        pageCount: 1,
      ),
    ],
    folders: [],
    unreadableNotebooks: 0,
    preferences: LocalPreferences(
      appearance: AppearanceMode.light,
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
