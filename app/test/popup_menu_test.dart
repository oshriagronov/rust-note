import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/popup_menu.dart';
import 'package:rust_note/app_icons.dart';

void main() {
  testWidgets(
    'choice menu mirrors the selected check and wraps at large text sizes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const name = 'אפשרות ארוכה במיוחד';
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(const ColorScheme.dark()),
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: PopupChoice<int>(
                value: 1,
                options: const {0: 'ללא', 1: name, 2: 'סיומת'},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(PopupChoice<int>));
      await tester.pumpAndSettle();
      final row = find.widgetWithText(PopupMenuItem<int>, name);
      final check = find.descendant(
        of: row,
        matching: find.byIcon(AppIcons.check),
      );
      final label = find.descendant(of: row, matching: find.text(name));
      expect(tester.getCenter(check).dx, lessThan(tester.getCenter(label).dx));
      expect(tester.getSize(row).height, greaterThan(52));
      expect(
        tester.getRect(find.byType(PopupSurface)).right,
        lessThanOrEqualTo(312),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reduced motion opens the whole menu immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: PopupChoice<int>(
              value: 1,
              options: const {1: 'Small', 2: 'Large'},
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Small'));
    await tester.pump();
    final fade = find
        .ancestor(
          of: find.byType(PopupSurface),
          matching: find.byType(FadeTransition),
        )
        .first;
    expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
    await tester.tapAt(const Offset(750, 550));
    await tester.pumpAndSettle();
    expect(find.byType(PopupSurface), findsNothing);
  });
  testWidgets('choice menus show the current value and return the new choice', (
    tester,
  ) async {
    var selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(const ColorScheme.dark()),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => ListTile(
              title: const Text('Size'),
              trailing: PopupChoice<int>(
                value: selected,
                options: const {1: 'Small', 2: 'Large'},
                onChanged: (value) => update(() => selected = value),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Small'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    final panel = find.byType(PopupSurface);
    final openingBounds = tester.getRect(panel);
    final fade = find
        .ancestor(of: panel, matching: find.byType(FadeTransition))
        .first;
    final opacity = tester.widget<FadeTransition>(fade).opacity.value;
    expect(opacity, greaterThan(0));
    expect(opacity, lessThan(1));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel), openingBounds);
    final selectedRow = find.widgetWithText(PopupMenuItem<int>, 'Small');
    expect(
      find.descendant(of: selectedRow, matching: find.byIcon(AppIcons.check)),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(selectedRow).flagsCollection.isSelected,
      isNot(
        tester
            .getSemantics(find.widgetWithText(PopupMenuItem<int>, 'Large'))
            .flagsCollection
            .isSelected,
      ),
    );
    await tester.tap(find.widgetWithText(PopupMenuItem<int>, 'Large'));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(find.text('Large'), findsOneWidget);
    expect(find.text('Small'), findsNothing);
  });
}
