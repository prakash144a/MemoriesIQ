import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// MemoriesIQ theme — Sage & gold keepsake. Material 3, light + dark.
///
/// Typography is **Bricolage Grotesque** throughout, the same face as the
/// marketing site (site/styles.v6.css): body text at its regular weight, and
/// display, headline and large-title styles at the site's heavier weight with
/// its slightly tightened tracking. Gold is wired to `tertiary` so it stays a
/// deliberate accent (milestones, highlights) rather than a second brand colour.
///
/// Neither factory takes arguments: the palette is fixed, and which of the two
/// applies is [MaterialApp.themeMode]'s job — see `themeModeProvider`.
class AppTheme {
  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  /// The site's heading treatment: weight 650 (the nearest static cut is 600)
  /// and tracking tightened by 0.025em, which Flutter takes in logical pixels.
  static TextStyle _heading(TextStyle? base) {
    final size = base?.fontSize ?? 22;
    return GoogleFonts.bricolageGrotesque(
      textStyle: base,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.025 * size,
    );
  }

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;

    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.sage,
      brightness: brightness,
    ).copyWith(
      // fromSeed doesn't recompute the `on*` pairs when their colour is
      // overridden, so they're set by hand. White fails on both sageLight
      // (2.1:1) and gold (3.0:1); ink clears AA on both.
      primary: isDark ? AppColors.sageLight : AppColors.sage,
      onPrimary: isDark ? AppColors.ink : Colors.white,
      primaryContainer:
          isDark ? AppColors.sageSoftDark : AppColors.sageSoftLight,
      onPrimaryContainer: isDark ? AppColors.sageLight : AppColors.sageDeep,
      tertiary: isDark ? AppColors.goldLight : AppColors.gold,
      onTertiary: AppColors.ink,
      surface: isDark ? AppColors.paperDark : AppColors.paperLight,
      onSurface: isDark ? AppColors.inkDark : AppColors.ink,
      surfaceContainerHigh: isDark ? AppColors.surfaceDark : Colors.white,
      outlineVariant: isDark ? AppColors.borderDark : AppColors.borderLight,
    );

    final baseText =
        (isDark ? ThemeData.dark() : ThemeData.light()).textTheme;
    final bodyText = GoogleFonts.bricolageGrotesqueTextTheme(baseText);
    final textTheme = bodyText.copyWith(
      displayLarge: _heading(bodyText.displayLarge),
      displayMedium: _heading(bodyText.displayMedium),
      displaySmall: _heading(bodyText.displaySmall),
      headlineLarge: _heading(bodyText.headlineLarge),
      headlineMedium: _heading(bodyText.headlineMedium),
      headlineSmall: _heading(bodyText.headlineSmall),
      titleLarge: _heading(bodyText.titleLarge),
    );

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: scheme.surface,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        titleTextStyle: _heading(TextStyle(fontSize: 22, color: scheme.onSurface)),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg)),
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
      ),
      chipTheme: ChipThemeData(
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        ),
      ),
    );
  }
}
