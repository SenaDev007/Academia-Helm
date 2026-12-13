import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'helm_palette.dart';
import '../desktop/desktop_platform.dart';

/// Rayons officiels de l'app (tokens uniques — cf. HelmRadius).
const double kHelmCardRadius = HelmRadius.card;
const double kHelmFieldRadius = HelmRadius.field;
const double kHelmDialogRadius = HelmRadius.dialog;

/// Génère une nuance claire/foncée d'une couleur en manipulant la
/// luminosité HSL (pour construire un MaterialColor à partir de la
/// couleur du tenant).
Color _shade(Color color, double lightness) {
  final HSLColor hsl = HSLColor.fromColor(color);
  return hsl.withLightness(lightness.clamp(0.0, 1.0)).toColor();
}

MaterialColor buildSwatch(Color color) {
  final int base = color.value & 0xFFFFFF;
  return MaterialColor(base, <int, Color>{
    50: _shade(color, 0.93),
    100: _shade(color, 0.86),
    200: _shade(color, 0.76),
    300: _shade(color, 0.64),
    400: _shade(color, 0.54),
    500: color,
    600: _shade(color, 0.42),
    700: _shade(color, 0.34),
    800: _shade(color, 0.27),
    900: _shade(color, 0.20),
  });
}

/// Thème principal de l'application — Material 3, typographie Inter
/// (identique au web), fond cloud #F7F9FC.
///
/// [primary] permet d'adapter la couleur de marque au tenant (école)
/// connecté — même mécanique que `useSchoolBranding` côté web.
ThemeData buildHelmTheme({Color? primary, Color? accent}) {
  final Color primaryColor = primary ?? HelmPalette.navy800;
  final Color accentColor = accent ?? HelmPalette.gold500;
  final bool lightPrimary = primaryColor.computeLuminance() > 0.55;

  final ColorScheme scheme = ColorScheme.light(
    primary: primaryColor,
    onPrimary: lightPrimary ? HelmPalette.navy900 : Colors.white,
    secondary: accentColor,
    onSecondary: HelmPalette.navy900,
    error: HelmPalette.crimson600,
    outline: HelmPalette.borderLight,
    surface: Colors.white,
    onSurface: HelmPalette.graphite900,
  );

  final ThemeData base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: HelmPalette.cloud,
    fontFamily: 'Inter',
  );

  return base.copyWith(
    textTheme: GoogleFonts.interTextTheme(base.textTheme),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      iconTheme: const IconThemeData(color: HelmPalette.navy900),
      titleTextStyle: GoogleFonts.inter(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: HelmPalette.navy900,
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: HelmPalette.gold500,
      linearTrackColor: HelmPalette.mist,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: HelmPalette.graphite900,
      contentTextStyle: GoogleFonts.inter(fontSize: 13.5, color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: const DividerThemeData(
      color: HelmPalette.borderLight,
      thickness: 1,
      space: 1,
    ),
    // ⭐ 2026-12-13 — Desktop (version Windows) : scrollbar toujours visible
    //    et à l'épaisseur souris — sur mobile elle reste contextuelle (thumb
    //    fin, disparition automatique, inchangé).
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: WidgetStateProperty.all(isDesktopPlatform),
      thickness: WidgetStateProperty.resolveWith<double>(
        (Set<WidgetState> states) =>
            states.contains(WidgetState.hovered) ? 9.0 : 6.5,
      ),
      radius: const Radius.circular(8),
      trackVisibility: const WidgetStatePropertyAll<bool>(false),
      thumbColor: WidgetStateProperty.all(
        HelmPalette.graphite500.withValues(alpha: 0.45),
      ),
    ),
    // ── Formes officielles (border radius unifiés, cf. HelmRadius) ──
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kHelmCardRadius),
        side: const BorderSide(color: HelmPalette.borderLight),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kHelmFieldRadius),
        borderSide: const BorderSide(color: HelmPalette.borderInput),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kHelmFieldRadius),
        borderSide: const BorderSide(color: HelmPalette.borderInput),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kHelmFieldRadius),
        borderSide: const BorderSide(color: HelmPalette.navy700, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kHelmFieldRadius),
        borderSide: const BorderSide(color: HelmPalette.crimson500),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kHelmFieldRadius),
        borderSide: const BorderSide(color: HelmPalette.crimson500, width: 1.4),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kHelmDialogRadius),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: HelmPalette.borderInput,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: HelmPalette.mist,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HelmRadius.pill),
      ),
      labelStyle: GoogleFonts.inter(fontSize: 12, color: HelmPalette.graphite700),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HelmRadius.button),
        ),
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HelmRadius.button),
        ),
        side: const BorderSide(color: HelmPalette.borderInput),
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
    ),
  );
}
