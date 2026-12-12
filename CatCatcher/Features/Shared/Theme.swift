import SwiftUI

/// The app's fixed palette. Cat Catcher is always light (see `.preferredColorScheme(.light)`
/// and `UIUserInterfaceStyle = Light`), so these colours never adapt to dark mode.
/// Text colours are chosen for at least 4.5:1 contrast against `cream`.
enum Theme {
    /// The soft cream background shared by the Cats, Map sheets and catch screens.
    static let cream = Color(red: 1.0, green: 0.97, blue: 0.93)
    /// Top and bottom of the catch flow's background gradient.
    static let catchGradientTop = Color(red: 1.0, green: 0.94, blue: 0.87)
    static let catchGradientBottom = Color(red: 0.95, green: 0.97, blue: 0.93)

    /// Primary text where a control's tint would otherwise colour it (#2B211C).
    static let primaryText = Color(red: 0x2B / 255.0, green: 0x21 / 255.0, blue: 0x1C / 255.0)
    /// Secondary text: a dark warm grey (#6B5E55, about 5.9:1 on cream).
    static let secondaryText = Color(red: 0x6B / 255.0, green: 0x5E / 255.0, blue: 0x55 / 255.0)
    /// Tertiary text and chevrons (#7A6B60, about 4.8:1 on cream).
    static let tertiaryText = Color(red: 0x7A / 255.0, green: 0x6B / 255.0, blue: 0x60 / 255.0)
    /// Orange for text on light backgrounds (#B34D00, about 5.2:1 on cream);
    /// plain `.orange` is kept for icons and filled buttons.
    static let accentText = Color(red: 0xB3 / 255.0, green: 0x4D / 255.0, blue: 0x00 / 255.0)
}
