import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/bridge/generated/frb_generated.dart';

void main() {
  test('Android loads the packaged Rust bridge by its native name', () {
    // Host tests that inject a library path bypass the mobile loader.
    const loader = RustLib.kDefaultExternalLibraryLoaderConfig;
    expect('lib${loader.stem}.so', 'librust_lib_rust_note.so');
  });
}
