import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/api.dart';
import 'package:rust_note/bridge/generated/frb_generated.dart';
import 'package:rust_note/features/editor/editor_controller.dart';
import 'package:rust_note/features/editor/stroke_capture.dart' show WritingTool;

void main() {
  test(
    'uneven scribbles remove handwriting through the native session',
    () async {
      final directory = await Directory.systemTemp.createTemp('scribble-');
      addTearDown(() => directory.delete(recursive: true));
      // Flutter's host hook builds the bridge into the test bundle.
      final name = switch (Platform.operatingSystem) {
        'macos' => 'librust_lib_rust_note.dylib',
        'windows' => 'rust_lib_rust_note.dll',
        _ => 'librust_lib_rust_note.so',
      };
      final binary = File(
        'build/native_assets/${Platform.operatingSystem}/$name',
      );
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(binary.absolute.path),
      );
      addTearDown(RustLib.dispose);
      final library = await openLibrary(applicationSupport: directory.path);
      addTearDown(library.dispose);
      final book = await library.create(title: 'Handwriting');
      final session = await library.openNotebook(id: book.entry.id);
      addTearDown(session.dispose);
      final controller = EditorController(
        page: await session.loadSnapshot(),
        reopenPage: session.reopen,
        commitStroke: (input) =>
            session.commitPageStroke(pageId: 1, input: input),
        eraseScribble: (points) =>
            session.eraseScribble(pageId: 1, points: points),
        stepHistory: (command) =>
            session.editHistory(pageId: 1, command: command),
      );
      addTearDown(controller.dispose);

      Future<void> draw(List<Offset> path) async {
        const kind = PointerDeviceKind.stylus;
        expect(
          controller.start(const PointerDownEvent(kind: kind), path.first),
          isTrue,
        );
        for (final p in path.skip(1)) {
          controller.move(PointerMoveEvent(kind: kind, position: p), p);
        }
        controller.end(const PointerUpEvent(kind: kind), path.last);
        if (controller.saving) {
          final saved = Completer<void>();
          void onSaved() {
            if (!controller.saving) saved.complete();
          }

          controller.addListener(onSaved);
          try {
            await saved.future.timeout(const Duration(seconds: 5));
          } finally {
            controller.removeListener(onSaved);
          }
        }
        expect(controller.saveError, isNull);
      }

      const letter = [
        Offset(58, 45),
        Offset(58, 16),
        Offset(59, 36),
        Offset(67, 26),
        Offset(71, 42),
      ];
      for (final (tool, path) in [
        // A quick crossing, a loose hook and a short scrawl. None needs
        // to sweep across the letter three times.
        (
          WritingTool.pen,
          const [
            Offset(55, 25),
            Offset(68, 37),
            Offset(56, 36),
            Offset(66, 27),
          ],
        ),
        (
          WritingTool.fountain,
          const [
            Offset(60, 33),
            Offset(63, 28),
            Offset(57, 31),
            Offset(62, 32),
            Offset(59, 27),
          ],
        ),
        (
          WritingTool.pencil,
          const [
            Offset(56, 32),
            Offset(64, 26),
            Offset(62, 35),
            Offset(59, 29),
            Offset(66, 32),
          ],
        ),
        // One messy partial loop with a short exit.
        (
          WritingTool.pen,
          [
            for (var i = 0; i <= 25; i++)
              const Offset(61, 31) +
                  Offset.fromDirection(i * .3, 5 + i % 3 * .4),
          ],
        ),
        // The nib drifts away at lift after a tiny crossing.
        (
          WritingTool.pen,
          const [
            Offset(59, 29),
            Offset(63, 33),
            Offset(59, 32),
            Offset(63, 29),
            Offset(72, 25),
          ],
        ),
        // A cramped tangle with a long exit. No two turns line up.
        (
          WritingTool.pen,
          const [
            Offset(57, 36),
            Offset(66, 25),
            Offset(56, 28),
            Offset(63, 39),
            Offset(67, 24),
            Offset(55, 32),
            Offset(65, 34),
            Offset(58, 23),
            Offset(54, 35),
            Offset(68, 28),
            Offset(85, 32),
          ],
        ),
        // Small loops advancing across the letter.
        (
          WritingTool.pen,
          [
            for (var i = 0; i <= 40; i++)
              Offset(52 + i * .55, 31) + Offset.fromDirection(i * .47, 9),
          ],
        ),
        // A short, uneven zigzag tracking a word.
        (
          WritingTool.pen,
          const [
            Offset(39, 42),
            Offset(45, 20),
            Offset(51, 41),
            Offset(57, 17),
            Offset(63, 43),
            Offset(69, 22),
            Offset(75, 42),
          ],
        ),
        // One quick out-and-back followed by a shorter final pass.
        (
          WritingTool.pen,
          const [
            Offset(35, 28),
            Offset(84, 31),
            Offset(43, 33),
            Offset(63, 35),
          ],
        ),
        (
          WritingTool.pen,
          const [
            Offset(30, 25),
            Offset(64, 26),
            Offset(95, 29),
            Offset(78, 30),
            Offset(39, 33),
            Offset(60, 35),
            Offset(88, 38),
          ],
        ),
        (
          WritingTool.pen,
          const [
            Offset(55, 34),
            Offset(64, 33),
            Offset(56, 31),
            Offset(62, 30),
          ],
        ),
        (
          WritingTool.fountain,
          const [
            Offset(45, 26),
            Offset(90, 25),
            Offset(35, 30),
            Offset(81, 35),
            Offset(47, 38),
            Offset(94, 41),
          ],
        ),
        (
          WritingTool.fountain,
          const [
            Offset(54, 20),
            Offset(57, 42),
            Offset(60, 26),
            Offset(62, 43),
          ],
        ),
        (
          WritingTool.pencil,
          const [
            Offset(44, 37),
            Offset(75, 22),
            Offset(42, 40),
            Offset(85, 24),
            Offset(46, 41),
            Offset(79, 28),
          ],
        ),
      ]) {
        controller.selectTool(tool);
        await draw(const [Offset(61, 18), Offset(61, 43)]);
        await draw(letter);
        expect(controller.committed.value, hasLength(2));
        await draw(path);
        expect(controller.committed.value, isEmpty, reason: path.toString());
        expect((await session.loadSnapshot()).strokes, isEmpty);
        await controller.editHistory(PageEdit.undo);
        expect(controller.committed.value, hasLength(2));
        await controller.editHistory(PageEdit.redo);
        expect(controller.committed.value, isEmpty);
      }

      // Approximate the right-to-left pen paths at 1 s and 10 s in the
      // recording. Include short marks between the waves and nearby ink.
      const attempts = [
        [
          Offset(218, 78),
          Offset(199, 35),
          Offset(196, 102),
          Offset(189, 108),
          Offset(164, 55),
          Offset(165, 105),
          Offset(154, 111),
          Offset(119, 67),
          Offset(120, 114),
          Offset(105, 127),
          Offset(78, 91),
          Offset(63, 122),
          Offset(39, 105),
          Offset(34, 130),
        ],
        [
          Offset(202, 87),
          Offset(181, 47),
          Offset(173, 51),
          Offset(157, 100),
          Offset(134, 67),
          Offset(125, 74),
          Offset(111, 116),
          Offset(85, 81),
          Offset(73, 83),
          Offset(56, 135),
          Offset(48, 134),
          Offset(35, 113),
        ],
      ];
      for (final path in attempts) {
        for (final scale in [.45, 1.0]) {
          List<Offset> scaled(List<Offset> points) => [
            for (final point in points) point * scale,
          ];
          await draw(scaled(const [Offset(80, 165), Offset(97, 165)]));
          await draw(scaled(const [Offset(147, 65), Offset(153, 99)]));
          await draw(scaled(const [Offset(165, 65), Offset(172, 98)]));
          await draw(
            scaled(const [Offset(188, 54), Offset(186, 78), Offset(213, 82)]),
          );
          await draw(scaled(const [Offset(56, 119), Offset(60, 128)]));
          await draw(
            scaled(const [Offset(80, 126), Offset(91, 114), Offset(103, 130)]),
          );
          final neighbor = controller.committed.value.first;
          expect(controller.committed.value, hasLength(6));
          await draw(scaled(path));
          expect(controller.committed.value, [
            neighbor,
          ], reason: '$scale $path');
          await controller.editHistory(PageEdit.undo);
          expect(controller.committed.value, hasLength(6));
          for (var i = 0; i < 6; i++) {
            await controller.editHistory(PageEdit.undo);
          }
        }
      }

      // Ordinary zigzags crossing existing ink must survive. An erase gesture
      // drawn away from that ink must also be saved as a regular stroke.
      await draw(const [Offset(10, 35), Offset(120, 35)]);
      // A single handwritten O crosses the earlier line twice.
      await draw([
        for (var i = 0; i <= 32; i++)
          const Offset(60, 35) + Offset.fromDirection(i * .19635, 12),
      ]);
      await draw([
        for (var i = 0; i < 9; i++) Offset(10.0 + 10 * i, i.isEven ? 20 : 60),
      ]);
      await draw(const [
        Offset(30, 85),
        Offset(90, 87),
        Offset(39, 90),
        Offset(85, 95),
      ]);
      expect((await session.loadSnapshot()).strokes, hasLength(4));
    },
  );
}
