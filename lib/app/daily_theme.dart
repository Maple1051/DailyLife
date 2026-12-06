import 'package:flutter/material.dart';

abstract final class DailyPalette {
  static const background = Color(0xfff7f8f4);
  static const accent = Color(0xff6e9478);
  static const highlight = Color(0xffe5ede1);
  static const card = Color(0xffffffff);
  static const text = Color(0xff252a25);
  static const muted = Color(0xff788078);
  static const amount = Color(0xff315b43);
  static const line = Color(0xffe1e7de);

  static ThemeData theme(Brightness brightness) {
    final light = brightness == Brightness.light;
    final colors =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          surface: light ? background : const Color(0xff20251f),
          surfaceContainer: light ? card : const Color(0xff2b322a),
          surfaceContainerLow: light ? card : const Color(0xff2b322a),
          primaryContainer: light ? highlight : const Color(0xff303f33),
          secondaryContainer: light ? highlight : const Color(0xff354639),
          onPrimaryContainer: light ? amount : const Color(0xffd1e6d3),
          onSecondaryContainer: light ? amount : const Color(0xffd1e6d3),
          onSurface: light ? text : const Color(0xffedf1e8),
          // Keep small text and controls legible on the pale surfaces.
          onSurfaceVariant: light
              ? Color.lerp(muted, text, .25)
              : const Color(0xffbac5b8),
          primary: light ? amount : const Color(0xffb3d1b7),
          outlineVariant: light ? line : const Color(0xff485246),
        );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      dividerColor: colors.outlineVariant,
      checkboxTheme: const CheckboxThemeData(shape: CircleBorder()),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: light ? accent : colors.primary,
        linearTrackColor: colors.outlineVariant,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.surface,
        indicatorColor: colors.secondaryContainer,
        elevation: 0,
      ),
    );
  }
}
