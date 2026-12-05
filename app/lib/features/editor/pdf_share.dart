import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _shareChannel = MethodChannel('org.rustnote/pdf_share');

Future<void> sharePdf(Uint8List bytes, String title, Rect origin) async {
  final cache = await getTemporaryDirectory();
  final exports = Directory('${cache.path}/pdf-shares');
  await exports.create(recursive: true);

  // Keep recent files available to share targets that read after the chooser
  // closes. Only remove old files created in the export cache.
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  await for (final entry in exports.list(followLinks: false)) {
    if (entry is! Directory ||
        !entry.path.split(Platform.pathSeparator).last.startsWith('export-')) {
      continue;
    }
    try {
      if ((await entry.stat()).modified.isBefore(cutoff)) {
        await entry.delete(recursive: true);
      }
    } on FileSystemException {
      // Cache cleanup must not interfere with a new share.
    }
  }

  final directory = await exports.createTemp('export-');
  final clean = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
  final filename = clean.isEmpty
      ? 'Rust Note'
      : String.fromCharCodes(clean.runes.take(60));
  final file = File('${directory.path}/$filename.pdf');
  try {
    await file.writeAsBytes(bytes, flush: true);
    await _shareChannel.invokeMethod<void>('sharePdf', {
      'path': file.path,
      'x': origin.left,
      'y': origin.top,
      'width': origin.width,
      'height': origin.height,
    });
  } catch (_) {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The OS can reclaim the cache later.
    }
    rethrow;
  }
}
