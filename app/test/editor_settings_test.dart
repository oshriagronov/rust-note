import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_note/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/features/library/editor_settings.dart';

void main() {
  for (final section in [EditorSection.template, EditorSection.typing]) {
    testWidgets('${section.name} commits only confirmed custom colors', (
      tester,
    ) async {
      final template = section == EditorSection.template;
      final size = template ? const Size(800, 1200) : const Size(1200, 800);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      // Only the other palette has a saved list, as on an upgrade.
      final other = Uint32List.fromList([0xaabbcc]);
      final initial = defaultEditor.copyWith(
        paperRgb: 0xaabbcc,
        fontRgb: 0xaabbcc,
        paperColors: template ? null : other,
        fontColors: template ? other : null,
      );
      var defaults = initial;
      int selected() => template ? defaults.paperRgb : defaults.fontRgb;
      Uint32List presets() =>
          template ? defaults.paperColors : defaults.fontColors;
      final confirm = template ? 'Use color' : 'אישור צבע';
      final delete = template ? 'Delete color' : 'מחיקת צבע';
      await tester.pumpWidget(
        MaterialApp(
          theme: template ? ThemeData.light() : ThemeData.dark(),
          supportedLocales: const [Locale('en'), Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: template ? const Locale('en') : const Locale('he'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, update) => EditorSettings(
                  section: section,
                  defaults: defaults,
                  fingerDrawing: false,
                  onFinger: (_) {},
                  onChanged: (next) => update(() => defaults = next),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String tooltip) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pumpAndSettle();
      }

      final custom = template ? 'Custom color' : 'צבע מותאם אישית';
      await tap(custom);
      final field = find.byType(TextField);
      String digits() => tester.widget<TextField>(field).controller!.text;
      expect(digits(), 'AABBCC');
      await tester.tap(find.bySemanticsLabel(template ? 'Hue' : 'גוון'));
      await tester.tap(
        find.bySemanticsLabel(
          template ? 'Saturation and brightness' : 'רוויה ובהירות',
        ),
      );
      await tester.pumpAndSettle();
      expect(digits(), isNot('AABBCC'));
      await tap(template ? 'Back to colors' : 'חזרה לצבעים');
      expect(defaults, initial);

      await tap(custom);
      await tester.enterText(field, 'bad');
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, AppIcons.check))
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '#12ab34');
      await tester.pumpAndSettle();
      await tap(confirm);
      expect(selected(), 0x12ab34);
      expect(template ? defaults.fontRgb : defaults.paperRgb, 0xaabbcc);
      await tap(custom);
      expect(digits(), '12AB34');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await tap('#ffffff');
      expect(selected(), 0xffffff);
      await tap('#12ab34');
      expect(selected(), 0x12ab34);
      await tap(custom);
      await tester.enterText(field, 'abcdef');
      await tester.pumpAndSettle();
      await tap(confirm);
      await tap('#ffffff');
      expect(presets(), [0xaabbcc, 0x12ab34, 0xabcdef]);
      expect(find.byTooltip('#aabbcc'), findsOneWidget);
      expect(find.byTooltip('#abcdef'), findsOneWidget);
      await tap('#12ab34');
      expect(selected(), 0x12ab34);

      Future<void> hold(String color) async {
        await tester.longPress(find.byTooltip(color));
        await tester.pumpAndSettle();
      }

      await hold('#ffffff');
      expect(find.text(delete), findsNothing);
      await hold('#abcdef');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(presets(), [0xaabbcc, 0x12ab34, 0xabcdef]);

      Future<void> remove(String color) async {
        await hold(color);
        await tester.tap(find.text(delete));
        await tester.pumpAndSettle();
        expect(find.byTooltip(color), findsNothing);
      }

      await remove('#abcdef');
      expect(selected(), 0x12ab34);
      await remove('#12ab34');
      expect(
        selected(),
        template ? defaultEditor.paperRgb : defaultEditor.fontRgb,
      );
      expect(presets(), [0xaabbcc]);
      await remove('#aabbcc');
      expect(presets(), isEmpty);
      expect(find.byTooltip('#ffffff'), findsOneWidget);
      expect(template ? defaults.fontColors : defaults.paperColors, [0xaabbcc]);
      expect(template ? defaults.fontRgb : defaults.paperRgb, 0xaabbcc);
    });
  }
}
