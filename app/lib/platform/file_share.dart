import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _shareChannel = MethodChannel('org.rustnote/file_share');

enum ExportFileType {
  zip('zip', 'application/zip'),
  pdf('pdf', 'application/pdf'),
  jpg('jpg', 'image/jpeg'),
  png('png', 'image/png'),
  note('note', 'application/octet-stream'),
  backup('rustnote', 'application/octet-stream');

  const ExportFileType(this.extension, this.mimeType);

  final String extension;
  final String mimeType;
}

/// Null means cancellation, false means the selected file had the wrong type.
Future<bool?> pickLibraryBackup(Future<void> Function(String) restore) async {
  if (!Platform.isAndroid) {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          extensions: ['rustnote'],
          mimeTypes: ['application/octet-stream', 'application/zip'],
          uniformTypeIdentifiers: ['org.rustnote.notebook-backup'],
        ),
      ],
    );
    if (file == null) return null;
    if (!file.name.toLowerCase().endsWith('.rustnote')) return false;
    await restore(file.path);
    return true;
  }
  return pickAndroidBackup(restore);
}

Future<bool?> pickAndroidBackup(Future<void> Function(String) restore) async {
  final directory = await Directory.systemTemp.createTemp('restore-');
  try {
    final path = '${directory.path}/library.rustnote';
    final copied = await _shareChannel.invokeMethod<bool>('pickBackup', {
      'path': path,
    });
    if (copied == true) await restore(path);
    return copied;
  } finally {
    await _deleteTemporaryDirectory(directory);
  }
}

Future<void> exportFile({
  required ExportFileType type,
  required String title,
  bool saveBackup = false,
  List<String> suffixes = const [''],
  required Rect origin,
  required Future<void> Function(File, int) write,
}) async {
  final cache = await getTemporaryDirectory();
  final exports = Directory('${cache.path}/file-shares');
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
  try {
    final files = <File>[];
    for (final (index, suffix) in suffixes.indexed) {
      final output = File(
        '${directory.path}/$filename$suffix.${type.extension}',
      );
      await write(output, index);
      files.add(output);
    }
    if (Platform.isAndroid && saveBackup) {
      await _shareChannel.invokeMethod<void>('saveBackup', {
        'path': files.single.path,
      });
      await _deleteTemporaryDirectory(directory);
    } else {
      await _shareChannel.invokeMethod<void>('shareFile', {
        'path': files.first.path,
        if (files.length > 1) 'paths': files.map((f) => f.path).toList(),
        'mimeType': type.mimeType,
        'x': origin.left,
        'y': origin.top,
        'width': origin.width,
        'height': origin.height,
      });
    }
  } catch (_) {
    await _deleteTemporaryDirectory(directory);
    rethrow;
  }
}

Future<void> _deleteTemporaryDirectory(Directory directory) async {
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // The OS can reclaim the cache later.
  }
}
