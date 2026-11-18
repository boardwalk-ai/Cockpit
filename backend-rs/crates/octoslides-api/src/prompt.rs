//! The designer's system prompt and the fixed palettes, word for word the
//! web's (prompt.md is rendered from OctopilotWeb's prompt.ts), so a deck is
//! designed the same way in the app and on octopilotai.app.

pub const SYSTEM_PROMPT: &str = include_str!("prompt.md");

pub struct Theme {
    pub name: &'static str,
    pub colors: [&'static str; 3],
    pub description: &'static str,
}

pub const THEMES: &[Theme] = &[
    Theme { name: "Ember Daisy", colors: ["D72638", "F4C542", "FFFFFF"], description: "Red + Yellow + White" },
    Theme { name: "Midnight Citrus", colors: ["151922", "FF8A28", "C9F05A"], description: "Charcoal + Orange + Lime" },
    Theme { name: "Tidal Ink", colors: ["102A43", "00B8D9", "F7FBFF"], description: "Navy + Cyan + White" },
    Theme { name: "Orchid Haze", colors: ["512B58", "B794C7", "FFF9F2"], description: "Plum + Lavender + Ivory" },
    Theme { name: "Moss Ledger", colors: ["234D3C", "9DBF9E", "F8F3E7"], description: "Forest + Sage + Cream" },
    Theme { name: "Cobalt Bloom", colors: ["2354C9", "FF6F61", "F7F8FC"], description: "Cobalt + Coral + White" },
    Theme { name: "Copper Dusk", colors: ["A34F37", "D69E6B", "F5E9D8"], description: "Terracotta + Copper + Sand" },
    Theme { name: "Glacier Signal", colors: ["D8F1FA", "108C9E", "243746"], description: "Ice Blue + Teal + Slate" },
    Theme { name: "Neon Orchard", colors: ["2B174D", "E94EAB", "A9F0CE"], description: "Purple + Magenta + Mint" },
    Theme { name: "Solar Noir", colors: ["171717", "E6B84A", "FFF8E8"], description: "Black + Gold + Ivory" },
];

pub fn find_theme(answer: &str) -> Option<&'static Theme> {
    let a = answer.trim();
    THEMES.iter().find(|t| t.name.eq_ignore_ascii_case(a))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prompt_is_the_webs() {
        assert!(SYSTEM_PROMPT.starts_with("You are OctoSlides"));
        // the theme catalog is rendered into the prompt
        for t in THEMES {
            assert!(SYSTEM_PROMPT.contains(t.name), "{}", t.name);
        }
        assert_eq!(find_theme(" moss ledger ").map(|t| t.name), Some("Moss Ledger"));
    }
}
