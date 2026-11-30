import 'package:cockpit_ui/cockpit_ui.dart' show OctoGraphite, OctoRed;
import 'package:flutter/material.dart';

/// Colours shared by the GhostWriter phone UI.
abstract final class GwColors {
  // Graphite and the brand red, from the shared Octopilot tokens.
  static const background = OctoGraphite.darkPage;
  static const bar = OctoGraphite.darkDeepest;
  static const panel = OctoGraphite.darkDeepest;
  static const chip = OctoGraphite.darkRaised;
  static const border = OctoGraphite.darkHairline;
  static const muted = OctoGraphite.darkTextSecondary;
  static const hint = OctoGraphite.darkTextMuted;
  static const accent = OctoRed.inkDark;
  static const accentSoft = OctoRed.inkDark;
  static const gold = Color(0xFFFFC53D);
}

/// Typefaces. Primary is used for headings, buttons and labels; secondary
/// for body copy, hints and anything the user reads at length.
abstract final class GwFonts {
  // Package fonts are namespaced by Flutter as `packages/<package>/<family>`.
  static const primary = 'packages/cockpit_ui/GoogleSans';
  static const secondary = 'packages/cockpit_ui/GoogleSans';

  /// Secondary text falls back to the primary face if Poppins is missing.
  static const secondaryFallback = [primary];
}

/// Bundled images.
abstract final class GwAssets {
  static const ghost = 'packages/ghostwriter/assets/images/ghost.png';
  static const octo = 'packages/ghostwriter/assets/images/octo.png';
}

/// Composer and top-bar button size.
const double kGwButton = 44;

/// Body copy: chat bubbles, cards, anything read at length.
const TextStyle kGwBody = TextStyle(
  color: OctoGraphite.darkText,
  fontFamily: GwFonts.secondary,
  fontFamilyFallback: GwFonts.secondaryFallback,
  fontSize: 13,
  height: 1.55,
);

/// Small uppercase label above a section.
const TextStyle kGwLabel = TextStyle(
  color: GwColors.hint,
  fontSize: 10,
  letterSpacing: 1.6,
  fontWeight: FontWeight.w700,
);
