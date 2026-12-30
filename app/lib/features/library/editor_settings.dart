import 'dart:typed_data';

import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/generated/api.dart';
import '../../popup_menu.dart';
import '../../rendering/paper.dart';
import '../../rendering/ink_path.dart' show autoInk;
import '../custom_color_picker.dart';
import '../editor/scribble_sensitivity.dart';
import '../text_size.dart';

typedef SettingsLabel = String Function(String, String);

enum EditorSection {
  template,
  title,
  typing,
  handwriting,
  gestures;

  String nameFor(SettingsLabel label) => switch (this) {
    template => label('Template', 'תבנית'),
    title => label('Notebook title', 'כותרת המחברת'),
    typing => label('Typing', 'הקלדה'),
    handwriting => label('Handwriting & drawing', 'כתב יד וציור'),
    gestures => label('Gestures', 'מחוות'),
  };
}

String paperName(int index, SettingsLabel label) => [
  label('Plain', 'חלק'),
  label('Ruled', 'שורות'),
  label('Grid', 'משבצות'),
  label('Dots', 'נקודות'),
  label('Dense grid', 'משבצות צפופות'),
][index];

final defaultEditor = EditorDefaults(
  title: 'Notebook',
  datePosition: 2,
  timePosition: 0,
  paper: 0,
  pageSize: 0,
  landscape: false,
  paperRgb: 0xfffefa,
  paperColors: Uint32List(0),
  fontSize: 16,
  fontRgb: autoInk,
  fontColors: Uint32List(0),
  bold: false,
  italic: false,
  underline: false,
  spacing: 10,
  shapeHold: true,
  scribbleToErase: true,
  smartHighlighter: true,
  canvasHaptics: true,
  contentMatchesTheme: false,
  toolbarAtTop: false,
  keepDeviceAwake: false,
  hideStatusBar: false,
  hideNavigationBar: false,

  historyGesture: 0,
  focusTap: true,
  stylusAction: 0,
  tapAnywhere: true,
);

extension EditorChanges on EditorDefaults {
  EditorDefaults copyWith({
    String? title,
    int? datePosition,
    int? timePosition,
    int? paper,
    int? pageSize,
    bool? landscape,
    int? paperRgb,
    Uint32List? paperColors,
    int? fontSize,
    int? fontRgb,
    Uint32List? fontColors,
    bool? bold,
    bool? italic,
    bool? underline,
    int? spacing,
    bool? shapeHold,
    bool? scribbleToErase,
    bool? straightLines,
    bool? squareRoots,
    bool? smartHighlighter,
    bool? canvasHaptics,
    bool? contentMatchesTheme,
    bool? toolbarAtTop,
    bool? keepDeviceAwake,
    bool? hideStatusBar,
    bool? hideNavigationBar,

    int? historyGesture,
    bool? focusTap,
    int? stylusAction,
    bool? tapAnywhere,
  }) => EditorDefaults(
    title: title ?? this.title,
    datePosition: datePosition ?? this.datePosition,
    timePosition: timePosition ?? this.timePosition,
    paper: paper ?? this.paper,
    pageSize: pageSize ?? this.pageSize,
    landscape: landscape ?? this.landscape,
    paperRgb: paperRgb ?? this.paperRgb,
    paperColors: paperColors ?? this.paperColors,
    fontSize: fontSize ?? this.fontSize,
    fontRgb: fontRgb ?? this.fontRgb,
    fontColors: fontColors ?? this.fontColors,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    spacing: spacing ?? this.spacing,
    shapeHold: shapeHold ?? this.shapeHold,
    scribbleToErase: scribbleToErase ?? this.scribbleToErase,
    straightLines: straightLines ?? this.straightLines,
    squareRoots: squareRoots ?? this.squareRoots,
    smartHighlighter: smartHighlighter ?? this.smartHighlighter,
    canvasHaptics: canvasHaptics ?? this.canvasHaptics,
    contentMatchesTheme: contentMatchesTheme ?? this.contentMatchesTheme,
    toolbarAtTop: toolbarAtTop ?? this.toolbarAtTop,
    keepDeviceAwake: keepDeviceAwake ?? this.keepDeviceAwake,
    hideStatusBar: hideStatusBar ?? this.hideStatusBar,
    hideNavigationBar: hideNavigationBar ?? this.hideNavigationBar,

    historyGesture: historyGesture ?? this.historyGesture,
    focusTap: focusTap ?? this.focusTap,
    stylusAction: stylusAction ?? this.stylusAction,
    tapAnywhere: tapAnywhere ?? this.tapAnywhere,
  );
  String noteTitle(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    final now = DateTime.now();
    final date = local.formatMediumDate(now);
    final time = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(now),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return [
      if (datePosition == 1) date,
      if (timePosition == 1) time,
      if (title.trim().isNotEmpty) title.trim(),
      if (datePosition == 2) date,
      if (timePosition == 2) time,
    ].join(' ');
  }
}

