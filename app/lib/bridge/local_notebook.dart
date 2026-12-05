import 'package:path_provider/path_provider.dart';

import 'generated/api.dart';
import 'generated/frb_generated.dart';

Future<void>? _bridgeReady;

Future<NotebookLibrary> openLocalLibrary() async {
  final applicationSupport = await getApplicationSupportDirectory();
  return openLibraryIn(applicationSupport.path);
}

Future<NotebookLibrary> openLibraryIn(String applicationSupport) async {
  await (_bridgeReady ??= RustLib.init());
  return openLibrary(applicationSupport: applicationSupport);
}
