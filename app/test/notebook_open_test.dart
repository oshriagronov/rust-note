import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_screen.dart';

class _Library extends Fake implements NotebookLibrary {
  final pending = Completer<NotebookSession>();
  int attempts = 0;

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

void main() {
  testWidgets('slow open shows progress once and clears it on failure', (
    tester,
  ) async {
    final library = _Library();
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(open: () async => library, onPreferences: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Algebra'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 299));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Opening notebook…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Algebra'));
    expect(library.attempts, 1);
    library.pending.completeError(TimeoutException('busy'));
    await tester.pumpAndSettle();
    expect(find.text('Opening notebook…'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('Could not load notebook'), findsOneWidget);
  });
}
