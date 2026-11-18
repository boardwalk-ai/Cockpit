import 'package:flutter/painting.dart';

/// A fixed palette the designer can build a deck in (the same ten as
/// OctoSlides on octopilotai.app).
class SlideTheme {
  const SlideTheme(this.name, this.colors, this.description);

  final String name;

  /// Main, accent and light colour.
  final List<Color> colors;
  final String description;

  static SlideTheme? byName(String name) {
    final key = name.trim().toLowerCase();
    for (final t in all) {
      if (t.name.toLowerCase() == key) return t;
    }
    return null;
  }

  static const all = [
    SlideTheme('Ember Daisy', [Color(0xFFD72638), Color(0xFFF4C542), Color(0xFFFFFFFF)], 'Red, yellow and white'),
    SlideTheme('Midnight Citrus', [Color(0xFF151922), Color(0xFFFF8A28), Color(0xFFC9F05A)], 'Charcoal, orange and lime'),
    SlideTheme('Tidal Ink', [Color(0xFF102A43), Color(0xFF00B8D9), Color(0xFFF7FBFF)], 'Navy, cyan and white'),
    SlideTheme('Orchid Haze', [Color(0xFF512B58), Color(0xFFB794C7), Color(0xFFFFF9F2)], 'Plum, lavender and ivory'),
    SlideTheme('Moss Ledger', [Color(0xFF234D3C), Color(0xFF9DBF9E), Color(0xFFF8F3E7)], 'Forest, sage and cream'),
    SlideTheme('Cobalt Bloom', [Color(0xFF2354C9), Color(0xFFFF6F61), Color(0xFFF7F8FC)], 'Cobalt, coral and white'),
    SlideTheme('Copper Dusk', [Color(0xFFA34F37), Color(0xFFD69E6B), Color(0xFFF5E9D8)], 'Terracotta, copper and sand'),
    SlideTheme('Glacier Signal', [Color(0xFFD8F1FA), Color(0xFF108C9E), Color(0xFF243746)], 'Ice blue, teal and slate'),
    SlideTheme('Neon Orchard', [Color(0xFF2B174D), Color(0xFFE94EAB), Color(0xFFA9F0CE)], 'Purple, magenta and mint'),
    SlideTheme('Solar Noir', [Color(0xFF171717), Color(0xFFE6B84A), Color(0xFFFFF8E8)], 'Black, gold and ivory'),
  ];
}
