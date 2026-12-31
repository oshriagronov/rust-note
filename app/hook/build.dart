import 'dart:io';

import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Hooks do not see custom environment variables or Dart defines, so
    // scripts/build-device.sh --filled leaves this file while it builds.
    final filled = input.packageRoot.resolve('.filled-notebooks');
    output.dependencies.add(filled);
    await FlutterRustBridgeNativeAssetsBuilder(
      assetName: 'bridge/generated/frb_generated.io.dart',
      cratePath: '../rust/crates/bridge',
      features: [if (File.fromUri(filled).existsSync()) 'filled-notebooks'],
      extraCargoBuildArgs: const ['--locked'],
    ).run(input: input, output: output);
  });
}
