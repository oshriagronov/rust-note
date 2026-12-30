part of 'editor_screen.dart';

enum _TextEdge {
  left(Alignment.centerLeft),
  right(Alignment.centerRight),
  top(Alignment.topCenter),
  bottom(Alignment.bottomCenter);

  const _TextEdge(this.alignment);
  final Alignment alignment;
}

// Keep the first line at the tap until the actual field would be obscured.
class _TextPlacement extends SingleChildLayoutDelegate {
  const _TextPlacement(this.anchor, this.width, this.height);
  final Offset anchor;
  final double width;
  final double height;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: height);
  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (anchor.dx - 7).clamp(0.0, size.width - childSize.width),
    (anchor.dy - 7).clamp(0.0, size.height - childSize.height),
  );
  @override
  bool shouldRelayout(_TextPlacement oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      height != oldDelegate.height;
}

class _TextEntry extends StatefulWidget {
  const _TextEntry({
    required this.controller,
    required this.position,
    required this.view,
    required this.original,
    required this.label,
    required this.close,
  });
  final EditorController controller;
  final Offset position;
  final PaperViewport view;
  final InkPath? original;
  final EditorLabel label;
  final VoidCallback close;
  @override
  State<_TextEntry> createState() => _TextEntryState();
}

class _TextEntryState extends State<_TextEntry> {
  late final _text = TextEditingController(text: widget.original?.media?.label);
  final _focus = FocusNode();
  late final _defaults = widget.controller.editorDefaults;
  late double _size =
      widget.original?.media?.fontSize ??
      NoteTextSize.nearest(_defaults?.fontSize ?? NoteTextSize.small.points)
          .points
          .toDouble();
  late int _color = widget.original?.rgb ?? widget.controller.textColor;
  late final _initial =
      widget.original?.media?.format ??
      FontFormat(
        bold: _defaults?.bold ?? false,
        italic: _defaults?.italic ?? false,
        underline: _defaults?.underline ?? false,
        spacing: _defaults?.spacing ?? 10,
      );
  late bool _bold = _initial.bold;
  late bool _italic = _initial.italic;
  late bool _underline = _initial.underline;
  late int _alignment = _initial.alignment;
  bool _busy = false;
  bool _failed = false;
  // Sizes are local page units. Only the editor's view transform scales glyphs.
  static const _grip = 20.0;
  static const _inset = 7.0;
  final _boxKey = GlobalKey();
  final _fieldKey = GlobalKey();
  late TextFrame? _frame = _initial.frame;
  Rect? _startBox;
  Offset? _startPointer;
  double _minHeight = 0;

  Offset get _localOrigin {
    final media = widget.original?.media;
    return media == null ? widget.position : Offset(media.x, media.y);
  }

  void _startResize(DragDownDetails event, double scale) {
    final size = _boxKey.currentContext!.size!;
    final width = (size.width - 2 * _inset) / scale;
    final height = (size.height - 2 * _inset) / scale;
    final page = widget.view.page;
    final origin = _frame == null ? _localOrigin : Offset(_frame!.x, _frame!.y);
    _startPointer = event.globalPosition;
    _minHeight = math.max(
      1.0,
      (_fieldKey.currentContext!.size!.height - 2 * _inset) / scale,
    );
    _startBox = Rect.fromLTWH(
      origin.dx.clamp(0.0, math.max(0.0, page.width - width)),
      origin.dy.clamp(0.0, math.max(0.0, page.height - height)),
      math.min(page.width, width),
      math.min(page.height, height),
    );
  }

  void _resize(_TextEdge edge, DragUpdateDetails event, double scale) {
    final r = _startBox!;
    final d = (event.globalPosition - _startPointer!) / scale;
    final page = widget.view.page;
    final minWidth = math.min(r.width, math.max(72.0, _size * 1.5));
    final minHeight = math.min(r.height, _minHeight);
    final left = edge == _TextEdge.left
        ? (r.left + d.dx).clamp(0.0, math.max(0.0, r.right - minWidth))
        : r.left;
    final top = edge == _TextEdge.top
        ? (r.top + d.dy).clamp(0.0, math.max(0.0, r.bottom - minHeight))
        : r.top;
    final right = edge == _TextEdge.right
        ? (r.right + d.dx).clamp(
            math.min(page.width, r.left + minWidth),
            page.width,
          )
        : r.right;
    final bottom = edge == _TextEdge.bottom
        ? (r.bottom + d.dy).clamp(
            math.min(page.height, r.top + minHeight),
            page.height,
          )
        : r.bottom;
    setState(() {
      _frame = TextFrame(
        x: left.toDouble(),
        y: top.toDouble(),
        width: (right - left).toDouble(),
        height: (bottom - top).toDouble(),
      );
      _failed = false;
    });
  }

