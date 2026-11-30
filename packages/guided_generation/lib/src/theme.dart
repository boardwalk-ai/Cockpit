import 'package:flutter/foundation.dart';
import 'package:cockpit_ui/cockpit_ui.dart' show OctoRed, octoColorScheme;
import 'package:flutter/material.dart';

/// Guided Generation's Material 3 tokens: colour roles from Octopilot red,
/// the M3 type scale in Google Sans Flex, pill shapes.
///
/// The font file ships with OctoSlides (one variable file for the app); a
/// variable font's weight moves through `fontVariations`, not `fontWeight`.
abstract final class GgTokens {
  static const seed = OctoRed.fill;

  /// Octopilot red for the send button and names.
  static const red = OctoRed.fill;
  static const fontFamily = 'GoogleSans';
  static const fontPackage = 'cockpit_ui';
}

abstract final class GgType {
  static TextStyle _s(double size, double height, int weight, double tracking) => TextStyle(
        fontFamily: GgTokens.fontFamily,
        package: GgTokens.fontPackage,
        fontSize: size,
        height: height / size,
        letterSpacing: tracking,
        fontWeight: FontWeight.values[(weight ~/ 100) - 1],
        fontVariations: [FontVariation('wght', weight.toDouble()), FontVariation('opsz', size.clamp(6, 144).toDouble())],
      );

  static final textTheme = TextTheme(
    displaySmall: _s(36, 44, 400, 0),
    headlineMedium: _s(28, 36, 400, 0),
    headlineSmall: _s(26, 32, 500, -0.3),
    titleLarge: _s(22, 28, 400, 0),
    titleMedium: _s(16, 24, 500, 0.15),
    titleSmall: _s(14, 20, 500, 0.1),
    bodyLarge: _s(16, 24, 400, 0.2),
    bodyMedium: _s(14, 20, 400, 0.25),
    bodySmall: _s(12, 16, 400, 0.4),
    labelLarge: _s(14, 20, 500, 0.1),
    labelMedium: _s(12, 16, 500, 0.5),
    labelSmall: _s(11, 16, 500, 0.5),
  );
}

ThemeData ggTheme(Brightness brightness) {
  // Graphite surfaces and the brand red, from the shared Octopilot tokens.
  final scheme = octoColorScheme(brightness);
  final text = GgType.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? InkSparkle.splashFactory : InkRipple.splashFactory,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// [d], or nothing when the system asks for reduced motion.
Duration ggMotion(BuildContext context, Duration d) =>
    MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : d;

/// [ggMotion] for `AnimatedSize`, which can't take zero: resizing inside its
/// own layout trips an assertion. Reduced motion gets one millisecond.
Duration ggSizeMotion(BuildContext context, Duration d) {
  final m = ggMotion(context, d);
  return m == Duration.zero ? const Duration(milliseconds: 1) : m;
}
