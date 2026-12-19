// Liquid Glass theme for 9Gaze.
//
// OLED black is the canvas. Midnight-navy glass holds chrome.
// Cobalt #003BFF is reserved for primary actions, active
// toggles, and selection. The gaze photos themselves stay
// untinted: no blur and no color overlay on the grid.

import 'package:flutter/material.dart';

const kAccentBlue = Color(0xFF003BFF);
const kAccentSoft = Color(0xFFBBC3FF);
const kWhite = Color(0xFFFFFFFF);
const kBlack = Color(0xFF000000);
const kOnSurfaceVariant = Color(0xFFA9B2CC);

/// Solid midnight navy. Use for scrims that must not be glass.
const kDarkBlue = Color(0xFF070F26);

const kSurfaceLow = Color(0xFF050A1A);
const kSurfaceHigh = Color(0xFF0E1838);
const kSurfaceHighest = Color(0xFF16224A);
const kError = Color(0xFFFFB4AB);
const kErrorContainer = Color(0xFF93000A);

/// Solid midnight navy for cards. Overlays stay opaque so type
/// remains readable on top of photos.
const kGlassCard = Color(0xFF070F26);

/// Solid surface for sheets, dialogs, and the onboarding card.
const kGlassSheet = Color(0xFF0E1838);

/// 1px specular rim, on-surface at 15%.
const kRim = Color(0x26FFFFFF);

/// Inner highlight on a filled cobalt button.
///
/// Saturated on purpose: a pale stroke centered on the pill
/// sits half on black and reads as a white halo.
const kButtonRim = Color(0xFF3A6BFF);

const kMotionState = Duration(milliseconds: 120);
const kMotionEnter = Duration(milliseconds: 260);
const kMotionExit = Duration(milliseconds: 160);
const kCurveState = Curves.easeOut;
const kCurveEnter = Cubic(0.2, 0.0, 0.0, 1.0);
const kCurveExit = Cubic(0.3, 0.0, 1.0, 1.0);

const kRadiusSm = 6.0;
const kRadiusMd = 12.0;
const kRadiusLg = 16.0;
const kRadiusXl = 24.0;

/// Bricolage Grotesque text styles.
class AppText {
  AppText._();

  static const family = 'Bricolage Grotesque';

  static TextStyle style({
    Color? color,
    double? fontSize,
    FontWeight? fontWeight,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: family,
      color: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// Timestamps use the same face, with tabular figures.
  static TextStyle mono({
    Color? color,
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
  }) {
    return style(
      color: color ?? kOnSurfaceVariant,
      fontSize: fontSize,
      fontWeight: fontWeight,
    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  }
}

/// Shared glass fills, rims, and the app [ThemeData].
class AppTheme {
  AppTheme._();

  static BoxDecoration card({double radius = kRadiusXl}) {
    return BoxDecoration(
      color: kGlassCard,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: kRim),
    );
  }

  static BoxDecoration pill() {
    return BoxDecoration(
      color: kGlassCard,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: kRim),
    );
  }

  /// Drawn inside the fill so the highlight stays on the cobalt.
  static const buttonSide = BorderSide(
    color: kButtonRim,
    width: 2,
    strokeAlign: BorderSide.strokeAlignInside,
  );

  /// Height of the Edit and Save chips in the title bar.
  static const headerChipHeight = 36.0;

  /// Grey fill for a Save chip that is not ready yet.
  static const _pendingFill = Color(0xFF3A3D46);

  /// Circle outline for icon buttons in the headers.
  ///
  /// [size] defaults to the home mark. Back and close pass
  /// [headerChipHeight] so they line up with Edit and Save.
  static ButtonStyle circleIcon({double size = 48}) {
    final dimension = Size(size, size);
    return IconButton.styleFrom(
      foregroundColor: kWhite,
      fixedSize: dimension,
      minimumSize: dimension,
      maximumSize: dimension,
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      side: const BorderSide(color: kRim),
      shape: const CircleBorder(),
    );
  }

  /// Header action chip.
  ///
  /// Idle actions use the same rim as the back and close icons.
  /// A save that is still pending uses a grey fill. A save that
  /// can commit uses the cobalt fill and the shared blue rim.
  static ButtonStyle headerChip({bool saveable = false, bool pending = false}) {
    final background = saveable
        ? kAccentBlue
        : pending
        ? _pendingFill
        : Colors.transparent;
    final side = saveable ? buttonSide : const BorderSide(color: kRim);
    return TextButton.styleFrom(
      backgroundColor: background,
      foregroundColor: kWhite,
      disabledBackgroundColor: background,
      disabledForegroundColor: kWhite,
      side: side,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      minimumSize: const Size(0, headerChipHeight),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: AppText.style(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1,
      ),
    );
  }

  /// Filled pill used by New Gaze and the other primary actions.
  static ButtonStyle primaryPill({Color? backgroundColor}) {
    final background = backgroundColor ?? kAccentBlue;
    return ElevatedButton.styleFrom(
      backgroundColor: background,
      foregroundColor: kWhite,
      disabledBackgroundColor: background,
      disabledForegroundColor: kWhite,
      elevation: 0,
      side: buttonSide,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 20),
    );
  }

