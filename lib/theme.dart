// Builds the Material 3 Expressive theme for the app.

import 'package:material_ui/material_ui.dart';

Color nexusHairline(ColorScheme colorScheme) => colorScheme.outlineVariant
    .withValues(alpha: colorScheme.brightness == Brightness.dark ? 0.42 : 0.6);

abstract final class NexusGradients {
  static const List<Color> brand = [
    Color(0xFF9D5CF5),
    Color(0xFF6D28D9),
    Color(0xFF2B0968),
  ];

  static const LinearGradient brandTile = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: brand,
  );

  static Color _vivid(Color color) {
    final hsv = HSVColor.fromColor(color);
    if (hsv.saturation < 0.08) return color;
    return hsv
        .withSaturation((hsv.saturation + 0.24).clamp(0.0, 0.92))
        .toColor();
  }

  static LinearGradient orbit(ColorScheme colorScheme) {
    if (colorScheme.brightness == Brightness.dark) {
      final base = _vivid(colorScheme.primaryContainer);
      return LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(base, Colors.white, 0.05)!,
          base,
          Color.lerp(base, Colors.black, 0.30)!,
        ],
      );
    }
    final base = _vivid(colorScheme.primary);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.lerp(base, Colors.white, 0.18)!,
        base,
        Color.lerp(base, Colors.black, 0.30)!,
      ],
    );
  }

  static Color onOrbit(ColorScheme colorScheme) =>
      colorScheme.brightness == Brightness.dark
      ? colorScheme.onPrimaryContainer
      : colorScheme.onPrimary;

  static LinearGradient accent(ColorScheme colorScheme) {
    final base = _vivid(colorScheme.primary);
    return LinearGradient(
      colors: [base, Color.lerp(base, colorScheme.tertiary, 0.65)!],
    );
  }
}

