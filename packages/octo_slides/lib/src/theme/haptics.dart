import 'package:flutter/services.dart';

/// The few haptics OctoSlides uses, each for one kind of moment, so the
/// phone's feel stays consistent and never buzzes for nothing.
abstract final class OsHaptics {
  /// Picking something: a chip, a theme, a starter card.
  static void select() => HapticFeedback.selectionClick();

  /// Sending a message or starting a deck.
  static void send() => HapticFeedback.lightImpact();

  /// A slide arriving while the deck is designed.
  static void tick() => HapticFeedback.selectionClick();

  /// The deck is ready.
  static void success() => HapticFeedback.mediumImpact();

  /// Something failed.
  static void error() => HapticFeedback.heavyImpact();
}