class EditorSettings extends StatelessWidget {
  const EditorSettings({
    super.key,
    required this.section,
    required this.defaults,
    required this.fingerDrawing,
    required this.onChanged,
    required this.onFinger,
  });
  final EditorSection section;
  final EditorDefaults defaults;
  final bool fingerDrawing;
  final ValueChanged<EditorDefaults> onChanged;
  final ValueChanged<bool> onFinger;

  @override
  Widget build(BuildContext context) {
    String l(String en, String he) =>
        Localizations.localeOf(context).languageCode == 'he' ? he : en;
    final d = defaults;
    final theme = Theme.of(context);
    Widget group(String name, List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
          child: Text(
            name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final (i, item) in children.indexed) ...[
          if (i != 0) const Divider(height: 1),
          item,
        ],
        const SizedBox(height: 26),
      ],
    );
    Widget choice(
      String name,
      bool selected,
      VoidCallback pick, [
      String? detail,
    ]) => Semantics(
      selected: selected,
      child: ListTile(
        title: Text(name),
        subtitle: detail == null ? null : Text(detail),
        trailing: selected ? const Icon(AppIcons.check) : null,
        onTap: pick,
      ),
    );
    Widget picker(
      String name,
      int selected,
      List<String> labels,
      ValueChanged<int> changed,
    ) => ListTile(
      title: Text(name),
      trailing: PopupChoice<int>(
        value: selected,
        options: labels.asMap(),
        onChanged: changed,
      ),
    );
    Widget toggle(
      String name,
      bool selected,
      ValueChanged<bool> changed, [
      String? detail,
    ]) => SwitchListTile(
      title: Text(name),
      subtitle: detail == null ? null : Text(detail),
      value: selected,
      onChanged: changed,
    );
    Widget palette({
      required int selected,
      required List<int> presets,
      required Uint32List saved,
      required int fallback,
      required void Function(int, Uint32List) save,
    }) {
      // Older workspaces stored only the selected custom color.
      final custom = {...saved, selected}..removeAll(presets);
      void pick(int rgb) {
        if (!presets.contains(rgb)) custom.add(rgb);
        save(rgb, Uint32List.fromList(custom.toList()));
      }

      void remove(int rgb) {
        custom.remove(rgb);
        save(
          selected == rgb ? fallback : selected,
          Uint32List.fromList(custom.toList()),
        );
      }

      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final rgb in [...presets, ...custom])
            Builder(
              builder: (anchor) => IconButton(
                tooltip: rgb == autoInk
                    ? l('Auto Ink', 'דיו אוטומטי')
                    : '#${rgb.toRadixString(16).padLeft(6, '0')}',
                isSelected: rgb == selected,
                onPressed: () => pick(rgb),
                onLongPress: custom.contains(rgb)
                    ? () => showDeleteColorMenu(
                        anchor,
                        l,
                        () => remove(rgb),
                        library: true,
                      )
                    : null,
                icon: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.surface,
                    border: Border.all(
                      color: rgb == selected
                          ? theme.colorScheme.primary
                          : theme.dividerColor,
                      width: rgb == selected ? 2 : 1,
                    ),
                  ),
                  padding: const EdgeInsets.all(2),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: rgb == autoInk ? null : Color(0xff000000 | rgb),
                      gradient: rgb == autoInk ? autoInkDisc.gradient : null,
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: l('Custom color', 'צבע מותאם אישית'),
            icon: const Icon(AppIcons.circlePlus),
            onPressed: () async {
              final rgb = await showAppDialog<int>(
                context: context,
                builder: (context) => Dialog(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: CustomColorPicker(
                      initial: selected == autoInk ? 0 : selected,
                      label: l,
                      onBack: () => Navigator.pop(context),
                    ),
                  ),
                ),
              );
              if (rgb != null && context.mounted) pick(rgb);
            },
          ),
        ],
      );
    }

    final positions = [
      l('None', 'ללא'),
      l('Prefix', 'תחילית'),
      l('Suffix', 'סיומת'),
    ];
    const spacings = [10, 12, 15, 20];
    Widget style(
      String name,
      IconData icon,
      bool active,
      EditorDefaults next,
    ) => IconButton(
      tooltip: name,
      isSelected: active,
      style: active
          ? IconButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
            )
          : null,
      onPressed: () => onChanged(next),
      icon: Icon(icon),
    );
    switch (section) {
      case EditorSection.title:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TitleField(
              title: d.title,
              label: l('Default notebook title', 'כותרת ברירת המחדל למחברת'),
              onChanged: (text) => onChanged(d.copyWith(title: text)),
            ),
            const SizedBox(height: 16),
            picker(
              l('Include date', 'הוספת תאריך'),
              d.datePosition,
              positions,
              (v) => onChanged(d.copyWith(datePosition: v)),
            ),
            const Divider(height: 1),
            picker(
              l('Include time', 'הוספת שעה'),
              d.timePosition,
              positions,
              (v) => onChanged(d.copyWith(timePosition: v)),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                "${l('Example', 'דוגמה')} · ${d.noteTitle(context)}",
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        );
      case EditorSection.template:
        Widget field(
          String name,
          int index,
          List<String> options,
          ValueChanged<int> pick,
        ) => SizedBox(
          width: 177,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: name,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            child: PopupChoice<int>(
              expanded: true,
              value: index,
              options: options.asMap(),
              onChanged: pick,
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 14,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                field(l('Size', 'גודל'), d.pageSize, [
                  l('Standard', 'רגיל'),
                  'Letter',
                  'A4',
                ], (v) => onChanged(d.copyWith(pageSize: v))),
                field(l('Orientation', 'כיוון'), d.landscape ? 1 : 0, [
                  l('Portrait', 'לאורך'),
                  l('Landscape', 'לרוחב'),
                ], (v) => onChanged(d.copyWith(landscape: v == 1))),
                palette(
                  selected: d.paperRgb,
                  presets: const [
                    0xffffff,
                    0xfffefa,
                    0xfff7c9,
                    0x282828,
                    0xe0e9ed,
                    0xe7dfb8,
                  ],
                  saved: d.paperColors,
                  fallback: defaultEditor.paperRgb,
                  save: (rgb, colors) =>
                      onChanged(d.copyWith(paperRgb: rgb, paperColors: colors)),
                ),
              ],
            ),
            const SizedBox(height: 30),
            Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                for (final paper in PagePaper.values)
                  Semantics(
                    selected: paper.index == d.paper,
                    button: true,
                    child: Material(
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          width: 2,
                          color: paper.index == d.paper
                              ? theme.colorScheme.primary
                              : theme.dividerColor,
                        ),
                      ),
                      child: InkWell(
                        onTap: () => onChanged(d.copyWith(paper: paper.index)),
                        child: SizedBox(
                          width: 155,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AspectRatio(
                                aspectRatio: d.landscape ? 1.32 : .76,
                                child: CustomPaint(
                                  painter: _Sample(paper, d.paperRgb),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Text(paperName(paper.index, l)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      case EditorSection.typing:
        return Column(
          children: [
            group(l('Default font style', 'סגנון גופן ברירת מחדל'), [
              ListTile(
                title: Text(l('Font', 'גופן')),
                trailing: const Text('DejaVu Sans'),
              ),
              ListTile(
                title: Text(l('Size', 'גודל')),
                trailing: TextSizeChoice(
                  value: NoteTextSize.nearest(d.fontSize),
                  onChanged: (size) =>
                      onChanged(d.copyWith(fontSize: size.points)),
                ),
              ),
              ListTile(
                title: Text(l('Style', 'סגנון')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    style(
                      l('Bold', 'מודגש'),
                      AppIcons.bold,
                      d.bold,
                      d.copyWith(bold: !d.bold),
                    ),
                    style(
                      l('Italic', 'נטוי'),
                      AppIcons.italic,
                      d.italic,
                      d.copyWith(italic: !d.italic),
                    ),
                    style(
                      l('Underline', 'קו תחתון'),
                      AppIcons.underline,
                      d.underline,
                      d.copyWith(underline: !d.underline),
                    ),
                  ],
                ),
              ),
              picker(
                l('Line spacing', 'מרווח בין שורות'),
                spacings.indexOf(d.spacing),
                [for (final v in spacings) (v / 10).toStringAsFixed(1)],
                (v) => onChanged(d.copyWith(spacing: spacings[v])),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: Row(
                  children: [
                    Text(l('Color', 'צבע')),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: palette(
                          selected: d.fontRgb,
                          presets: const [
                            autoInk,
                            0,
                            0x205fb8,
                            0xba3042,
                            0x1d7856,
                            0xffffff,
                          ],
                          saved: d.fontColors,
                          fallback: defaultEditor.fontRgb,
                          save: (rgb, colors) => onChanged(
                            d.copyWith(fontRgb: rgb, fontColors: colors),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ]),
            group(l('More options', 'אפשרויות נוספות'), [
              toggle(
                l('Tap anywhere', 'הקשה בכל מקום'),
                d.tapAnywhere,
                (v) => onChanged(d.copyWith(tapAnywhere: v)),
                l(
                  'Place text where you tap with the text tool. Turn off to align it to the page margin.',
                  'מיקום הטקסט בנקודת ההקשה עם כלי הטקסט. כשהאפשרות כבויה הטקסט יתחיל בשולי הדף.',
                ),
              ),
            ]),
          ],
        );
      case EditorSection.handwriting:
        return Column(
          children: [
            toggle(
              l('Straight lines', 'קווים ישרים'),
              d.straightLines ?? d.shapeHold,
              (v) => onChanged(d.copyWith(straightLines: v)),
              l(
                'Hold at the end of a stroke to straighten it.',
                'החזיקו בסוף משיכת הקו כדי ליישר אותו.',
              ),
            ),
            const Divider(height: 1),
            toggle(
              l('Shape detection', 'זיהוי צורות'),
              d.shapeHold,
              (v) => onChanged(
                d.copyWith(
                  shapeHold: v,
                  straightLines: d.straightLines ?? d.shapeHold,
                  squareRoots: d.squareRoots ?? d.shapeHold,
                ),
              ),
              l(
                'Hold after drawing a shape to refine its outline.',
                'החזיקו בסוף ציור צורה כדי לדייק את קווי המתאר שלה.',
              ),
            ),
            const Divider(height: 1),
            toggle(
              l('Square root detection', 'זיהוי שורש ריבועי'),
              d.squareRoots ?? d.shapeHold,
              (v) => onChanged(d.copyWith(squareRoots: v)),
              l(
                'Draw a square root in one stroke and hold to straighten it.',
                'ציירו סימן שורש בתנועה אחת והחזיקו בסוף כדי ליישר אותו.',
              ),
            ),
            const Divider(height: 1),
            toggle(
              l('Scribble to erase', 'מחיקה בקשקוש'),
              d.scribbleToErase,
              (v) => onChanged(d.copyWith(scribbleToErase: v)),
              l(
                'Scribble briefly over handwriting with the pen, fountain pen or pencil. Lift to erase.',
                'קשקשו מעט על כתב היד בעט, בעט נובע או בעיפרון. הרימו את העט למחיקה.',
              ),
            ),
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              alignment: Alignment.topCenter,
              child: d.scribbleToErase
                  ? const _SensitivitySlider()
                  : const SizedBox.shrink(),
            ),
            const Divider(height: 1),
            toggle(
              l('Smart highlighter', 'מדגיש חכם'),
              d.smartHighlighter,
              (v) => onChanged(d.copyWith(smartHighlighter: v)),
              l(
                'Hold the highlighter over a text line on an imported page to snap to it.',
                'החזיקו את המדגיש מעל שורת טקסט בדף מיובא כדי להיצמד אליה.',
              ),
            ),
            const Divider(height: 1),
            toggle(
              l('Canvas haptics', 'רטט באזור הכתיבה'),
              d.canvasHaptics,
              (v) => onChanged(d.copyWith(canvasHaptics: v)),
              l(
                'Feel feedback when a line, shape, or highlight snaps into place, or when zoom reaches 100%.',
                'משוב בעת יישור קו או צורה, הצמדת הדגשה או הגעה לתצוגה של 100%.',
              ),
            ),
          ],
        );
      case EditorSection.gestures:
        final actions = [
          l('Switch to eraser', 'מעבר למחק'),
          l('Switch to previous tool', 'מעבר לכלי הקודם'),
          l('Undo', 'ביטול פעולה'),
          l('Show tool options', 'הצגת אפשרויות הכלי'),
          l('None', 'ללא'),
        ];
        return Column(
          children: [
            group(l('Undo/redo', 'ביטול וביצוע חוזר'), [
              for (final (i, item) in [
                (
                  l('2 finger tap', 'הקשה בשתי אצבעות'),
                  l(
                    'Tap with two fingers to undo, three to redo.',
                    'שתי אצבעות לביטול, שלוש לביצוע חוזר.',
                  ),
                ),
                (
                  l('2 finger double tap', 'הקשה כפולה בשתי אצבעות'),
                  l(
                    'Double-tap with two fingers to undo, three to redo.',
                    'הקשה כפולה בשתי אצבעות לביטול, בשלוש לביצוע חוזר.',
                  ),
                ),
                (
                  l('3 finger swipe', 'החלקה בשלוש אצבעות'),
                  l(
                    'Swipe left to undo or right to redo. Some devices reserve this gesture for screenshots.',
                    'החלקה שמאלה לביטול וימינה לביצוע חוזר. במכשירים מסוימים המחווה משמשת לצילום מסך.',
                  ),
                ),
                (
                  l('None', 'ללא'),
                  l(
                    'Use the undo and redo buttons.',
                    'שימוש בכפתורי ביטול וביצוע חוזר.',
                  ),
                ),
              ].indexed)
                choice(
                  item.$1,
                  d.historyGesture == i,
                  () => onChanged(d.copyWith(historyGesture: i)),
                  item.$2,
                ),
            ]),
            group(
              l('Enter and exit focus mode', 'כניסה למצב ריכוז ויציאה ממנו'),
              [
                choice(
                  l('4 finger tap', 'הקשה בארבע אצבעות'),
                  d.focusTap,
                  () => onChanged(d.copyWith(focusTap: true)),
                ),
                choice(
                  l('None', 'ללא'),
                  !d.focusTap,
                  () => onChanged(d.copyWith(focusTap: false)),
                ),
              ],
            ),
            group(l('Stylus side button', 'כפתור צד בעט'), [
              for (final (i, text) in actions.indexed)
                choice(
                  text,
                  d.stylusAction == i,
                  () => onChanged(d.copyWith(stylusAction: i)),
                ),
            ]),
            group(l('Stylus', 'עט'), [
              toggle(
                l('Draw with fingers', 'ציור באצבעות'),
                fingerDrawing,
                onFinger,
              ),
            ]),
          ],
        );
    }
  }
}

class _SensitivitySlider extends StatefulWidget {
  const _SensitivitySlider();

  @override
  State<_SensitivitySlider> createState() => _SensitivitySliderState();
}

class _SensitivitySliderState extends State<_SensitivitySlider> {
  ScribbleSensitivity? _level;

  @override
  void initState() {
    super.initState();
    ScribbleSensitivity.load().then((level) {
      if (mounted) setState(() => _level = level);
    });
  }

  Future<void> _change(double value) async {
    final level = ScribbleSensitivity.values[value.round()];
    if (level == _level) return;
    setState(() => _level = level);
    try {
      await level.save();
    } catch (_) {
      final saved = await ScribbleSensitivity.load();
      if (!mounted || _level != level) return;
      setState(() => _level = saved);
      final he = Localizations.localeOf(context).languageCode == 'he';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            he ? 'שמירת הרגישות נכשלה' : 'Could not save sensitivity',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final he = Localizations.localeOf(context).languageCode == 'he';
    final labels = he
        ? ['נמוכה', 'בינונית', 'גבוהה']
        : ['Low', 'Medium', 'High'];
    final title = he ? 'רגישות' : 'Sensitivity';
    final index = (_level ?? ScribbleSensitivity.medium).index;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          Semantics(
            label: title,
            child: Slider(
              value: index.toDouble(),
              max: 2,
              divisions: 2,
              label: labels[index],
              semanticFormatterCallback: (v) => labels[v.round()],
              onChanged: _level == null ? null : _change,
            ),
          ),
          Row(
            children: [
              for (final (i, label) in labels.indexed)
                Expanded(
                  child: Text(
                    label,
                    textAlign: [
                      TextAlign.start,
                      TextAlign.center,
                      TextAlign.end,
                    ][i],
                    style: i == index
                        ? TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TitleField extends StatefulWidget {
  const _TitleField({
    required this.title,
    required this.label,
    required this.onChanged,
  });
  final String title, label;
  final ValueChanged<String> onChanged;
  @override
  State<_TitleField> createState() => _TitleFieldState();
}

class _TitleFieldState extends State<_TitleField> {
  late final _controller = TextEditingController(text: widget.title);
  @override
  void didUpdateWidget(_TitleField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.title) _controller.text = widget.title;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    maxLength: 160,
    onChanged: widget.onChanged,
    decoration: InputDecoration(
      counterText: '',
      labelText: widget.label,
      border: const OutlineInputBorder(),
      suffixIcon: IconButton(
        icon: const Icon(AppIcons.circleX),
        onPressed: () {
          _controller.clear();
          widget.onChanged('');
        },
      ),
    ),
  );
}

class _Sample extends CustomPainter {
  const _Sample(this.paper, this.rgb);
  final PagePaper paper;
  final int rgb;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(.55);
    paintPaper(canvas, Offset.zero & (size / .55), paper, rgb: rgb);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Sample oldDelegate) =>
      oldDelegate.paper != paper || oldDelegate.rgb != rgb;
}
