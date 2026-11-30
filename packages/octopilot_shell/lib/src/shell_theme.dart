import 'package:cockpit_ui/cockpit_ui.dart' show OctoNeutral, OctoRed;
import 'package:flutter/material.dart';

/// The shell's colours, for dark and light. Widgets read them with
/// `ShellColors.of(context)`.
@immutable
class ShellColors extends ThemeExtension<ShellColors> {
  const ShellColors({
    required this.background,
    required this.surface,
    required this.raised,
    required this.border,
    required this.text,
    required this.muted,
    required this.hint,
    required this.accent,
    required this.accentFill,
    required this.onAccent,
  });

  /// Graphite and the brand red, from the shared Octopilot tokens.
  static final dark = ShellColors(
    background: OctoNeutral.dark.page,
    surface: OctoNeutral.dark.card,
    raised: OctoNeutral.dark.raised,
    border: OctoNeutral.dark.hairline,
    text: OctoNeutral.dark.text,
    muted: OctoNeutral.dark.textSecondary,
    hint: OctoNeutral.dark.textMuted,
    accent: OctoRed.inkDark,
    accentFill: OctoRed.fill,
    onAccent: Colors.white,
  );

  static final light = ShellColors(
    background: OctoNeutral.light.page,
    surface: OctoNeutral.light.card,
    raised: OctoNeutral.light.raised,
    border: OctoNeutral.light.hairline,
    text: OctoNeutral.light.text,
    muted: OctoNeutral.light.textSecondary,
    hint: OctoNeutral.light.textMuted,
    accent: OctoRed.inkLight,
    accentFill: OctoRed.fill,
    onAccent: Colors.white,
  );

  final Color background;

  /// Cards and sheets.
  final Color surface;

  /// The user's bubbles, pressed rows, chips.
  final Color raised;
  final Color border;
  final Color text;
  final Color muted;
  final Color hint;
  /// Red drawn on the surfaces: text, icons, marks.
  final Color accent;

  /// Red under white text: buttons, the selected segment.
  final Color accentFill;
  final Color onAccent;

  static ShellColors of(BuildContext context) =>
      Theme.of(context).extension<ShellColors>() ?? dark;

  @override
  ShellColors copyWith({
    Color? background,
    Color? surface,
    Color? raised,
    Color? border,
    Color? text,
    Color? muted,
    Color? hint,
    Color? accent,
    Color? accentFill,
    Color? onAccent,
  }) => ShellColors(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    raised: raised ?? this.raised,
    border: border ?? this.border,
    text: text ?? this.text,
    muted: muted ?? this.muted,
    hint: hint ?? this.hint,
    accent: accent ?? this.accent,
    accentFill: accentFill ?? this.accentFill,
    onAccent: onAccent ?? this.onAccent,
  );

  @override
  ShellColors lerp(ShellColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return ShellColors(
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      raised: mix(raised, other.raised),
      border: mix(border, other.border),
      text: mix(text, other.text),
      muted: mix(muted, other.muted),
      hint: mix(hint, other.hint),
      accent: mix(accent, other.accent),
      accentFill: mix(accentFill, other.accentFill),
      onAccent: mix(onAccent, other.onAccent),
    );
  }
}

/// The shared face, bundled by cockpit_ui.
const String kShellFont = 'packages/cockpit_ui/GoogleSans';

ThemeData buildShellTheme(Brightness brightness) {
  final c = brightness == Brightness.dark
      ? ShellColors.dark
      : ShellColors.light;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: c.accentFill,
        brightness: brightness,
      ).copyWith(
        primary: c.accentFill,
        onPrimary: c.onAccent,
        surface: c.background,
        onSurface: c.text,
        outline: c.border,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.background,
    fontFamily: kShellFont,
    dividerColor: c.border,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.raised,
      contentTextStyle: TextStyle(color: c.text, fontFamily: kShellFont),
    ),
    extensions: [c],
  );
}
