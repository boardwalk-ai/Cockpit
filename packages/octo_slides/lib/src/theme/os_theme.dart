import 'package:cockpit_ui/cockpit_ui.dart' show OctoRed, octoColorScheme;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// OctoSlides' Material 3 tokens: colour roles from Octopilot red, the M3
/// type scale in Google Sans Flex, and M3 shape and motion tokens.
///
/// Google Sans Flex is variable, so every style sets its weight and optical
/// size through `fontVariations` (a plain `fontWeight` does not move a
/// variable font's `wght` axis). Use [OsType.weight] to change a weight.
abstract final class OsTokens {
  static const seed = OctoRed.fill;
  static const fontFamily = 'GoogleSans';
  static const fontPackage = 'cockpit_ui';
}

/// M3 shape scale (corner radii).
abstract final class OsShape {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const lgIncreased = 20.0;
  static const xl = 28.0;
  static const full = 999.0;
}

/// M3 motion tokens: durations and easing curves.
abstract final class OsMotion {
  static const short2 = Duration(milliseconds: 100);
  static const short4 = Duration(milliseconds: 200);
  static const medium2 = Duration(milliseconds: 300);
  static const medium4 = Duration(milliseconds: 400);
  static const long2 = Duration(milliseconds: 500);
  static const long4 = Duration(milliseconds: 600);
  static const extraLong2 = Duration(milliseconds: 800);

  static const standard = Cubic(0.2, 0, 0, 1);
  static const standardDecelerate = Cubic(0, 0, 0, 1);
  static const standardAccelerate = Cubic(0.3, 0, 1, 1);
  static const emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);
  static const emphasizedAccelerate = Cubic(0.3, 0, 0.8, 0.15);

  /// The emphasized curve (M3's signature easing), as a smooth approximation.
  static const emphasized = Cubic(0.2, 0, 0, 1);

  /// A gentle spring-like overshoot for things that arrive (chips, cards).
  static const pop = Cubic(0.34, 1.36, 0.64, 1);

  /// [d], or zero when the system asks for reduced motion.
  static Duration of(BuildContext context, Duration d) =>
      MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : d;
}

abstract final class OsType {
  static TextStyle _s(double size, double height, int weight, double tracking) => TextStyle(
        fontFamily: OsTokens.fontFamily,
        package: OsTokens.fontPackage,
        fontSize: size,
        height: height / size,
        letterSpacing: tracking,
        fontWeight: FontWeight.values[(weight ~/ 100) - 1],
        fontVariations: [
          FontVariation('wght', weight.toDouble()),
          FontVariation('opsz', size.clamp(6, 144).toDouble()),
        ],
      );

  /// The M3 type scale.
  static final textTheme = TextTheme(
    displayLarge: _s(57, 64, 400, -0.25),
    displayMedium: _s(45, 52, 400, 0),
    displaySmall: _s(36, 44, 400, 0),
    headlineLarge: _s(32, 40, 400, 0),
    headlineMedium: _s(28, 36, 400, 0),
    headlineSmall: _s(24, 32, 400, 0),
    titleLarge: _s(22, 28, 400, 0),
    titleMedium: _s(16, 24, 500, 0.15),
    titleSmall: _s(14, 20, 500, 0.1),
    bodyLarge: _s(16, 24, 400, 0.5),
    bodyMedium: _s(14, 20, 400, 0.25),
    bodySmall: _s(12, 16, 400, 0.4),
    labelLarge: _s(14, 20, 500, 0.1),
    labelMedium: _s(12, 16, 500, 0.5),
    labelSmall: _s(11, 16, 500, 0.5),
  );

  /// [style] at [weight] (100–1000), keeping its optical size.
  static TextStyle weight(TextStyle style, int weight) => style.copyWith(
        fontWeight: FontWeight.values[((weight.clamp(100, 900)) ~/ 100) - 1],
        fontVariations: [
          FontVariation('wght', weight.toDouble()),
          FontVariation('opsz', (style.fontSize ?? 14).clamp(6, 144).toDouble()),
        ],
      );
}

/// OctoSlides' theme for [brightness], built on the host's.
ThemeData osTheme(Brightness brightness) {
  // Graphite surfaces and the brand red, from the shared Octopilot tokens.
  final scheme = octoColorScheme(brightness);
  final text = OsType.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.full));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    // Android's sparkle ripple; the web build has no shader for it.
    splashFactory: !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? InkSparkle.splashFactory : InkRipple.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: rounded, textStyle: text.labelLarge, minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: rounded, textStyle: text.labelLarge, minimumSize: const Size(48, 48)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: rounded, textStyle: text.labelLarge)),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.sm)),
      labelStyle: text.labelLarge,
      side: BorderSide(color: scheme.outlineVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(OsShape.xl))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.xs)),
      contentTextStyle: text.bodyMedium?.copyWith(color: scheme.onInverseSurface),
    ),
    listTileTheme: ListTileThemeData(titleTextStyle: text.bodyLarge, subtitleTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      },
    ),
  );
}

/// Wraps OctoSlides' screens in its theme, following the host's light or dark.
class OsThemeScope extends StatelessWidget {
  const OsThemeScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(data: osTheme(Theme.of(context).brightness), child: child);
}