/// Builds the app-wide Material 3 Expressive [ThemeData] for a given
/// [colorScheme]. Expressive character lives here (large rounded shapes,
/// emphasized motion, updated M3 component looks) so it propagates to every
/// screen without per-widget styling.
///
/// When [isTV] is true, focus overlays are strengthened across components so
/// the D-pad focus position is always clearly visible from across the room.
ThemeData buildObtainiumTheme(
  ColorScheme colorScheme,
  String? fontFamily, {
  bool isTV = false,
}) {
  final baseTheme = ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: fontFamily,
  );
  final baseText = baseTheme.textTheme;
  final textTheme = baseText.copyWith(
    displaySmall: baseText.displaySmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.8,
      height: 1.1,
    ),
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
      height: 1.15,
    ),
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      height: 1.2,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      fontSize: 22,
      letterSpacing: -0.35,
      height: 1.2,
    ),
    titleMedium: baseText.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      fontSize: 16,
      letterSpacing: -0.1,
      height: 1.25,
    ),
    titleSmall: baseText.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      fontSize: 14,
      letterSpacing: 0,
      height: 1.25,
    ),
    bodyLarge: baseText.bodyLarge?.copyWith(
      fontSize: 15,
      height: 1.45,
      letterSpacing: 0.05,
    ),
    bodyMedium: baseText.bodyMedium?.copyWith(
      fontSize: 14,
      height: 1.45,
      letterSpacing: 0.05,
    ),
    bodySmall: baseText.bodySmall?.copyWith(
      fontSize: 12.5,
      height: 1.35,
      letterSpacing: 0.1,
    ),
    labelLarge: baseText.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontSize: 14,
      letterSpacing: 0.1,
    ),
    labelMedium: baseText.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
      fontSize: 12,
      letterSpacing: 0.2,
    ),
    labelSmall: baseText.labelSmall?.copyWith(
      fontWeight: FontWeight.w500,
      fontSize: 11,
      letterSpacing: 0.3,
    ),
  );

  final hairline = nexusHairline(colorScheme);
  final canvas = colorScheme.surface;
  final cardShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.large),
    side: BorderSide(color: hairline),
  );
  const buttonShape = StadiumBorder();
  final dialogShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.xlarge),
    side: BorderSide(color: hairline),
  );
  final fieldShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.medium),
  );
  final menuShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(AppRadii.medium),
    side: BorderSide(color: hairline),
  );

  // Strong, always-visible focus emphasis for TV. On a television the focus
  // position is the only cursor the user has, so the default M3 focus overlays
  // (12% opacity and only painted when the framework decides the last input
  // was "traditional") are far too subtle.
  WidgetStateProperty<Color?>? focusOverlay(Color focused, {Color? hovered}) {
    if (!isTV) return null;
    return WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.focused)) return focused;
      if (states.contains(WidgetState.hovered)) {
        return hovered ?? focused.withValues(alpha: focused.a * 0.4);
      }
      return null;
    });
  }

  final buttonShapeStyle = ButtonStyle(
    shape: const WidgetStatePropertyAll(buttonShape),
    minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 22, vertical: 10),
    ),
    textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
  );

  final filledButtonStyle = buttonShapeStyle.copyWith(
    overlayColor: focusOverlay(colorScheme.onPrimary.withValues(alpha: 0.4)),
  );

  final outlinedButtonStyle = buttonShapeStyle.copyWith(
    foregroundColor: WidgetStatePropertyAll(colorScheme.primary),
    overlayColor: focusOverlay(colorScheme.primary.withValues(alpha: 0.3)),
    side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
      if (states.contains(WidgetState.disabled)) {
        return BorderSide(color: hairline.withValues(alpha: 0.5));
      }
      return BorderSide(color: colorScheme.outline.withValues(alpha: 0.6));
    }),
  );

  final textButtonStyle = buttonShapeStyle.copyWith(
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    ),
    overlayColor: focusOverlay(colorScheme.primary.withValues(alpha: 0.3)),
  );

  final inputDecoration = InputDecorationThemeData(
    filled: true,
    fillColor: null,
    contentPadding: AppPaddings.inputContent,
    hintStyle: textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
    ),
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: fontFamily,
    textTheme: textTheme,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: colorScheme.brightness == Brightness.dark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: cardShape,
      margin: EdgeInsets.zero,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: dialogShape,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colorScheme.inverseSurface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: colorScheme.onInverseSurface,
      ),
      actionTextColor: colorScheme.inversePrimary,
      elevation: 2,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colorScheme.surfaceContainerLow,
      modalBackgroundColor: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadii.xlarge),
        ),
      ),
    ),
    appBarTheme: AppBarThemeData(
      centerTitle: false,
      backgroundColor: colorScheme.surface,
      foregroundColor: colorScheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 68,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: const IconThemeData(size: 22),
    ),
    dividerTheme: DividerThemeData(color: hairline, thickness: 1),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(
        colorScheme.outline.withValues(alpha: 0.55),
      ),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: cardShape,
      collapsedShape: cardShape,
    ),
    listTileTheme: ListTileThemeData(
      shape: fieldShape,
      iconColor: colorScheme.onSurfaceVariant,
      textColor: colorScheme.onSurface,
      titleTextStyle: textTheme.bodyLarge,
      subtitleTextStyle: textTheme.bodySmall?.copyWith(
        color: colorScheme.onSurfaceVariant,
      ),
      leadingAndTrailingTextStyle: textTheme.bodySmall?.copyWith(
        color: colorScheme.onSurfaceVariant,
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: hairline),
      backgroundColor: colorScheme.surfaceContainerLow,
      selectedColor: colorScheme.secondaryContainer,
      labelStyle: textTheme.labelMedium,
      secondaryLabelStyle: textTheme.labelMedium?.copyWith(
        color: colorScheme.onSecondaryContainer,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: menuShape,
      textStyle: textTheme.bodyMedium,
    ),
    focusColor: isTV ? colorScheme.primary.withValues(alpha: 0.4) : null,
    iconButtonTheme: isTV
        ? IconButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.5),
              ),
            ),
          )
        : null,
    checkboxTheme: isTV
        ? CheckboxThemeData(
            overlayColor: focusOverlay(
              colorScheme.primary.withValues(alpha: 0.5),
            ),
          )
        : null,
    switchTheme: isTV
        ? SwitchThemeData(
            overlayColor: focusOverlay(
              colorScheme.primary.withValues(alpha: 0.5),
            ),
          )
        : null,
    radioTheme: isTV
        ? RadioThemeData(
            overlayColor: focusOverlay(
              colorScheme.primary.withValues(alpha: 0.5),
            ),
          )
        : null,
    segmentedButtonTheme: isTV
        ? SegmentedButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.45),
              ),
            ),
          )
        : null,
    menuButtonTheme: isTV
        ? MenuButtonThemeData(
            style: ButtonStyle(
              overlayColor: focusOverlay(
                colorScheme.primary.withValues(alpha: 0.35),
              ),
            ),
          )
        : null,
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(colorScheme.surfaceContainerLow),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: colorScheme.primary, width: 1.5);
        }
        return BorderSide(color: hairline);
      }),
      shape: WidgetStatePropertyAll(
        RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
        ),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      ),
      textStyle: WidgetStatePropertyAll(textTheme.bodyLarge),
      hintStyle: WidgetStatePropertyAll(
        textTheme.bodyLarge?.copyWith(
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
      ),
      constraints: const BoxConstraints(minHeight: 56),
    ),
    filledButtonTheme: FilledButtonThemeData(style: filledButtonStyle),
    elevatedButtonTheme: ElevatedButtonThemeData(style: buttonShapeStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: outlinedButtonStyle),
    textButtonTheme: TextButtonThemeData(style: textButtonStyle),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colorScheme.primary,
      foregroundColor: colorScheme.onPrimary,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(AppRadii.fab),
      ),
      extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
      elevation: 3,
      focusElevation: 5,
      hoverElevation: 6,
      highlightElevation: 5,
    ),
    inputDecorationTheme: inputDecoration,
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: inputDecoration,
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(
          colorScheme.surfaceContainerLow,
        ),
        shape: WidgetStatePropertyAll(menuShape),
      ),
    ),
    sliderTheme: SliderThemeData(
      // `year2023: false` opts these components into the updated Material 3
      // appearance. The flag is deprecated by Flutter and will be removed once
      // the new look becomes the framework default, at which point these lines
      // (and the `ignore` directives) can simply be deleted with no visual
      // change. There is no replacement API to migrate to in the meantime.
      // Tracking: https://github.com/flutter/flutter/issues/162186
      // ignore: deprecated_member_use
      year2023: false,
      activeTrackColor: colorScheme.primary,
      inactiveTrackColor: colorScheme.surfaceContainerHighest,
      thumbColor: colorScheme.primary,
      overlayColor: colorScheme.primary.withValues(alpha: 0.12),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colorScheme.primary,
      linearTrackColor: colorScheme.surfaceContainerHighest,
      // See the note on `sliderTheme.year2023` above; no replacement API exists
      // and this can be removed once the M3 look is the framework default.
      // Tracking: https://github.com/flutter/flutter/issues/162186
      // ignore: deprecated_member_use
      year2023: false,
    ),
  );
}

