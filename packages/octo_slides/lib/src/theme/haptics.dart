import 'package:cockpit_ui/cockpit_ui.dart' show OctoHaptics;

/// The few haptics OctoSlides uses, each for one kind of moment, so the
/// phone's feel stays consistent and never buzzes for nothing.
abstract final class OsHaptics {
  /// Picking something: a chip, a theme, a starter card.
  static void select() => OctoHaptics.select();

  /// Sending a message or starting a deck.
  static void send() => OctoHaptics.tap();

  /// A slide arriving while the deck is designed.
  static void tick() => OctoHaptics.select();

  /// The deck is ready.
  static void success() => OctoHaptics.success();

  /// Something failed.
  static void error() => OctoHaptics.error();
}
