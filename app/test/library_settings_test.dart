import 'dart:async';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/library/library_settings.dart';

class _Library extends Fake implements NotebookLibrary {}

class _CancelPicker extends FileSelectorPlatform {
  bool opened = false;
  XFile? selection;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    opened = true;
    return selection;
  }
}

void main() {
  testWidgets('About opens the project repository and handles launch failure', (
    tester,
  ) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    var launched = false;
    const repository = 'https://github.com/oshriagronov/rust-note';
    var expectedUrl = repository;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'launch');
      expect(call.arguments['url'], expectedUrl);
      expect(call.arguments['useSafariVC'], isFalse);
      return launched;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: LibrarySettings(
          initial: const LocalPreferences(
            appearance: AppearanceMode.system,
            view: NotebookView.grid,
            sortBy: NotebookSort.name,
            ascending: true,
            leftHanded: false,
            fingerDrawing: false,
            presets: [],
            toolSelections: [],
          ),
          library: _Library(),
          onChanged: (_) => fail('Unexpected workspace change'),
          warnDurability: () => fail('Unexpected durability warning'),
          save: (_) async => fail('Unexpected preference change'),
        ),
      ),
    );
    await tester.tap(find.text('Backup and restore'));
    await tester.pumpAndSettle();
    expect(find.text('Back up library'), findsOneWidget);
    expect(find.text('Restore library'), findsOneWidget);
    expect(find.text('Export all as PDFs'), findsOneWidget);
    final previous = FileSelectorPlatform.instance;
    final picker = _CancelPicker();
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    await tester.tap(find.text('Restore library'));
    await tester.pumpAndSettle();
    expect(picker.opened, isTrue);
    expect(find.byType(SnackBar), findsNothing);
    picker.selection = XFile('Shared.note');
    await tester.tap(find.text('Restore library'));
    await tester.pumpAndSettle();
    expect(find.textContaining('use + → Import'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    final updates = const bool.fromEnvironment('RN_PLAY')
        ? findsNothing
        : findsOneWidget;
    expect(find.text('Check for new version automatically'), updates);
    expect(find.widgetWithText(OutlinedButton, 'Check for update'), updates);
    expect(find.text('github.com/oshriagronov/rust-note'), findsOneWidget);
    launched = true;
    expectedUrl = '$repository/blob/main/PRIVACY.md';
    await tester.tap(find.text('Privacy policy'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expectedUrl = repository;
    await tester.tap(find.text('GitHub repository'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    launched = false;
    await tester.tap(find.text('GitHub repository'));
    await tester.pumpAndSettle();
    expect(find.text('Could not open the GitHub repository.'), findsOneWidget);
  });

  testWidgets('settings autosave rolls back on failure and supports retry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final attempts = <LocalPreferences>[];
    final settings = LibrarySettings(
      initial: const LocalPreferences(
        appearance: AppearanceMode.light,
        view: NotebookView.grid,
        sortBy: NotebookSort.name,
        ascending: true,
        leftHanded: false,
        fingerDrawing: false,
        presets: [],
        toolSelections: [],
      ),
      library: _Library(),
      onChanged: (_) => fail('Unexpected workspace change'),
      warnDurability: () => fail('Unexpected durability warning'),
      save: (draft) async {
        attempts.add(draft);
        if (attempts.length == 1) throw StateError('Storage unavailable');
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => settings),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Brightness preview() =>
        Theme.of(tester.element(find.text('Theme'))).brightness;

    await tap('Open');
    await tap('Dark');
    expect(preview(), Brightness.light);
    expect(find.textContaining('Could not save settings'), findsOneWidget);
    await tap('Retry');
    expect(preview(), Brightness.dark);
    expect(find.text('Save settings'), findsNothing);
    await tap('Side');
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<bool>, 'Top'));
    await tester.pumpAndSettle();
    expect(attempts.last.editor!.toolbarAtTop, isTrue);
    for (final option in [
      'Content matches theme',
      'Keep device awake',
      'Hide status bar in note view',
      'Hide navigation bar in note view',
    ]) {
      final row = find.widgetWithText(SwitchListTile, option);
      await tester.ensureVisible(row);
      await tap(option);
    }
    expect(attempts.last.editor!.toolbarAtTop, isTrue);
    expect(attempts.last.editor!.contentMatchesTheme, isTrue);
    expect(attempts.last.editor!.keepDeviceAwake, isTrue);
    expect(attempts.last.editor!.hideStatusBar, isTrue);
    expect(attempts.last.editor!.hideNavigationBar, isTrue);
    await tap('Note editor');
    expect(find.text('Document defaults'), findsOneWidget);
    await tap('Handwriting & drawing');
    expect(find.text('Writing hand'), findsNothing);
    expect(find.text('Shape detection'), findsOneWidget);
    await tap('Straight lines');
    await tap('Square root detection');
    await tap('Scribble to erase');
    await tester.ensureVisible(find.text('Smart highlighter'));
    await tap('Smart highlighter');
    await tester.ensureVisible(find.text('Canvas haptics'));
    await tap('Canvas haptics');
    expect(attempts.last.editor!.straightLines, isFalse);
    expect(attempts.last.editor!.shapeHold, isTrue);
    expect(attempts.last.editor!.squareRoots, isFalse);
    expect(attempts.last.editor!.scribbleToErase, isFalse);
    expect(attempts.last.editor!.smartHighlighter, isFalse);
    expect(attempts.last.editor!.canvasHaptics, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Gestures');
    await tester.ensureVisible(find.text('Draw with fingers'));
    await tester.pumpAndSettle();
    await tap('Draw with fingers');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(attempts, hasLength(13));
    expect(attempts.last.fingerDrawing, isTrue);
    expect(attempts.last.appearance, AppearanceMode.dark);
  });

  testWidgets(
    'Hebrew title and template changes coalesce during a slow write',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(768, 1024);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<void>();
      final writes = <LocalPreferences>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: LibrarySettings(
            initial: const LocalPreferences(
              appearance: AppearanceMode.dark,
              view: NotebookView.list,
              sortBy: NotebookSort.created,
              ascending: true,
              leftHanded: true,
              fingerDrawing: false,
              presets: [],
              toolSelections: [],
            ),
            library: _Library(),
            onChanged: (_) => fail('Workspace changed'),
            warnDurability: () => fail('Storage warning'),
            save: (p) async {
              writes.add(p);
              if (writes.length == 1) await pending.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('עורך המחברות'));
      await tap(find.text('תבנית'));
      await tap(find.text('נקודות'));
      await tap(find.byTooltip('#fff7c9'));
      await tap(find.byType(BackButton));
      await tap(find.text('כותרת המחברת'));
      await tester.enterText(find.byType(TextField), 'יומן');
      await tester.pumpAndSettle();
      expect(find.textContaining('יומן'), findsWidgets);
      expect(writes, hasLength(1));
      pending.complete();
      await tester.pumpAndSettle();
      expect(writes, hasLength(2));
      expect(writes.last.editor!.paper, PagePaper.dots.index);
      expect(writes.last.editor!.paperRgb, 0xfff7c9);
      expect(writes.last.editor!.title, 'יומן');
      expect(writes.last.leftHanded, isTrue);
      await tap(find.byType(BackButton));
      await tap(find.text('כתב יד וציור'));
      expect(find.text('יד כותבת'), findsNothing);
      await tap(find.text('זיהוי צורות'));
      expect(writes.last.leftHanded, isTrue);
      await tap(find.byType(BackButton));
      await tap(find.text('הקלדה'));
      await tap(find.byTooltip('נטוי'));
      expect(writes.last.editor!.italic, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
