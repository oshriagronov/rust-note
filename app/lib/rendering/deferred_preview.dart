import 'dart:async';

import 'package:flutter/widgets.dart';

/// Skip bridge calls for tiles that only pass through the viewport during a fling.
/// Once a tile starts loading, keep it visible through subsequent scrolls.
class DeferredPreview extends StatefulWidget {
  const DeferredPreview({required this.builder, this.placeholder, super.key});

  final WidgetBuilder builder;

  /// Shown until the scroll slows down, including during drags. Without one,
  /// only a fast fling leaves the tile empty.
  final WidgetBuilder? placeholder;

  @override
  State<DeferredPreview> createState() => _DeferredPreviewState();
}

class _DeferredPreviewState extends State<DeferredPreview> {
  static const _interval = Duration(milliseconds: 100);
  static const _slow = 24.0;

  bool _started = false;
  Timer? _timer;

  /// Check again until the grid stops or moves slowly enough to read.
  void _wait(ScrollPosition position) {
    if (_timer != null) return;
    final from = position.pixels;
    _timer = Timer(_interval, () {
      _timer = null;
      if (!mounted) return;
      final current = Scrollable.maybeOf(context)?.position;
      if (current == null ||
          !current.isScrollingNotifier.value ||
          (current.pixels - from).abs() < _slow) {
        setState(() => _started = true);
      } else {
        _wait(current);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_started) return widget.builder(context);
    if (widget.placeholder case final placeholder?) {
      final position = Scrollable.maybeOf(context)?.position;
      if (position != null && position.isScrollingNotifier.value) {
        _wait(position);
        return placeholder(context);
      }
    } else if (Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return const SizedBox.expand();
    }
    _timer?.cancel();
    _started = true;
    return widget.builder(context);
  }
}
