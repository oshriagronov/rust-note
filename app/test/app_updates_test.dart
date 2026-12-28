import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/platform/app_updates.dart';

const _tag = 'v0.16.10';
const _packageBase =
    'https://github.com/oshriagronov/rust-note/releases/download/$_tag';

Map<String, Object> _release() => {
  'tag_name': _tag,
  'draft': false,
  'prerelease': false,
  'assets': [
    for (final ext in ['apk', 'ipa'])
      {
        'name': 'rust-note-$_tag.$ext',
        'browser_download_url': '$_packageBase/rust-note-$_tag.$ext',
        'size': 100,
      },
  ],
};

void main() {
  test('only direct Android builds can check for updates', () async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(supportsAppUpdates, isFalse);
    expect(await checkForAppUpdate(automatic: true), isNull);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(supportsAppUpdates, !const bool.fromEnvironment('RN_PLAY'));
    if (const bool.fromEnvironment('RN_PLAY')) {
      expect(await checkForAppUpdate(), isNull);
    }
  });

  test('numerically compares versions and selects only the APK', () {
    final release = _release();
    final android = parseAppRelease(release, '0.16.9')!;
    expect(android.version, '0.16.10');
    expect(android.asset.toString(), '$_packageBase/rust-note-$_tag.apk');
    expect(android.size, 100);
  });

  test('skips current, older, draft and pre-release versions', () {
    expect(parseAppRelease(_release(), '0.16.10'), isNull);
    expect(parseAppRelease(_release(), '0.17.0'), isNull);
    for (final field in ['draft', 'prerelease']) {
      final release = _release()..[field] = true;
      expect(parseAppRelease(release, '0.16.9'), isNull);
    }
  });

  test('rejects release metadata without the official APK URL', () {
    final release = _release()
      ..['assets'] = [
        {
          'name': 'rust-note-$_tag.apk',
          'browser_download_url': 'https://example.com/rust-note-$_tag.apk',
          'size': 100,
        },
      ];
    expect(() => parseAppRelease(release, '0.16.9'), throwsFormatException);
  });
}
