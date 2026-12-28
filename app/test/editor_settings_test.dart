import 'package:flutter_test/flutter_test.dart';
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
      var defaults = defaultEditor;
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
      expect(digits(), template ? 'FFFEFA' : '000000');
      await tester.tap(find.bySemanticsLabel(template ? 'Hue' : 'גוון'));
      await tester.tap(
        find.bySemanticsLabel(
          template ? 'Saturation and brightness' : 'רוויה ובהירות',
        ),
      );
      await tester.pumpAndSettle();
      expect(digits(), isNot(template ? 'FFFEFA' : '000000'));
      await tap(template ? 'Back to colors' : 'חזרה לצבעים');
      expect(defaults, defaultEditor);

      await tap(custom);
      await tester.enterText(field, 'bad');
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.check))
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '#12ab34');
      await tester.pumpAndSettle();
      await tap(template ? 'Use color' : 'אישור צבע');
      expect(template ? defaults.paperRgb : defaults.fontRgb, 0x12ab34);
      expect(
        template ? defaults.fontRgb : defaults.paperRgb,
        template ? 0 : 0xfffefa,
      );
      await tap(custom);
      expect(digits(), '12AB34');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await tap('#ffffff');
      expect(template ? defaults.paperRgb : defaults.fontRgb, 0xffffff);
    });
  }
}
