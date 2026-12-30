import 'package:material_ui/material_ui.dart';

ColorScheme studioColors(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color tone(int light, int night) => Color(dark ? night : light);
  return ColorScheme.fromSeed(
    seedColor: const Color(0xffaa361e),
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
  ).copyWith(
    surfaceTint: Colors.transparent,
    primary: tone(0xff030304, 0xffc8c6c8),
    onPrimary: tone(0xffffffff, 0xff303032),
    primaryContainer: tone(0xff1d1d1f, 0xff1d1d1f),
    onPrimaryContainer: tone(0xfff1f0f6, 0xffe3e2e7),
    secondary: tone(0xffaa361e, 0xffffb4a4),
    onSecondary: tone(0xffffffff, 0xff640d00),
    secondaryContainer: tone(0xffffede9, 0xff891e07),
    onSecondaryContainer: tone(0xff640d00, 0xffffdad3),
    tertiary: tone(0xff040302, 0xffcec4c2),
    onTertiary: tone(0xffffffff, 0xff352f2e),
    error: tone(0xffba1a1a, 0xffffb4ab),
    onError: tone(0xffffffff, 0xff690005),
    errorContainer: tone(0xffffdad6, 0xff93000a),
    onErrorContainer: tone(0xff93000a, 0xffffdad6),
    surface: tone(0xfffaf8fe, 0xff121317),
    onSurface: tone(0xff1a1b1f, 0xffe3e2e7),
    onSurfaceVariant: tone(0xff46464a, 0xffc7c6ca),
    inverseSurface: tone(0xff2f3034, 0xffe3e2e7),
    onInverseSurface: tone(0xfff1f0f6, 0xff2f3034),
    surfaceDim: tone(0xffdad9df, 0xff121317),
    surfaceBright: tone(0xfffaf8fe, 0xff38393d),
    surfaceContainerLowest: tone(0xffffffff, 0xff0d0e12),
    surfaceContainerLow: tone(0xfff4f3f8, 0xff1a1b1f),
    surfaceContainer: tone(0xffefedf3, 0xff1e1f24),
    surfaceContainerHigh: tone(0xffe9e7ed, 0xff292a2e),
    surfaceContainerHighest: tone(0xffe3e2e7, 0xff343439),
    outline: tone(0xff77767b, 0xff919095),
    outlineVariant: tone(0xffc7c6ca, 0xff46464a),
    inversePrimary: tone(0xffc8c6c8, 0xff5f5e60),
  );
}

const uiFont = 'Instrument Sans';
const uiFallback = ['Noto Sans Hebrew'];

TextTheme studioTypography() {
  TextStyle heading(double size, double line, double tracking) => TextStyle(
    fontFamily: 'Red Hat Text',
    fontFamilyFallback: uiFallback,
    fontSize: size,
    height: line / size,
    letterSpacing: tracking,
    fontWeight: FontWeight.w600,
  );
  TextStyle text(
    double size,
    double line,
    FontWeight weight, [
    double tracking = 0,
  ]) => TextStyle(
    fontFamily: uiFont,
    fontFamilyFallback: uiFallback,
    fontSize: size,
    height: line / size,
    letterSpacing: tracking,
    fontWeight: weight,
  );
  return TextTheme(
    displayMedium: heading(32, 40, -.5),
    headlineMedium: heading(28, 34, -.35),
    headlineSmall: heading(22, 28, -.2),
    titleLarge: heading(18, 24, -.1),
    titleMedium: text(15, 20, FontWeight.w600),
    titleSmall: text(15, 20, FontWeight.w600),
    bodyLarge: text(15, 22, FontWeight.w400),
    bodyMedium: text(14, 20, FontWeight.w400),
    bodySmall: text(12, 16, FontWeight.w400),
    labelLarge: text(14, 20, FontWeight.w500),
    labelMedium: text(12, 16, FontWeight.w500, .1),
    labelSmall: const TextStyle(
      fontFamily: 'Source Code Pro',
      fontFamilyFallback: uiFallback,
      fontFeatures: [FontFeature.tabularFigures()],
      fontSize: 12,
      height: 16 / 12,
      letterSpacing: .2,
      fontWeight: FontWeight.w500,
    ),
  );
}
