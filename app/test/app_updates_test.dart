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
  test('numerically compares versions and selects each platform package', () {
    final release = _release();
    final android = parseAppRelease(release, '0.16.9', android: true)!;
    final ipad = parseAppRelease(release, '0.16.9', android: false)!;
    expect(android.version, '0.16.10');
    expect(android.asset.toString(), '$_packageBase/rust-note-$_tag.apk');
    expect(android.size, 100);
    expect(ipad.asset.toString(), '$_packageBase/rust-note-$_tag.ipa');
  });

  test('skips current, older, draft and pre-release versions', () {
    expect(parseAppRelease(_release(), '0.16.10', android: true), isNull);
    expect(parseAppRelease(_release(), '0.17.0', android: true), isNull);
    for (final field in ['draft', 'prerelease']) {
      final release = _release()..[field] = true;
      expect(parseAppRelease(release, '0.16.9', android: true), isNull);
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
    expect(
      () => parseAppRelease(release, '0.16.9', android: true),
      throwsFormatException,
    );
  });
}
