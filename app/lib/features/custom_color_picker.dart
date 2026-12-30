import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../popup_menu.dart';

Future<void> showDeleteColorMenu(
  BuildContext context,
  String Function(String, String) label,
  VoidCallback onDelete, {
  bool library = false,
}) async {
  final remove = await showAppMenu<bool>(
    context: context,
    position: PopupMenuPosition.under,
    offset: const Offset(0, 10),
    items: [
      if (library)
        menuAction(
          true,
          label('Delete color', 'מחיקת צבע'),
          MenuGlyph.delete,
          destructive: true,
        )
      else
        popupAction(true, label('Delete color', 'מחיקת צבע')),
    ],
  );
  if (context.mounted && remove == true) onDelete();
}

const autoInkDisc = BoxDecoration(
  shape: BoxShape.circle,
  gradient: LinearGradient(
    colors: [Colors.black, Colors.white],
    stops: [.5, .5],
  ),
);

class CustomColorPicker extends StatefulWidget {
  const CustomColorPicker({
    super.key,
    required this.initial,
    required this.label,
    required this.onBack,
  });
  final int initial;
  final String Function(String, String) label;
  final VoidCallback onBack;
  @override
  State<CustomColorPicker> createState() => _CustomColorPickerState();
}

class _CustomColorPickerState extends State<CustomColorPicker> {
  late HSVColor hsv = HSVColor.fromColor(Color(0xff000000 | widget.initial));
  late final hex = TextEditingController(text: _digits);
  bool valid = true;
  String get _digits => (hsv.toColor().toARGB32() & 0xffffff)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void _change(HSVColor color) {
    setState(() {
      hsv = color;
      valid = true;
      hex.text = _digits;
    });
  }

  void _enter(String text) {
    final digits = text.trim();
    setState(() {
      valid = RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(digits);
      if (valid) {
        hsv = HSVColor.fromColor(
          Color(0xff000000 | int.parse(digits, radix: 16)),
        );
      }
    });
  }

  void _confirm() {
    if (valid) Navigator.pop(context, hsv.toColor().toARGB32() & 0xffffff);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: label('Back to colors', 'חזרה לצבעים'),
              onPressed: widget.onBack,
              icon: const Icon(AppIcons.chevronLeft, size: 18),
            ),
            const Spacer(),
            Flexible(
              flex: 2,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 124),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: TextField(
                    controller: hex,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'^#')),
                    ],
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      prefixText: '# ',
                      hintText: 'RRGGBB',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 10,
                      ),
                      errorText: valid ? null : 'RRGGBB',
                    ),
                    onChanged: _enter,
                    onSubmitted: (_) => _confirm(),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: hsv.toColor(),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
            ),
            IconButton(
              tooltip: label('Use color', 'אישור צבע'),
              onPressed: valid ? _confirm : null,
              icon: const Icon(AppIcons.check, size: 28),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              _ColorSurface(
                label: label('Saturation and brightness', 'רוויה ובהירות'),
                position: Offset(hsv.saturation, 1 - hsv.value),
                onPick: (p) =>
                    _change(hsv.withSaturation(p.dx).withValue(1 - p.dy)),
                child: AspectRatio(
                  aspectRatio: 2.4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white,
                          hsv.withSaturation(1).withValue(1).toColor(),
                        ],
                      ),
                    ),
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _ColorSurface(
                label: label('Hue', 'גוון'),
                position: Offset(hsv.hue / 360, .5),
                onPick: (p) => _change(hsv.withHue(p.dx * 360)),
                hue: true,
                child: const SizedBox(
                  height: 44,
                  child: Center(
                    child: SizedBox(
                      height: 9,
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.all(Radius.circular(5)),
                          gradient: LinearGradient(
                            colors: [
                              Color(0xffff0000),
                              Color(0xffffff00),
                              Color(0xff00ff00),
                              Color(0xff00ffff),
                              Color(0xff0000ff),
                              Color(0xffff00ff),
                              Color(0xffff0000),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorSurface extends StatelessWidget {
  const _ColorSurface({
    required this.label,
    required this.position,
    required this.onPick,
    required this.child,
    this.hue = false,
  });
  final String label;
  final Offset position;
  final ValueChanged<Offset> onPick;
  final Widget child;
  final bool hue;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, bounds) {
      final width = bounds.maxWidth;
      final height = hue ? 44.0 : width / 2.4;
      void select(Offset point) => onPick(
        Offset((point.dx / width).clamp(0, 1), (point.dy / height).clamp(0, 1)),
      );
      final diameter = hue ? 28.0 : 26.0;
      return Semantics(
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (event) => select(event.localPosition),
          onPanUpdate: (event) => select(event.localPosition),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(8), child: child),
              Positioned(
                left: position.dx * width - diameter / 2,
                top: position.dy * height - diameter / 2,
                child: Container(
                  width: diameter,
                  height: diameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: hue ? Colors.white : null,
                    border: Border.all(color: Colors.white, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 6,
                        blurStyle: BlurStyle.outer,
                      ),
                    ],
                  ),
                  child: hue
                      ? Center(
                          child: Icon(
                            Icons.circle,
                            size: 9,
                            color: HSVColor.fromAHSV(
                              1,
                              position.dx * 360,
                              1,
                              1,
                            ).toColor(),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
