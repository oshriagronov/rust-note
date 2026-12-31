import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/platform/file_share.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('org.rustnote/file_share');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  for (final outcome in [
    'success',
    'cancel',
    'wrong type',
    'copy error',
    'restore error',
  ]) {
    test('Android backup picker cleans up after $outcome', () async {
      late File staged;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickBackup');
        staged = File(call.arguments['path'] as String);
        expect(call.arguments, {'path': staged.path});
        if (outcome == 'cancel') return null;
        if (outcome == 'wrong type') return false;
        await staged.writeAsString('backup');
        if (outcome == 'copy error') {
          throw PlatformException(code: 'open_failed');
        }
        return true;
      });
      var attempts = 0;
      final result = pickAndroidBackup((path) async {
        attempts++;
        expect(path, staged.path);
        expect(await File(path).readAsString(), 'backup');
        if (outcome == 'restore error') throw const FormatException();
      });
      switch (outcome) {
        case 'copy error':
          await expectLater(result, throwsA(isA<PlatformException>()));
        case 'restore error':
          await expectLater(result, throwsFormatException);
        default:
          expect(
            await result,
            outcome == 'cancel' ? null : outcome == 'success',
          );
      }
      expect(
        attempts,
        outcome == 'success' || outcome == 'restore error' ? 1 : 0,
      );
      expect(await staged.parent.exists(), isFalse);
    });
  }
}
