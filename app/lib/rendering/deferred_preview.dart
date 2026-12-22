import 'package:flutter/widgets.dart';

/// Skip bridge calls for tiles that only pass through the viewport during a fling.
/// Once a tile starts loading, keep it visible through subsequent scrolls.
class DeferredPreview extends StatefulWidget {
  const DeferredPreview({required this.builder, super.key});

  final WidgetBuilder builder;

  @override
  State<DeferredPreview> createState() => _DeferredPreviewState();
}

class _DeferredPreviewState extends State<DeferredPreview> {
  bool _started = false;

  @override
  Widget build(BuildContext context) {
    if (!_started && Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return const SizedBox.expand();
    }
    _started = true;
    return widget.builder(context);
  }
}
