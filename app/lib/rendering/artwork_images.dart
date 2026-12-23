import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'ink_path.dart';

/// Decodes images only while their page or thumbnail is mounted.
class ArtworkImages extends StatefulWidget {
  const ArtworkImages({
    required this.marks,
    required this.builder,
    this.visible,
    super.key,
  });

  final List<InkPath> marks;
  final Rect? visible;
  final Widget Function(Map<int, ui.Image>) builder;

  @override
  State<ArtworkImages> createState() => _ArtworkImagesState();
}

class _ArtworkImagesState extends State<ArtworkImages> {
  late List<InkPath> _imageMarks;
  final _images = <int, ui.Image>{};
  final _failed = <int>{};
  bool _loading = false;
  Map<int, Uint8List> _wanted = const {};
  Map<int, ui.Image> _paintImages = const {};

  @override
  void initState() {
    super.initState();
    _indexImages();
    _prepare();
  }

  @override
  void didUpdateWidget(ArtworkImages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.marks != widget.marks) _indexImages();
    if (oldWidget.marks != widget.marks ||
        oldWidget.visible != widget.visible) {
      _prepare();
    }
  }

  // Committed lists change on edits. Panning only needs to revisit PNGs.
  void _indexImages() {
    _imageMarks = widget.marks.where((mark) => mark.png != null).toList();
  }

  void _prepare() {
    if (_imageMarks.isEmpty && _wanted.isEmpty) return;
    final visible = widget.visible;
    _wanted = {
      for (final mark in _imageMarks)
        if (mark.id case final id?)
          if (mark.png case final png?
              when visible == null || visible.overlaps(mark.bounds))
            id: png,
    };
    final removed = _images.keys
        .where((id) => !_wanted.containsKey(id))
        .toList();
    for (final id in removed) {
      _images.remove(id)!.dispose();
    }
    if (removed.isNotEmpty) _paintImages = Map.unmodifiable(_images);
    unawaited(_decodeVisible());
  }

  Future<void> _decodeVisible() async {
    if (_loading) return;
    _loading = true;
    try {
      while (mounted) {
        final next = _wanted.entries
            .where(
              (entry) =>
                  !_images.containsKey(entry.key) &&
                  !_failed.contains(entry.key),
            )
            .firstOrNull;
        if (next == null) return;
        try {
          final image = await decodeImageFromList(next.value);
          if (!mounted || !_wanted.containsKey(next.key)) {
            image.dispose();
            continue;
          }
          setState(() {
            _images[next.key] = image;
            _paintImages = Map.unmodifiable(_images);
          });
        } catch (error, stack) {
          _failed.add(next.key);
          developer.log(
            'Embedded image could not render',
            name: 'rust_note',
            error: error,
            stackTrace: stack,
          );
        }
      }
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_paintImages);
}