  static RoundedRectangleBorder dialogShape() {
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(kRadiusXl),
      side: const BorderSide(color: kRim),
    );
  }

  static const sheetMotion = AnimationStyle(
    duration: kMotionEnter,
    reverseDuration: kMotionExit,
    curve: kCurveEnter,
    reverseCurve: kCurveExit,
  );

  static ThemeData get darkTheme {
    const bricolage = TextStyle(
      fontFamily: AppText.family,
      color: kWhite,
      fontWeight: FontWeight.w500,
    );
    final textTheme = TextTheme(
      displayLarge: bricolage.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 34 / 28,
        letterSpacing: -0.5,
      ),
      headlineLarge: bricolage.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 30 / 24,
        letterSpacing: -0.35,
      ),
      headlineMedium: bricolage.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 26 / 20,
        letterSpacing: -0.25,
      ),
      titleMedium: bricolage.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 22 / 16,
        letterSpacing: -0.1,
      ),
      bodyMedium: bricolage.copyWith(fontSize: 14, height: 20 / 14),
      bodySmall: bricolage.copyWith(
        fontSize: 12,
        height: 16 / 12,
        letterSpacing: 0.1,
      ),
      labelLarge: bricolage.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 20 / 14,
        letterSpacing: 0.1,
      ),
      labelSmall: bricolage.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        height: 14 / 11,
        letterSpacing: 0.25,
      ),
    );

    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: kAccentSoft,
      onPrimary: Color(0xFF001E92),
      primaryContainer: kAccentBlue,
      onPrimaryContainer: kWhite,
      secondary: kAccentSoft,
      onSecondary: Color(0xFF13257F),
      secondaryContainer: Color(0xFF314099),
      onSecondaryContainer: Color(0xFFA8B4FF),
      tertiary: Color(0xFFFFB4A5),
      onTertiary: Color(0xFF650B00),
      tertiaryContainer: Color(0xFFB21C01),
      onTertiaryContainer: Color(0xFFFFC5B9),
      error: kError,
      onError: Color(0xFF690005),
      errorContainer: kErrorContainer,
      onErrorContainer: Color(0xFFFFDAD6),
      surface: kBlack,
      onSurface: kWhite,
      onSurfaceVariant: kOnSurfaceVariant,
      outline: Color(0xFF8E8FA3),
      outlineVariant: Color(0xFF444657),
      shadow: kBlack,
      scrim: kBlack,
      inverseSurface: Color(0xFFE2E1F0),
      onInverseSurface: Color(0xFF2E303B),
      inversePrimary: Color(0xFF1542FF),
      surfaceDim: kBlack,
      surfaceBright: Color(0xFF1E2A52),
      surfaceContainerLowest: kBlack,
      surfaceContainerLow: kSurfaceLow,
      surfaceContainer: kDarkBlue,
      surfaceContainerHigh: kSurfaceHigh,
      surfaceContainerHighest: kSurfaceHighest,
    );

    final label = textTheme.labelLarge;

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: kBlack,
      canvasColor: kBlack,
      colorScheme: scheme,
      fontFamily: AppText.family,
      textTheme: textTheme,
      splashFactory: InkRipple.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: kBlack,
        foregroundColor: kWhite,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.headlineMedium,
      ),
      cardTheme: CardThemeData(
        color: kGlassCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusXl),
          side: const BorderSide(color: kRim),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: kGlassSheet,
        elevation: 0,
        shape: dialogShape(),
        titleTextStyle: textTheme.headlineMedium,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: kOnSurfaceVariant,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        elevation: 0,
        modalBarrierColor: Color(0x99000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusXl)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: kGlassSheet,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusMd),
          side: const BorderSide(color: kRim),
        ),
        contentTextStyle: textTheme.bodyMedium,
      ),
      dividerTheme: const DividerThemeData(color: kRim, thickness: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: kAccentBlue,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: kAccentBlue,
          foregroundColor: kWhite,
          disabledBackgroundColor: kSurfaceHigh,
          disabledForegroundColor: kWhite.withValues(alpha: 0.35),
          textStyle: label,
          shape: const StadiumBorder(),
          side: buttonSide,
          elevation: 0,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: kAccentBlue,
          foregroundColor: kWhite,
          disabledBackgroundColor: kSurfaceHigh,
          disabledForegroundColor: kWhite.withValues(alpha: 0.35),
          textStyle: label,
          shape: const StadiumBorder(),
          side: buttonSide,
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: kWhite,
          textStyle: label,
          side: const BorderSide(color: kRim),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusMd),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: kAccentSoft,
          textStyle: label,
          shape: const StadiumBorder(),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        isCollapsed: false,
        hintStyle: textTheme.bodyMedium?.copyWith(color: kOnSurfaceVariant),
        labelStyle: textTheme.labelLarge,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return kWhite;
          return kOnSurfaceVariant;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return kAccentBlue;
          return kSurfaceHigh;
        }),
        trackOutlineColor: WidgetStateProperty.all(kRim),
      ),
      iconTheme: const IconThemeData(color: kWhite),
    );
  }
}