  Widget _handle(_TextEdge edge, double scale, Color color) {
    final side = edge == _TextEdge.left || edge == _TextEdge.right;
    return Positioned.fill(
      child: Align(
        alignment: edge.alignment,
        child: MouseRegion(
          cursor: side
              ? SystemMouseCursors.resizeLeftRight
              : SystemMouseCursors.resizeUpDown,
          child: GestureDetector(
            key: ValueKey('text-resize-${edge.name}'),
            behavior: HitTestBehavior.opaque,
            onPanDown: _busy ? null : (details) => _startResize(details, scale),
            onPanUpdate: _busy
                ? null
                : (details) => _resize(edge, details, scale),
            child: SizedBox.square(
              dimension: 2 * _grip,
              child: Center(
                child: Container(
                  width: side ? 9 : 24,
                  height: side ? 24 : 9,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _text.text.trim().isEmpty) return;
    final format = FontFormat(
      bold: _bold,
      italic: _italic,
      underline: _underline,
      spacing: _initial.spacing,
      alignment: _alignment,
      frame: _frame,
    );
    final original = widget.original;
    if (original != null &&
        original.media?.label == _text.text &&
        original.media?.fontSize == _size &&
        original.rgb == _color &&
        format == _initial) {
      widget.close();
      return;
    }
    setState(() => _busy = true);
    final ok = await widget.controller.insertText(
      widget.position,
      _text.text,
      _size,
      format: format,
      rgb: _color,
      replaceId: original?.id,
    );
    if (!mounted) return;
    if (ok) {
      widget.close();
    } else {
      setState(() {
        _busy = false;
        _failed = true;
      });
      _focus.requestFocus();
    }
  }

  Future<void> _chooseColor() async {
    final value = await pickTextColor(
      context,
      widget.controller,
      widget.label,
      _color,
    );
    if (!mounted) return;
    if (value != null && value >= 0) setState(() => _color = value);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final controller = widget.controller;
    final white = useWhiteInk(
      controller.page.paperRgb,
      controller.committed.value,
      inverted:
          theme.brightness == Brightness.dark &&
          (_defaults?.contentMatchesTheme ?? false),
    );
    final ink = _color == autoInk
        ? (white ? Colors.white : Colors.black)
        : Color(0xff000000 | _color);
    final first = RegExp(r'[A-Za-z\u0590-\u08FF]')
        .firstMatch(_text.text)
        ?.group(0);
    final direction = first == null
        ? Directionality.of(context)
        : first.codeUnitAt(0) >= 0x590
        ? TextDirection.rtl
        : TextDirection.ltr;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final frame = _frame;
    final delta = frame == null
        ? Offset.zero
        : Offset(frame.x, frame.y) - _localOrigin;
    final transform = widget.original?.media?.transform;
    final scale =
        widget.view.scale *
        (transform == null
            ? 1.0
            : math.sqrt(transform.a * transform.a + transform.b * transform.b));
    final anchor =
        widget.view.toScreen(widget.position) +
        delta * scale -
        const Offset(_grip, _grip);
    final width = frame != null
        ? frame.width * scale
        : math.min(
                420.0,
                math.max(
                  widget.view.page.width - widget.position.dx,
                  math.min(320.0, _size * 6),
                ),
              ) *
              scale;
    final editing = widget.original != null;
    return Stack(
      children: [
        const Positioned.fill(
          child: ModalBarrier(dismissible: false, color: Colors.transparent),
        ),
        Positioned.fill(
          bottom: keyboard + 64,
          child: LayoutBuilder(
            builder: (context, bounds) {
              if (bounds.maxHeight < 80 || bounds.maxWidth < 80) {
                return const SizedBox.shrink();
              }
              final w = math.min(
                bounds.maxWidth,
                math.max(80.0, width + 2 * (_inset + _grip)),
              );
              final h = math.min(
                bounds.maxHeight,
                math.max(88.0, _size * scale * 4 + 36) + 2 * _grip,
              );
              final maxHeight = frame == null ? h : bounds.maxHeight;
              final minHeight = math.min(
                maxHeight - 2 * _grip,
                math.max(40.0, (frame?.height ?? 0) * scale + 2 * _inset),
              );
              return CustomSingleChildLayout(
                delegate: _TextPlacement(anchor, w, maxHeight),
                child: TextFieldTapRegion(
                  child: Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(_grip),
                        child: Container(
                          key: _boxKey,
                          constraints: BoxConstraints(minHeight: minHeight),
                          foregroundDecoration: BoxDecoration(
                            border: Border.all(
                              color: white ? Colors.white : Colors.black87,
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Flexible(
                                child: SizedBox(
                                  key: _fieldKey,
                                  child: TextField(
                                    key: const ValueKey('page-text-entry'),
                                    controller: _text,
                                    focusNode: _focus,
                                    autofocus: true,
                                    textDirection: direction,
                                    textAlign: [
                                      TextAlign.start,
                                      TextAlign.left,
                                      TextAlign.center,
                                      TextAlign.right,
                                    ][_alignment],
                                    style: TextStyle(
                                      inherit: false,
                                      textBaseline: TextBaseline.alphabetic,
                                      fontSize: (_size * scale).clamp(8, 140),
                                      height: _initial.spacing / 10,
                                      color: ink,
                                      fontWeight: _bold
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      fontStyle: _italic
                                          ? FontStyle.italic
                                          : FontStyle.normal,
                                      decoration: _underline
                                          ? TextDecoration.underline
                                          : TextDecoration.none,
                                      decorationColor: ink,
                                    ),
                                    cursorColor: ink,
                                    minLines: 1,
                                    maxLines: null,
                                    maxLength: 1024,
                                    readOnly: _busy,
                                    onChanged: (_) =>
                                        setState(() => _failed = false),
                                    decoration: InputDecoration(
                                      hintText: label('Add text', 'הוספת טקסט'),
                                      hintStyle: TextStyle(
                                        color: ink.withValues(alpha: .62),
                                      ),
                                      counterText: '',
                                      isDense: true,
                                      contentPadding: const EdgeInsets.all(
                                        _inset,
                                      ),
                                      filled: false,
                                      border: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      errorText: _failed
                                          ? label(
                                              'Could not save. Check the length and page bounds.',
                                              'השמירה נכשלה. יש לבדוק את האורך וגבולות הדף.',
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      for (final edge in _TextEdge.values)
                        _handle(edge, scale, const Color(0xff3364c2)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: keyboard,
          child: Material(
            color: colors.surface,
            shape: Border(top: BorderSide(color: colors.outlineVariant)),
            child: IgnorePointer(
              ignoring: _busy,
              child: SizedBox(
                height: 60,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .cancelButtonLabel,
                      icon: const Icon(AppIcons.x),
                      onPressed: widget.close,
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            TextSizeChoice(
                              value: NoteTextSize.nearest(_size.round()),
                              onChanged: (size) => setState(
                                () => _size = size.points.toDouble(),
                              ),
                            ),
                            IconButton(
                              tooltip: label('Text color', 'צבע טקסט'),
                              onPressed: _chooseColor,
                              icon: Container(
                                width: 26,
                                height: 26,
                                decoration: _color == autoInk
                                    ? autoInkDisc
                                    : BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: ink,
                                        border: Border.all(
                                          color: colors.outline,
                                        ),
                                      ),
                              ),
                            ),
                            IconButton(
                              tooltip: label('Bold', 'מודגש'),
                              icon: const Icon(AppIcons.bold),
                              isSelected: _bold,
                              onPressed: () => setState(() => _bold = !_bold),
                            ),
                            IconButton(
                              tooltip: label('Italic', 'נטוי'),
                              icon: const Icon(AppIcons.italic),
                              isSelected: _italic,
                              onPressed: () =>
                                  setState(() => _italic = !_italic),
                            ),
                            IconButton(
                              tooltip: label('Underline', 'קו תחתון'),
                              icon: const Icon(AppIcons.underline),
                              isSelected: _underline,
                              onPressed: () =>
                                  setState(() => _underline = !_underline),
                            ),
                            for (final (i, icon, title) in [
                              (
                                1,
                                AppIcons.textAlignStart,
                                label('Align left', 'יישור לשמאל'),
                              ),
                              (
                                2,
                                AppIcons.textAlignCenter,
                                label('Center', 'מרכוז'),
                              ),
                              (
                                3,
                                AppIcons.textAlignEnd,
                                label('Align right', 'יישור לימין'),
                              ),
                            ])
                              IconButton(
                                tooltip: title,
                                isSelected: _alignment == i,
                                icon: Icon(icon),
                                onPressed: () => setState(
                                  () => _alignment = _alignment == i ? 0 : i,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: FilledButton(
                        onPressed: _busy || _text.text.trim().isEmpty
                            ? null
                            : _save,
                        child: Text(
                          editing
                              ? label('Save', 'שמירה')
                              : label('Insert text', 'הכנסת טקסט'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
