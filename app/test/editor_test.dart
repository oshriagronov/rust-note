import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/editor_screen.dart';
import 'package:rust_note/features/editor/writing_canvas.dart';

const _blankPage = PageSnapshot(
  paper: PagePaper.blank,
  canUndo: false,
  canRedo: false,
  notebookId: 'test-notebook',
  title: 'Test notebook',
  pageId: 1,
  width: 768,
  height: 1024,
  maxStrokeSamples: 16_384,
  strokes: [],
);

void main() {
  testWidgets('previews stylus ink and keeps pending strokes in order', (
    tester,
  ) async {
    final commits = <StrokeInput>[];
    final replies = <Completer<StrokeUpdate>>[];
    final controller = EditorController(
      page: _blankPage,
      commitStroke: (input) {
        commits.add(input);
        final reply = Completer<StrokeUpdate>();
        replies.add(reply);
        return reply.future;
      },
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final origin = tester.getCenter(find.byKey(writingSurfaceKey));

    await tester.dragFrom(origin, const Offset(20, 0));
    expect(commits, isEmpty);
    final pen = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(25, 10));
    await tester.pump();
    expect(
      controller.preview.value.single.path.contains(const Offset(384, 288)),
      isTrue,
    );
    expect(commits, isEmpty);

    await pen.up();
    await tester.pump();
    expect(commits, hasLength(1));
    expect(controller.preview.value, hasLength(1));
    expect(controller.canReopen, isFalse);
    expect(commits.first.samples.first.x, closeTo(384, 0.001));
    expect(commits.first.samples.first.timeMs, 0);

    await tester.dragFrom(
      origin,
      const Offset(-25, 10),
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump();
    expect(commits, hasLength(1));
    expect(controller.preview.value, hasLength(2));

    replies[0].complete(_update(commits[0], 1));
    await tester.pump();
    expect(commits, hasLength(2));
    expect(controller.committed.value, hasLength(1));
    expect(controller.preview.value, hasLength(1));

    replies[1].complete(_update(commits[1], 2));
    await tester.pump();
    expect(controller.committed.value, hasLength(2));
    expect(controller.preview.value, isEmpty);
    expect(controller.canReopen, isTrue);
    expect(find.text('Saved on this device'), findsNothing);

    await tester.tap(find.byTooltip('Pen'));
    await tester.pumpAndSettle();
    expect(find.text('Dashed'), findsNothing);
    await tester.tap(find.byTooltip('Line style'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Dashed'));
    await tester.pumpAndSettle();
    expect(controller.line, StrokeLine.dashed);
  });

  testWidgets('keeps failed ink visible and retries without losing it', (
    tester,
  ) async {
    final attempts = <StrokeInput>[];
    final controller = EditorController(
      page: _blankPage,
      fingerDrawing: true,
      commitStroke: (input) async {
        attempts.add(input);
        if (attempts.length == 1) {
          throw StateError('Disk temporarily unavailable');
        }
        return _update(input, 1);
      },
      reopenPage: () async => _blankPage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: EditorScreen(controller: controller)),
    );
    final surface = find.byKey(writingSurfaceKey);
    await tester.drag(surface, const Offset(30, 15));
    await tester.pump();
    expect(find.textContaining('Disk temporarily unavailable'), findsOneWidget);
    expect(controller.preview.value, hasLength(1));
    expect(controller.committed.value, isEmpty);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(attempts, hasLength(2));
    expect(attempts.first.samples, attempts.last.samples);
    expect(controller.preview.value, isEmpty);
    expect(controller.committed.value, hasLength(1));
  });

  testWidgets(
    'cancels interrupted strokes and lays out both tablet orientations',
    (tester) async {
      final controller = EditorController(
        page: _blankPage,
        commitStroke: (input) async => throw StateError('Unexpected commit'),
        reopenPage: () async => _blankPage,
      );
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: EditorScreen(controller: controller)),
      );
      final canvas = find.byKey(writingSurfaceKey);
      final firstSize = tester.getSize(canvas);
      final pen = await tester.startGesture(
        tester.getCenter(canvas),
        kind: PointerDeviceKind.stylus,
      );
      await pen.cancel();
      await tester.pump();
      expect(controller.preview.value, isEmpty);
      expect(controller.canReopen, isTrue);

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      final rotatedSize = tester.getSize(canvas);
      expect(firstSize.height, greaterThan(rotatedSize.height));
      expect(firstSize, const Size(800, 1200));
      expect(rotatedSize, const Size(1200, 800));
      expect(tester.takeException(), isNull);
    },
  );
}

StrokeUpdate _update(StrokeInput input, int id) => StrokeUpdate(
  durable: true,
  stroke: RenderedStroke(
    id: id,
    rgb: input.rgb,
    opacity: input.opacity,
    points: input.samples
        .map(
          (sample) => RenderPoint(
            x: sample.x,
            y: sample.y,
            radius: 2,
            breakBefore: false,
          ),
        )
        .toList(),
  ),
);
