import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Octopilot's design tokens: the one source every module's theme reads.
///
/// Graphite neutrals (the content carries the colour, not the chrome), the
/// brand red in two strengths, one easing curve and four haptics. Values from
/// unslop's app tokens, checked for contrast on these surfaces.

/// One neutral ramp, for dark or light.
@immutable
class OctoRamp {
  const OctoRamp._({
    required this.deepest,
    required this.page,
    required this.card,
    required this.raised,
    required this.hairline,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
  });

  /// Below the page: drawers, side panels.
  final Color deepest;

  /// The page itself.
  final Color page;

  /// Cards, sheets, the chat input.
  final Color card;

  /// Raised: an active row, an input, a pressed chip.
  final Color raised;

  /// Borders and dividers: primary text at 8% on a card, as a solid colour.
  final Color hairline;

  /// Body text and headings.
  final Color text;

  /// Supporting text.
  final Color textSecondary;

  /// Meta, captions and icons only (4.5:1 on the page).
  final Color textMuted;
}

/// The graphite ramp as plain constants, for `const` widgets. Prefer
/// [OctoNeutral.of] where the theme can change.
abstract final class OctoGraphite {
  static const darkDeepest = Color(0xFF0F0F10);
  static const darkPage = Color(0xFF141415);
  static const darkCard = Color(0xFF19191B);
  static const darkRaised = Color(0xFF232325);
  static const darkHairline = Color(0xFF2A2A2C);
  static const darkText = Color(0xFFEDEDED);
  static const darkTextSecondary = Color(0xFFA1A1A6);
  static const darkTextMuted = Color(0xFF85858B);

  static const lightDeepest = Color(0xFFFFFFFF);
  static const lightPage = Color(0xFFFAFAFA);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightRaised = Color(0xFFF4F4F5);
  static const lightHairline = Color(0xFFECECEC);
  static const lightText = Color(0xFF171717);
  static const lightTextSecondary = Color(0xFF525252);
  static const lightTextMuted = Color(0xFF737373);
}

abstract final class OctoNeutral {
  static const dark = OctoRamp._(
    deepest: OctoGraphite.darkDeepest,
    page: OctoGraphite.darkPage,
    card: OctoGraphite.darkCard,
    raised: OctoGraphite.darkRaised,
    hairline: OctoGraphite.darkHairline,
    text: OctoGraphite.darkText,
    textSecondary: OctoGraphite.darkTextSecondary,
    textMuted: OctoGraphite.darkTextMuted,
  );

  static const light = OctoRamp._(
    deepest: OctoGraphite.lightDeepest,
    page: OctoGraphite.lightPage,
    card: OctoGraphite.lightCard,
    raised: OctoGraphite.lightRaised,
    hairline: OctoGraphite.lightHairline,
    text: OctoGraphite.lightText,
    textSecondary: OctoGraphite.lightTextSecondary,
    textMuted: OctoGraphite.lightTextMuted,
  );

  static OctoRamp of(Brightness b) => b == Brightness.dark ? dark : light;
}

/// The brand red, in two strengths. [fill] carries white text (4.75:1);
/// [inkDark] is red drawn on dark surfaces (5.1:1 on the page), where [fill]
/// would be too dim. On light, the fill is the ink too.
abstract final class OctoRed {
  /// Buttons and anything with white text on it, both themes.
  static const fill = Color(0xFFE11D2E);

  /// Red text, icons and marks on dark surfaces.
  static const inkDark = Color(0xFFFF343C);

  /// Red text, icons and marks on light surfaces.
  static const inkLight = fill;

  static Color ink(Brightness b) => b == Brightness.dark ? inkDark : inkLight;
}

/// Meaning only, toned to sit in the ramp. Errors are never shown by colour
/// alone: the brand is red too, so an error always has its icon and words.
abstract final class OctoSemantic {
  static Color positive(Brightness b) => b == Brightness.dark ? const Color(0xFF4CC38A) : const Color(0xFF16A34A);
  static Color negative(Brightness b) => b == Brightness.dark ? const Color(0xFFE5484D) : const Color(0xFFDC2626);
}

/// One curve for everything, a few durations.
abstract final class OctoMotion {
  /// Ease-out with a long tail: quick to answer, soft to settle.
  static const ease = Cubic(0.22, 1, 0.36, 1);

  /// Press, toggle, a colour change.
  static const press = Duration(milliseconds: 150);

  /// Menus, popovers, tooltips.
  static const menu = Duration(milliseconds: 200);

  /// Sheets, pages, things that enter.
  static const enter = Duration(milliseconds: 350);

  /// Between items entering one after another (six at most).
  static const stagger = Duration(milliseconds: 50);

  /// How far things rise as they enter, and how small a press goes.
  static const rise = 8.0;
  static const pressScale = 0.97;
}

/// Type sizes (logical px / sp) and the figures style. Weights 400 and 500;
/// 600 only for rare emphasis.
abstract final class OctoType {
  /// The one interface face, everywhere: Google Sans.
  static const family = 'packages/cockpit_ui/GoogleSans';

  static const meta = 12.0;
  static const caption = 13.0;
  static const body = 14.0;
  static const bodyLarge = 15.0;
  static const wordmark = 18.0;
  static const title = 24.0;
  static const figure = 28.0;

  /// Numbers that line up.
  static const figures = [FontFeature.tabularFigures()];
}

/// Four kinds of touch feedback, everywhere.
abstract final class OctoHaptics {
  /// Picking from a set: a chip, a tab, a day.
  static void select() => HapticFeedback.selectionClick();

  /// A tap that does something: a button, a row.
  static void tap() => HapticFeedback.lightImpact();

  /// It worked: sent, saved, finished, turned in.
  static void success() => HapticFeedback.mediumImpact();

  /// It didn't, or something's wrong.
  static void error() => HapticFeedback.vibrate();
}

/// A Material 3 colour scheme on the graphite ramp with the brand red: the
/// surfaces, text and outline roles every module's theme starts from.
ColorScheme octoColorScheme(Brightness brightness) {
  final n = OctoNeutral.of(brightness);
  final dark = brightness == Brightness.dark;
  return ColorScheme.fromSeed(seedColor: OctoRed.fill, brightness: brightness).copyWith(
    primary: OctoRed.fill,
    onPrimary: Colors.white,
    error: OctoSemantic.negative(brightness),
    surface: n.page,
    onSurface: n.text,
    onSurfaceVariant: n.textSecondary,
    surfaceContainerLowest: n.deepest,
    surfaceContainerLow: n.card,
    surfaceContainer: dark ? const Color(0xFF1E1E20) : const Color(0xFFF7F7F8),
    surfaceContainerHigh: n.raised,
    surfaceContainerHighest: dark ? const Color(0xFF2A2A2D) : const Color(0xFFEDEDEF),
    outline: n.textMuted,
    outlineVariant: n.hairline,
    surfaceTint: Colors.transparent,
  );
}