/// Corner radius for the outer corners of a connected tile run.
const double connectedTileBigRadius = 24;

/// Corner radius for the inner (joined) corners of a connected tile run.
const double connectedTileSmallRadius = 8;

BorderRadius positionalTileRadius({
  required bool isFirst,
  required bool isLast,
}) {
  return BorderRadius.vertical(
    top: Radius.circular(
      isFirst ? connectedTileBigRadius : connectedTileSmallRadius,
    ),
    bottom: Radius.circular(
      isLast ? connectedTileBigRadius : connectedTileSmallRadius,
    ),
  );
}

abstract final class ExpressiveMotion {
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;

  static const Duration short = Durations.short4;
  static const Duration medium = Durations.medium2;
}

abstract final class AppSpacings {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  static const double elementGap = sm;
  static const double sectionGap = xl;
  static const double connectedGap = 3;
  static const double listGap = xs;
}

abstract final class AppPaddings {
  static const EdgeInsets pageHorizontal = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
  );
  static const EdgeInsets page = EdgeInsets.fromLTRB(
    AppSpacings.lg,
    0,
    AppSpacings.lg,
    0,
  );
  static const EdgeInsets cardInner = EdgeInsets.all(AppSpacings.lg);
  static const EdgeInsets inputContent = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
    vertical: AppSpacings.lg,
  );
  static const EdgeInsets listOuter = EdgeInsets.fromLTRB(
    AppSpacings.md,
    AppSpacings.xs,
    AppSpacings.md,
    AppSpacings.xs,
  );
  static const EdgeInsets rowHorizontal = EdgeInsets.symmetric(
    horizontal: AppSpacings.lg,
  );
  static const EdgeInsets sliderTile = EdgeInsets.fromLTRB(
    AppSpacings.lg,
    AppSpacings.sm,
    AppSpacings.lg,
    AppSpacings.sm,
  );
  static const EdgeInsets sectionHeader = EdgeInsets.fromLTRB(
    AppSpacings.lg,
    AppSpacings.xl,
    AppSpacings.lg,
    AppSpacings.sm,
  );
  static const EdgeInsets listSectionHeader = EdgeInsets.fromLTRB(
    28,
    0,
    28,
    AppSpacings.sm,
  );
}

abstract final class AppRadii {
  static const double inline = 4;
  static const double xs = 8;
  static const double small = 12;
  static const double medium = 16;
  static const double fab = 20;
  static const double large = 24;
  static const double xlarge = 28;
}

abstract final class AppIconSizes {
  static const double small = 16;
  static const double medium = 20;
  static const double large = 24;
}

/// The type style used for section labels throughout the app.
TextStyle? sectionHeaderTextStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontSize: 16,
      letterSpacing: -0.1,
      color: Theme.of(context).colorScheme.onSurface,
    );
