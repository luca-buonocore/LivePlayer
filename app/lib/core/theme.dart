import 'package:material_ui/material_ui.dart';

/// LivePlayer brand palette (dark theme).
abstract final class LpColors {
  /// Nero Carbone.
  static const background = Color(0xFF121212);

  /// Antracite Calda.
  static const surface = Color(0xFF1D1D1D);
  static const surfaceHigh = Color(0xFF262626);

  /// Rosso Ossido: used for fills (play button, indicators, selection).
  static const accent = Color(0xFF821D1D);

  /// Lighter tint of the accent for small text/icons on dark backgrounds,
  /// where the pure accent would not be legible.
  static const accentBright = Color(0xFFD0574F);

  /// Bianco Crema.
  static const textPrimary = Color(0xFFF5F5F5);

  /// Grigio Medio.
  static const textSecondary = Color(0xFFAAAAAA);

  /// Grigio Ardesia.
  static const divider = Color(0xFF333333);

  /// Verde Conferma (download completed / available offline).
  static const success = Color(0xFF4CAF50);
}

/// Brand typefaces (bundled in assets/fonts).
abstract final class LpFonts {
  /// Manrope: body text, lists, buttons.
  static const body = 'Manrope';

  /// Syne: titles (screens, albums, songs on the player), the wordmark.
  static const display = 'Syne';

  /// Space Mono: small uppercase labels ("LATO A") and times, like the
  /// label of a record.
  static const label = 'SpaceMono';

  /// Anton: tall, heavy and narrow, like a poster: the backs of the
  /// sleeves (artist, album, the names of the sides).
  static const poster = 'Anton';
}

/// The theme. Everything is square, like a sleeve: only records, what turns
/// (knobs, the play button) and the artists' pictures are round.
ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: LpColors.accent, brightness: Brightness.dark)
      .copyWith(
        primary: LpColors.accent,
        onPrimary: LpColors.textPrimary,
        secondary: LpColors.accentBright,
        onSecondary: LpColors.textPrimary,
        surface: LpColors.surface,
        onSurface: LpColors.textPrimary,
        onSurfaceVariant: LpColors.textSecondary,
        surfaceContainerHighest: LpColors.surfaceHigh,
        outline: LpColors.divider,
        outlineVariant: LpColors.divider,
      );

  final base = ThemeData(brightness: Brightness.dark, fontFamily: LpFonts.body).textTheme;
  TextStyle? display(TextStyle? s) => s?.copyWith(fontFamily: LpFonts.display);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: LpFonts.body,
    textTheme: base.copyWith(
      displayLarge: display(base.displayLarge),
      displayMedium: display(base.displayMedium),
      displaySmall: display(base.displaySmall),
      headlineLarge: display(base.headlineLarge),
      headlineMedium: display(base.headlineMedium),
      headlineSmall: display(base.headlineSmall),
    ),
    scaffoldBackgroundColor: LpColors.background,
    dividerTheme: const DividerThemeData(color: LpColors.divider, space: 1),
    appBarTheme: const AppBarTheme(
      backgroundColor: LpColors.background,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      iconTheme: IconThemeData(color: LpColors.textPrimary),
      actionsIconTheme: IconThemeData(color: LpColors.textPrimary),
      titleTextStyle: TextStyle(
        fontFamily: LpFonts.display,
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: LpColors.textPrimary,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: LpColors.background,
      indicatorColor: LpColors.accent.withValues(alpha: 0.45),
      indicatorShape: const RoundedRectangleBorder(),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? LpColors.textPrimary
              : LpColors.textSecondary,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? LpColors.textPrimary
              : LpColors.textSecondary,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: LpColors.surface,
      selectedColor: LpColors.accent,
      side: const BorderSide(color: LpColors.divider),
      labelStyle: const TextStyle(
        fontFamily: LpFonts.body,
        fontWeight: FontWeight.w600,
        color: LpColors.textPrimary,
      ),
      shape: const RoundedRectangleBorder(),
    ),
    navigationRailTheme: NavigationRailThemeData(
      indicatorColor: LpColors.accent.withValues(alpha: 0.45),
      indicatorShape: const RoundedRectangleBorder(),
      selectedIconTheme: const IconThemeData(color: LpColors.textPrimary),
      unselectedIconTheme: const IconThemeData(color: LpColors.textSecondary),
    ),
    // White icons everywhere; grey is only for what is off or not selected.
    iconTheme: const IconThemeData(color: LpColors.textPrimary),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: LpColors.textPrimary),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: LpColors.surfaceHigh,
      iconColor: LpColors.textPrimary,
      shape: RoundedRectangleBorder(side: BorderSide(color: LpColors.divider)),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: LpColors.surfaceHigh),
      textStyle: TextStyle(fontFamily: LpFonts.body, color: LpColors.textPrimary, fontSize: 12),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: LpColors.textPrimary,
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
    ),
    cardTheme: CardThemeData(color: LpColors.surface, shape: const RoundedRectangleBorder()),
    sliderTheme: SliderThemeData(
      activeTrackColor: LpColors.textPrimary,
      inactiveTrackColor: LpColors.divider,
      thumbColor: LpColors.textPrimary,
      overlayColor: LpColors.accent.withValues(alpha: 0.25),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: LpColors.accent,
        foregroundColor: LpColors.textPrimary,
        // Square, like the rest of the app, with room around the label.
        shape: const RoundedRectangleBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      ),
    ),
    // The pure accent is too dark for text on charcoal: outlined and text
    // buttons use light colors.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: LpColors.textPrimary,
        side: const BorderSide(color: LpColors.divider),
        shape: const RoundedRectangleBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: LpColors.accentBright,
        shape: const RoundedRectangleBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: LpColors.accent,
      foregroundColor: LpColors.textPrimary,
      shape: RoundedRectangleBorder(),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: LpColors.surface,
      showDragHandle: true,
      // Square, like the rest of the app.
      shape: RoundedRectangleBorder(),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: LpColors.surface,
      shape: const RoundedRectangleBorder(),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: LpColors.surface,
      prefixIconColor: LpColors.textPrimary,
      suffixIconColor: LpColors.textPrimary,
      border: OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide.none),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: LpColors.surfaceHigh,
      contentTextStyle: const TextStyle(fontFamily: LpFonts.body, color: LpColors.textPrimary),
      shape: const RoundedRectangleBorder(),
    ),
  );
}
