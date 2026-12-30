import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rust_note/app_icons.dart';
import 'package:rust_note/app_palette.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Studio is the default and an explicit monochrome choice survives',
    () async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({});
      expect(await AppPalette.load(), AppPalette.studio);
      await AppPalette.monochrome.save();
      expect(await AppPalette.load(), AppPalette.monochrome);
    },
  );

  test('Studio surfaces and accents follow brightness', () {
    final light = AppPalette.studio.colors(Brightness.light);
    final dark = AppPalette.studio.colors(Brightness.dark);
    expect(light.surface, const Color(0xfffaf8fe));
    expect(light.secondary, const Color(0xffaa361e));
    expect(dark.surface, const Color(0xff121317));
    expect(dark.secondary, const Color(0xffffb4a4));
  });

  test(
    'all palettes use the bundled UI typefaces and Hebrew fallback',
    () async {
      for (final palette in AppPalette.values) {
        final text = palette.theme(Brightness.light).textTheme;
        expect(text.headlineMedium!.fontFamily, 'Red Hat Text');
        expect(text.bodyMedium!.fontFamily, 'Instrument Sans');
        expect(text.labelSmall!.fontFamily, 'Source Code Pro');
        for (final style in [
          text.headlineMedium!,
          text.bodyMedium!,
          text.labelSmall!,
        ]) {
          expect(style.fontFamilyFallback, contains('Noto Sans Hebrew'));
        }
      }
      expect(AppIcons.search.fontFamily, 'Lucide');
      expect(AppIcons.chevronRight.matchTextDirection, isTrue);
      for (final name in [
        'InstrumentSans',
        'RedHatText',
        'SourceCodePro',
        'NotoSansHebrew',
        'Lucide',
      ]) {
        final data = await rootBundle.load('assets/fonts/$name.ttf');
        expect(data.getUint32(0), 0x00010000, reason: name);
      }
    },
  );
}
